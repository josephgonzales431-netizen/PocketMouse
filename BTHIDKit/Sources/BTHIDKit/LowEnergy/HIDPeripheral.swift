import Combine
import CoreBluetooth
import os
import SwiftUI

@MainActor
public final class HIDPeripheral: NSObject, ObservableObject {
    @Published public private(set) var state: CBManagerState = .unknown
    @Published public private(set) var isAdvertising = false
    @Published public private(set) var isInputPaused = false
    @Published public private(set) var isHIDServiceAdded = false
    @Published public private(set) var subscribedCentrals: [UUID: Set<CBUUID>] = [:]
    /// broadcasts skip inactive hosts
    @Published public private(set) var inactiveCentrals: Set<UUID> = []
    @Published public private(set) var connectedCentrals: Set<UUID> = []
    @Published public private(set) var lastError: String?
    @Published public private(set) var batteryLevel: UInt8 = 100
    @Published public private(set) var connectionEvents: [String] = []
    public var automaticServiceChangesEnabled = true
    private var advertisingRequested = false
    private var lastAdvertisingRestart: TimeInterval = -100
    private var lastHostActivity: TimeInterval = -100
    private var hostReads = 0
    private var hostWrites = 0
    private var hostSubscriptions = 0
    private var hostUnsubscriptions = 0

    private func connectionEvent(_ message: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        connectionEvents.append("\(stamp)  \(message)")
        if connectionEvents.count > 18 { connectionEvents.removeFirst(connectionEvents.count - 18) }
    }

    public var connectionLog: String {
        ([connectionDiagnostic, "Host callbacks: reads \(hostReads), writes \(hostWrites), subscribes \(hostSubscriptions), unsubscribes \(hostUnsubscriptions)"] + connectionEvents).joined(separator: "\n")
    }

    private func clearAttemptLog() {
        hostReads = 0
        hostWrites = 0
        hostSubscriptions = 0
        hostUnsubscriptions = 0
        connectionEvents.removeAll()
    }

    public var hasInputSubscribers: Bool {
        guard state == .poweredOn, isHIDServiceAdded else { return false }
        return subscribedCentrals.contains { id, characteristics in
            !inactiveCentrals.contains(id) &&
                (characteristics.contains(GATT.report) ||
                 characteristics.contains(GATT.bootMouseInputReport) ||
                 characteristics.contains(GATT.bootKeyboardInputReport))
        }
    }

    public let profile: any HIDProfile
    private var identity: HIDIdentity {
        profile.identity
    }

    private var centralObjects: [UUID: CBCentral] = [:]

    public var advertisedName: String

    public var localName: String {
        identity.isNameEditable ? advertisedName : identity.name
    }

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "HIDPeripheral")
    private var pManager: CBPeripheralManager?
    private var batteryServiceObj: CBMutableService?
    private var deviceInfoServiceObj: CBMutableService?
    private var hidServiceObj: CBMutableService?
    private var isHIDServiceAllowed = false
    private var isReadyToSendNotification = true

    private var charsByReport: [HIDReport: CBMutableCharacteristic] = [:]
    private var bootMouseInputChar: CBMutableCharacteristic?
    private var bootKeyboardInputChar: CBMutableCharacteristic?
    private var bootKeyboardOutputChar: CBMutableCharacteristic?
    private var batteryLevelChar: CBMutableCharacteristic?
    private var serviceChangedObj: CBMutableService?
    private var serviceChangedArmed = false
    private var restoreNeedsRebuild = false
    private var restoredSession = false
    private var serviceChangeTask: Task<Void, Never>?
    private static let serviceChangedGrace: UInt64 = 10_000_000_000

    /// replayed on reads + new subscriptions
    private var cachedReports: [UInt8: Data]

    // Preserve ordered key/button down and up notifications under BLE backpressure.
    private struct PendingNotification {
        let data: Data
        let characteristic: CBMutableCharacteristic
        let recipients: [CBCentral]
    }
    private var pendingBroadcasts: [PendingNotification] = []
    private let pendingLimit = 96

    public init(profile: any HIDProfile) {
        self.profile = profile
        advertisedName = UserDefaults.standard.string(forKey: HIDSettings.advertisedNameKey) ?? profile.identity.name
        cachedReports = profile.identity.seedReports
        super.init()
    }

    public func start() {
        isInputPaused = false
        isHIDServiceAllowed = true
        if pManager == nil {
            var options: [String: Any] = [CBPeripheralManagerOptionShowPowerAlertKey: true]
            #if os(iOS)
            options[CBPeripheralManagerOptionRestoreIdentifierKey] = "io.github.josephgonzales431.pocketmouse.hid"
            #endif
            pManager = CBPeripheralManager(delegate: self, queue: nil, options: options)
        } else if state == .poweredOn {
            if isHIDServiceAdded {
                startAdvertisingNow()
            } else {
                installServices()
            }
        }
    }

    /// Preserve the service database while temporarily suspending controls.
    public func suspendInputs() {
        isInputPaused = true
        releaseAllInputs()
    }

    public func stop() {
        isInputPaused = true
        releaseAllInputs()
        isHIDServiceAllowed = false
        pManager?.stopAdvertising()
        advertisingRequested = false
        isAdvertising = false
    }

    /// Reconcile the app's cached subscription state with the system's actual GATT subscribers.
    /// Returns false if the host must establish a new subscription.
    @discardableResult
    public func refreshInputSubscriptions() -> Bool {
        guard state == .poweredOn, isHIDServiceAdded else { return false }
        var subscriptions: [UUID: Set<CBUUID>] = [:]
        var objects: [UUID: CBCentral] = [:]
        let inputChars = charsByReport.filter { $0.key.type == .input }.map { $0.value }
        let chars = inputChars + [bootMouseInputChar, bootKeyboardInputChar, batteryLevelChar].compactMap { $0 }
        for char in chars {
            for central in char.subscribedCentrals ?? [] {
                subscriptions[central.identifier, default: []].insert(char.uuid)
                objects[central.identifier] = central
            }
        }
        let previouslyConnected = hasInputSubscribers
        centralObjects = objects
        if subscribedCentrals != subscriptions { subscribedCentrals = subscriptions }
        let connectedIDs = Set(objects.keys)
        if connectedCentrals != connectedIDs { connectedCentrals = connectedIDs }
        let inactiveIDs = inactiveCentrals.intersection(connectedIDs)
        if inactiveCentrals != inactiveIDs { inactiveCentrals = inactiveIDs }
        if !hasInputSubscribers {
            pendingBroadcasts.removeAll()
            isReadyToSendNotification = true
            cachedReports = identity.seedReports
        } else if !previouslyConnected {
            connectionEvent("Live input subscription restored")
            releaseAllInputs()
        }
        if previouslyConnected && !hasInputSubscribers { connectionEvent("Live input subscription lost") }
        return hasInputSubscribers
    }

    /// Retry discovery without forgetting the host, changing the HID report map or clearing pairing.
    public func retryInputConnection() {
        guard state == .poweredOn, isHIDServiceAllowed, !isInputPaused else { return }
        if refreshInputSubscriptions() { return }
        if !isHIDServiceAdded {
            installServices()
            return
        }
        // Give an in-progress GATT handshake time to finish. Refresh only
        // advertising, never the service database or the saved bond.
        guard !advertisingRequested else { return }
        if pManager?.isAdvertising != true {
            isAdvertising = false
            startAdvertisingNow()
        } else {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastAdvertisingRestart >= 20 && now - lastHostActivity >= 15 {
                refreshAdvertisement(reason: "Automatic discovery retry")
            }
        }
    }

    public var connectionDiagnostic: String {
        let input = hasInputSubscribers ? "Input subscribed" : "No input subscription"
        let radio: String
        switch state {
        case .poweredOn: radio = "Bluetooth on"
        case .poweredOff: radio = "Bluetooth off"
        case .unauthorized: radio = "Bluetooth permission required"
        case .unsupported: radio = "Bluetooth unsupported"
        default: radio = "Bluetooth initializing"
        }
        return "\(radio) · \(isHIDServiceAdded ? "HID ready" : "HID waiting") · \(isAdvertising ? "Advertising" : "Not advertising") · \(input)" + (restoredSession ? " · Restored" : "") + (lastError.map { " · \($0)" } ?? "")
    }

    /// Refresh only the advertisement; do not alter GATT handles or bonds.
    public func recoverSavedConnection() {
        clearAttemptLog()
        connectionEvent("Manual reconnect requested")
        serviceChangeTask?.cancel()
        serviceChangeTask = nil
        start()
        if refreshInputSubscriptions() {
            connectionEvent("Existing input subscription found")
            releaseAllInputs()
            return
        }
        guard state == .poweredOn, isHIDServiceAdded else { return }
        refreshAdvertisement(reason: "Manual discovery retry")
    }

    private func refreshAdvertisement(reason: String) {
        guard let manager = pManager, state == .poweredOn,
              isHIDServiceAllowed, !isInputPaused, !advertisingRequested,
              !hasInputSubscribers else { return }
        lastAdvertisingRestart = ProcessInfo.processInfo.systemUptime
        manager.stopAdvertising()
        isAdvertising = false
        connectionEvent(reason + " (services unchanged)")
        startAdvertisingNow()
    }

    /// An explicit recovery action; does not delete Bluetooth pairings.
    /// Only call when the user requests a restart of the local session.
    public func restartInputSession() {
        releaseAllInputs()
        pManager?.stopAdvertising()
        if pManager?.state == .poweredOn { pManager?.removeAllServices() }
        pManager?.delegate = nil
        _resetForRestart()
        lastError = nil
        start()
    }

    /// Send only the current battery level if a host subscribes, never synthetic mouse or keyboard input.
    public func idleBatteryNotification() {
        guard state == .poweredOn, !isInputPaused, hasInputSubscribers,
              pendingBroadcasts.isEmpty, isReadyToSendNotification,
              let char = batteryLevelChar else { return }
        _ = updateValue(Data([batteryLevel]), for: char)
    }

    public func promptPowerAlert() {
        guard state != .poweredOn else { return }
        _resetForRestart()
        start()
    }

    private func _resetForRestart() {
        serviceChangeTask?.cancel()
        serviceChangeTask = nil
        restoredSession = false
        restoreNeedsRebuild = false
        profile.disconnect()
        pManager?.stopAdvertising()
        pManager = nil
        advertisingRequested = false
        lastAdvertisingRestart = -100
        lastHostActivity = -100
        isAdvertising = false
        isHIDServiceAdded = false
        isReadyToSendNotification = true
        pendingBroadcasts.removeAll()
        cachedReports = identity.seedReports
        batteryServiceObj = nil
        deviceInfoServiceObj = nil
        hidServiceObj = nil
        serviceChangedObj = nil
        serviceChangedArmed = false
        batteryLevelChar = nil
        bootMouseInputChar = nil
        bootKeyboardInputChar = nil
        bootKeyboardOutputChar = nil
        charsByReport.removeAll()
        subscribedCentrals.removeAll()
        inactiveCentrals.removeAll()
        connectedCentrals.removeAll()
        centralObjects.removeAll()
    }

    public func send(_ id: UInt8, _ data: Data) {
        guard !isInputPaused else { return }
        broadcast(data, reportID: id)
        if !isInputPaused, id == identity.boot?.keyboard {
            bootKeyboardInputChar.map { _ = updateValue(data, for: $0) }
        }
    }

    /// Cancel queued input and send neutral reports while the link is still available.
    public func releaseAllInputs() {
        pendingBroadcasts.removeAll()
        for (id, zero) in identity.seedReports.sorted(by: { $0.key < $1.key }) {
            broadcast(zero, reportID: id)
            if id == identity.boot?.keyboard, let char = bootKeyboardInputChar {
                _ = updateValue(zero, for: char)
            }
        }
    }

    public func toggleActive(_ uuid: UUID) {
        releaseAllInputs()
        if inactiveCentrals.contains(uuid) {
            inactiveCentrals.remove(uuid)
        } else {
            inactiveCentrals.insert(uuid)
        }
    }

    public func updateBatteryLevel(_ level: UInt8) {
        let clamped = min(level, 100)
        batteryLevel = clamped
        profile.battery(clamped)
        let asHIDReport = Data([clamped])
        if let id = identity.batteryReportID { cachedReports[id] = asHIDReport }
        if let batteryLevelChar { _ = updateValue(asHIDReport, for: batteryLevelChar) }
    }

    /// cycle temp service to fix stale GATT cache
    public func scheduleServiceChanged() {
        guard automaticServiceChangesEnabled, UserDefaults.standard.bool(forKey: HIDSettings.forceServiceChangedKey), !serviceChangedArmed else { return }
        serviceChangedArmed = true
        serviceChangeTask?.cancel()
        serviceChangeTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: Self.serviceChangedGrace) } catch { return }
            self?._cycleServiceChangedIfUnsubscribed()
        }
    }

    private func _cycleServiceChangedIfUnsubscribed() {
        guard automaticServiceChangesEnabled, state == .poweredOn, isHIDServiceAllowed, !isInputPaused, !refreshInputSubscriptions() else { return }
        _cycleServiceChanged()
    }

    private func _cycleServiceChanged() {
        guard let pManager else { return }
        if let svc = serviceChangedObj {
            pManager.remove(svc)
            pManager.add(svc)
        } else {
            let svc = buildServiceChangedTrigger()
            serviceChangedObj = svc
            pManager.add(svc)
        }
        _trace("Service Changed cycled")
    }

    private func buildServiceChangedTrigger() -> CBMutableService {
        let service = CBMutableService(type: CBUUID(nsuuid: UUID()), primary: true)
        service.characteristics = [
            CBMutableCharacteristic(
                type: CBUUID(nsuuid: UUID()),
                properties: [.read, .notifyEncryptionRequired],
                value: nil,
                permissions: .readEncryptionRequired
            )
        ]
        return service
    }

    private func installServices() {
        guard let pManager, !isHIDServiceAdded, batteryServiceObj == nil else { return }
        let battery = buildBatteryService()
        batteryServiceObj = battery
        pManager.add(battery)
    }

    private func buildDeviceInfoService() -> CBMutableService {
        let service = CBMutableService(type: GATT.deviceInformationService, primary: true)
        service.characteristics = [
            CBMutableCharacteristic(
                type: GATT.manufacturerName,
                properties: .read,
                value: Data(identity.manufacturer.utf8),
                permissions: .readable
            ),
            CBMutableCharacteristic(
                type: GATT.modelNumber,
                properties: .read,
                value: Data(identity.model.utf8),
                permissions: .readable
            ),
            CBMutableCharacteristic(
                type: GATT.pnpID,
                properties: .read,
                value: identity.pnp.data,
                permissions: .readable
            )
        ]
        return service
    }

    private func buildBatteryService() -> CBMutableService {
        let service = CBMutableService(type: GATT.batteryService, primary: true)
        let level = CBMutableCharacteristic(
            type: GATT.batteryLevel,
            properties: [.read, .notifyEncryptionRequired],
            value: nil,
            permissions: .readEncryptionRequired
        )
        if let id = identity.batteryReportID {
            let reportRef = CBMutableDescriptor(
                type: GATT.reportReference,
                value: NSData(data: HIDReport(id, .input).reference)
            )
            level.descriptors = [reportRef]
        }
        service.characteristics = [level]
        batteryLevelChar = level
        return service
    }

    private func buildHIDService(includingBattery battery: CBMutableService?) -> CBMutableService {
        let service = CBMutableService(type: GATT.hidService, primary: true)
        if let battery { service.includedServices = [battery] }

        let controlPoint = CBMutableCharacteristic(
            type: GATT.hidControlPoint,
            properties: .read,
            value: nil,
            permissions: .readEncryptionRequired
        )

        let protocolMode = CBMutableCharacteristic(
            type: GATT.protocolMode,
            properties: [.read, .writeWithoutResponse],
            value: nil,
            permissions: [.readEncryptionRequired, .writeEncryptionRequired]
        )

        let hidInfo = CBMutableCharacteristic(
            type: GATT.hidInformation,
            properties: .read,
            value: identity.hidInformation,
            permissions: .readEncryptionRequired
        )

        let reportMap = CBMutableCharacteristic(
            type: GATT.reportMap,
            properties: .read,
            value: identity.reportMap,
            permissions: .readEncryptionRequired
        )
        if identity.batteryReportID != nil {
            reportMap.descriptors = [
                CBMutableDescriptor(
                    type: GATT.externalReportReference,
                    value: NSData(data: GATT.externalReportReferenceValue)
                )
            ]
        }

        // report characteristic order matters
        let reportChars = identity.reports.map { report in
            let char = makeReportChar(report)
            charsByReport[report] = char
            return char
        }

        service.characteristics = [controlPoint, protocolMode, hidInfo] + buildBootChars() + [reportMap] + reportChars
        return service
    }

    private func buildBootChars() -> [CBMutableCharacteristic] {
        guard identity.boot != nil else { return [] }
        let bootMouseInput = CBMutableCharacteristic(
            type: GATT.bootMouseInputReport,
            properties: [.read, .notifyEncryptionRequired],
            value: nil,
            permissions: [.readEncryptionRequired, .writeEncryptionRequired]
        )
        let bootKbdInput = CBMutableCharacteristic(
            type: GATT.bootKeyboardInputReport,
            properties: [.read, .notifyEncryptionRequired],
            value: nil,
            permissions: [.readEncryptionRequired, .writeEncryptionRequired]
        )
        let bootKbdOutput = CBMutableCharacteristic(
            type: GATT.bootKeyboardOutputReport,
            properties: [.read, .writeWithoutResponse, .write],
            value: nil,
            permissions: [.readEncryptionRequired, .writeEncryptionRequired]
        )
        bootMouseInputChar = bootMouseInput
        bootKeyboardInputChar = bootKbdInput
        bootKeyboardOutputChar = bootKbdOutput
        return [bootMouseInput, bootKbdInput, bootKbdOutput]
    }

    private func makeReportChar(_ report: HIDReport) -> CBMutableCharacteristic {
        let char = switch report.type {
        case .input:
            CBMutableCharacteristic(
                type: GATT.report,
                properties: [.read, .notifyEncryptionRequired],
                value: nil,
                permissions: .readEncryptionRequired
            )
        case .output, .feature:
            CBMutableCharacteristic(
                type: GATT.report,
                properties: report.type == .output ? [.read, .writeWithoutResponse, .write] : [.read, .write],
                value: nil,
                permissions: [.readEncryptionRequired, .writeEncryptionRequired]
            )
        }
        char.descriptors = [
            CBMutableDescriptor(type: GATT.reportReference, value: NSData(data: report.reference))
        ]
        return char
    }

    private func startAdvertisingNow() {
        guard let pManager, pManager.state == .poweredOn, isHIDServiceAllowed,
              !advertisingRequested else { return }
        if pManager.isAdvertising { isAdvertising = true; return }
        advertisingRequested = true
        lastAdvertisingRestart = ProcessInfo.processInfo.systemUptime
        pManager.startAdvertising([
            CBAdvertisementDataLocalNameKey: localName,
            // hidService stays first
            CBAdvertisementDataServiceUUIDsKey: [GATT.hidServiceAdvertised]
        ])
    }

    private func broadcast(_ data: Data, reportID: UInt8) {
        // Relative motion must never be replayed on reads or subscriptions.
        cachedReports[reportID] = reportID == identity.boot?.mouse ? (identity.seedReports[reportID] ?? data) : data
        guard let char = charsByReport[HIDReport(reportID, .input)] else { return }
        _ = updateValue(data, for: char)
    }

    @discardableResult
    private func updateValue(_ data: Data, for char: CBMutableCharacteristic) -> Bool {
        guard let pManager else { return false }
        let recipients = (char.subscribedCentrals ?? []).filter { !inactiveCentrals.contains($0.identifier) }
        guard !recipients.isEmpty else { return false }
        let packet = PendingNotification(data: data, characteristic: char, recipients: recipients)
        if !isReadyToSendNotification || !pendingBroadcasts.isEmpty {
            if pendingBroadcasts.count >= pendingLimit {
                // Never let an unbounded backlog replay old key presses after a stall.
                isInputPaused = true
                isHIDServiceAllowed = false
                pManager.stopAdvertising()
                isAdvertising = false
                releaseAllInputs()
                return false
            }
            pendingBroadcasts.append(packet)
            return false
        }
        let accepted = pManager.updateValue(data, for: char, onSubscribedCentrals: recipients)
        if !accepted {
            isReadyToSendNotification = false
            pendingBroadcasts.append(packet)
        }
        return accepted
    }

    private func drainPendingBroadcast() {
        guard let pManager else { return }
        while isReadyToSendNotification, let packet = pendingBroadcasts.first {
            let requested = Set(packet.recipients.map { $0.identifier })
            let recipients = (packet.characteristic.subscribedCentrals ?? []).filter {
                requested.contains($0.identifier) && !inactiveCentrals.contains($0.identifier)
            }
            if recipients.isEmpty {
                pendingBroadcasts.removeFirst()
                continue
            }
            let accepted = pManager.updateValue(packet.data, for: packet.characteristic, onSubscribedCentrals: recipients)
            if accepted {
                pendingBroadcasts.removeFirst()
            } else {
                isReadyToSendNotification = false
            }
        }
    }

    private func _trace(_ message: @autoclosure () -> String) {
        guard UserDefaults.standard.bool(forKey: HIDSettings.developerModeKey) else { return }
        let text = message()
        log.info("\(text, privacy: .public)")
    }

    private func _trackInteraction(from central: CBCentral) {
        centralObjects[central.identifier] = central
        guard !connectedCentrals.contains(central.identifier) else { return }
        connectedCentrals.insert(central.identifier)
        _trace("central tracked: \(central.identifier)")
    }

    private func activeRecipients() -> [CBCentral] {
        subscribedCentrals.keys
            .filter { !inactiveCentrals.contains($0) }
            .compactMap { centralObjects[$0] }
    }

    private func report(forCharacteristic char: CBCharacteristic) -> HIDReport? {
        for (report, c) in charsByReport where c.uuid == char.uuid && c === char as AnyObject {
            return report
        }
        // fallback for restored characteristics
        if char.uuid == GATT.report,
           let descriptor = (char as? CBMutableCharacteristic)?
           .descriptors?
           .first(where: { $0.uuid == GATT.reportReference }),
           let value = descriptor.value as? Data,
           value.count >= 2,
           let type = ReportType(rawValue: value[value.startIndex + 1])
        {
            return HIDReport(value[value.startIndex], type)
        }
        return nil
    }
}

extension HIDPeripheral: @preconcurrency CBPeripheralManagerDelegate {
    #if os(iOS)
    public func peripheralManager(_ peripheral: CBPeripheralManager, willRestoreState dict: [String: Any]) {
        // Adopt the original GATT objects instead of publishing duplicate HID services.
        guard let services = dict[CBPeripheralManagerRestoredStateServicesKey] as? [CBMutableService],
              !services.isEmpty else { return }
        guard let hid = services.first(where: { $0.uuid == GATT.hidService }),
              let battery = services.first(where: { $0.uuid == GATT.batteryService }),
              let dis = services.first(where: { $0.uuid == GATT.deviceInformationService }),
              let chars = hid.characteristics as? [CBMutableCharacteristic],
              let batteryChars = battery.characteristics as? [CBMutableCharacteristic],
              let level = batteryChars.first(where: { $0.uuid == GATT.batteryLevel }) else {
            restoreNeedsRebuild = true
            return
        }
        let restoredReports = chars.filter { $0.uuid == GATT.report }
        // The original service builder publishes report characteristics in identity order.
        guard restoredReports.count == identity.reports.count else {
            restoreNeedsRebuild = true
            return
        }
        var mapped: [HIDReport: CBMutableCharacteristic] = [:]
        for (report, characteristic) in zip(identity.reports, restoredReports) {
            if let descriptor = characteristic.descriptors?.first(where: { $0.uuid == GATT.reportReference }),
               let bytes = descriptor.value as? Data, bytes != report.reference {
                restoreNeedsRebuild = true
                return
            }
            mapped[report] = characteristic
        }
        batteryServiceObj = battery
        deviceInfoServiceObj = dis
        hidServiceObj = hid
        batteryLevelChar = level
        charsByReport = mapped
        bootMouseInputChar = chars.first { $0.uuid == GATT.bootMouseInputReport }
        bootKeyboardInputChar = chars.first { $0.uuid == GATT.bootKeyboardInputReport }
        bootKeyboardOutputChar = chars.first { $0.uuid == GATT.bootKeyboardOutputReport }
        serviceChangedObj = services.first { $0.uuid != GATT.hidService && $0.uuid != GATT.batteryService && $0.uuid != GATT.deviceInformationService }
        isHIDServiceAdded = true
        restoredSession = true
        serviceChangedArmed = true
        cachedReports = identity.seedReports
        pendingBroadcasts.removeAll()
        isReadyToSendNotification = true
        isAdvertising = peripheral.isAdvertising
        connectionEvent("iOS restored the HID service database")
        _trace("Restored original HID service database")
    }
    #endif

    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === pManager else { return }
        state = peripheral.state
        connectionEvent("Bluetooth state: \(peripheral.state.rawValue)")
        _trace("CB state -> \(peripheral.state.rawValue)")
        if peripheral.state == .poweredOn, isHIDServiceAllowed {
            if restoreNeedsRebuild {
                // Partial restoration: clear only our own published services once.
                peripheral.stopAdvertising()
                peripheral.removeAllServices()
                isAdvertising = false
                restoreNeedsRebuild = false
                restoredSession = false
                isHIDServiceAdded = false
                batteryServiceObj = nil
                deviceInfoServiceObj = nil
                hidServiceObj = nil
                serviceChangedObj = nil
                serviceChangedArmed = false
                charsByReport.removeAll()
            }
            if isHIDServiceAdded {
                _ = refreshInputSubscriptions()
                if peripheral.isAdvertising { isAdvertising = true } else { startAdvertisingNow() }
            } else { installServices() }
        }
        if peripheral.state != .poweredOn {
            advertisingRequested = false
            isAdvertising = false
            serviceChangeTask?.cancel()
            serviceChangeTask = nil
            pendingBroadcasts.removeAll()
            cachedReports = identity.seedReports
            isReadyToSendNotification = true
            subscribedCentrals.removeAll()
            connectedCentrals.removeAll()
            centralObjects.removeAll()
            inactiveCentrals.removeAll()
            profile.disconnect()
            // Services need to be republished after the system Bluetooth stack resets.
            if peripheral.state == .resetting || peripheral.state == .poweredOff {
                restoredSession = false
                isHIDServiceAdded = false
                batteryServiceObj = nil
                deviceInfoServiceObj = nil
                hidServiceObj = nil
                serviceChangedObj = nil
                serviceChangedArmed = false
                batteryLevelChar = nil
                bootMouseInputChar = nil
                bootKeyboardInputChar = nil
                bootKeyboardOutputChar = nil
                charsByReport.removeAll()
            }
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error {
            log.error("didAddService(\(service.uuid)) error: \(error.localizedDescription, privacy: .public)")
            lastError = error.localizedDescription
            return
        }
        switch service.uuid {
        case GATT.batteryService:
            let dis = buildDeviceInfoService()
            deviceInfoServiceObj = dis
            peripheral.add(dis)
        case GATT.deviceInformationService:
            let hid = buildHIDService(includingBattery: batteryServiceObj)
            hidServiceObj = hid
            peripheral.add(hid)
        case GATT.hidService:
            isHIDServiceAdded = true
            if isHIDServiceAllowed && !isInputPaused {
                startAdvertisingNow()
                scheduleServiceChanged()
            }
        default:
            break
        }
    }

    public func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        guard peripheral === pManager else { return }
        advertisingRequested = false
        if let error {
            connectionEvent("Advertising failed: \(error.localizedDescription)")
            isAdvertising = false
            lastError = error.localizedDescription
            log.error("startAdvertising error: \(error.localizedDescription, privacy: .public)")
        } else {
            isAdvertising = peripheral.isAdvertising
            lastError = nil
            connectionEvent("Advertising started")
            _trace("advertising as \(localName)")
        }
    }

    public func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didSubscribeTo characteristic: CBCharacteristic
    ) {
        lastHostActivity = ProcessInfo.processInfo.systemUptime
        hostSubscriptions += 1
        connectionEvent("Host subscribed: \(characteristic.uuid.uuidString)")
        _trackInteraction(from: central)
        subscribedCentrals[central.identifier, default: []].insert(characteristic.uuid)
        _trace("subscribe: \(central.identifier) -> \(characteristic.uuid)")
        let boot = identity.boot
        if let report = report(forCharacteristic: characteristic),
           let cached = identity.seedReports[report.id] ?? cachedReports[report.id],
           let char = charsByReport[report]
        {
            _ = updateValue(cached, for: char)
        } else if characteristic.uuid == GATT.bootMouseInputReport, let bootMouseInputChar,
                  let zero = boot.flatMap({ identity.seedReports[$0.mouse] })
        {
            _ = updateValue(zero, for: bootMouseInputChar)
        } else if characteristic.uuid == GATT.bootKeyboardInputReport, let bootKeyboardInputChar,
                  let zero = boot.flatMap({ identity.seedReports[$0.keyboard] })
        {
            _ = updateValue(zero, for: bootKeyboardInputChar)
        } else if characteristic.uuid == GATT.batteryLevel, let batteryLevelChar {
            _ = updateValue(Data([batteryLevel]), for: batteryLevelChar)
        }
        // CoreBluetooth exposes no central address
        if characteristic.uuid == GATT.report {
            profile.connect(host: nil) { [weak self] id, data in self?.send(id, data) }
        }
    }

    public func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didUnsubscribeFrom characteristic: CBCharacteristic
    ) {
        lastHostActivity = ProcessInfo.processInfo.systemUptime
        hostUnsubscriptions += 1
        connectionEvent("Host unsubscribed: \(characteristic.uuid.uuidString)")
        _trace("unsubscribe: \(central.identifier) <- \(characteristic.uuid)")
        guard var chars = subscribedCentrals[central.identifier] else { return }
        chars.remove(characteristic.uuid)
        if chars.isEmpty {
            subscribedCentrals.removeValue(forKey: central.identifier)
            centralObjects.removeValue(forKey: central.identifier)
            inactiveCentrals.remove(central.identifier)
            connectedCentrals.remove(central.identifier)
        } else {
            subscribedCentrals[central.identifier] = chars
        }
        if !hasInputSubscribers {
            pendingBroadcasts.removeAll()
            cachedReports = identity.seedReports
            isReadyToSendNotification = true
            profile.disconnect()
        }
    }

    public func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        isReadyToSendNotification = true
        drainPendingBroadcast()
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        lastHostActivity = ProcessInfo.processInfo.systemUptime
        hostReads += 1
        if hostReads <= 8 || hostReads % 20 == 0 { connectionEvent("Host read: \(request.characteristic.uuid.uuidString)") }
        _trace("read: \(request.central.identifier) -> \(request.characteristic.uuid)")
        _trackInteraction(from: request.central)
        scheduleServiceChanged()
        let value = readValue(forRequest: request)
        guard let value else {
            peripheral.respond(to: request, withResult: .invalidAttributeValueLength)
            return
        }
        guard request.offset <= value.count else {
            peripheral.respond(to: request, withResult: .invalidOffset)
            return
        }
        request.value = value.subdata(in: request.offset ..< value.count)
        peripheral.respond(to: request, withResult: .success)
    }

    private func readValue(forRequest request: CBATTRequest) -> Data? {
        switch request.characteristic.uuid {
        case GATT.batteryLevel: return Data([batteryLevel])
        case GATT.hidInformation: return identity.hidInformation
        case GATT.reportMap: return identity.reportMap
        case GATT.protocolMode: return Data([0x01])
        case GATT.manufacturerName: return Data(identity.manufacturer.utf8)
        case GATT.modelNumber: return Data(identity.model.utf8)
        case GATT.pnpID: return identity.pnp.data
        case GATT.report:
            guard let report = report(forCharacteristic: request.characteristic) else { return Data() }
            switch report.type {
            case .input: return cachedReports[report.id] ?? Data()
            case .output: return Data()
            case .feature: return profile.feature(report.id)
            }
        case GATT.bootMouseInputReport: return identity.boot.flatMap { cachedReports[$0.mouse] }
        case GATT.bootKeyboardInputReport: return identity.boot.flatMap { cachedReports[$0.keyboard] }
        default: return Data()
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        for request in requests {
            lastHostActivity = ProcessInfo.processInfo.systemUptime
            hostWrites += 1
            if hostWrites <= 8 || hostWrites % 20 == 0 { connectionEvent("Host wrote: \(request.characteristic.uuid.uuidString)") }
            _trace("write: \(request.central.identifier) -> \(request.characteristic.uuid)")
            _trackInteraction(from: request.central)
            handleWriteRequest(request)
        }
        if let first = requests.first {
            peripheral.respond(to: first, withResult: .success)
        }
    }

    private func handleWriteRequest(_ request: CBATTRequest) {
        guard let value = request.value else { return }
        switch request.characteristic.uuid {
        case GATT.bootKeyboardOutputReport:
            if let id = identity.boot?.keyboardLEDs { profile.output(id, value) }
        case GATT.report:
            if let report = report(forCharacteristic: request.characteristic), report.type == .output {
                profile.output(report.id, value)
            }
        case GATT.protocolMode, GATT.hidControlPoint:
            break
        default:
            break
        }
    }
}
