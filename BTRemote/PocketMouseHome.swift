#if os(iOS)
import BTHIDKit
import AVFoundation
import Combine
import SwiftUI
import UIKit

struct PocketMouseHome: View {
    @EnvironmentObject private var bluetooth: HIDPeripheral
    @Environment(\.hid) private var hid
    @Environment(\.scenePhase) private var phase
    @AppStorage(AppSettings.touchpadSensitivityKey) private var speed = AppSettings.defaultPointerSensitivity
    @AppStorage(AppSettings.scrollSensitivityKey) private var scrollSpeed = AppSettings.defaultScrollSensitivity
    @AppStorage("pocketmousePaletteV3") private var palette = PMPalette.lagoon
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("pmAnimateRGB") private var animateRGB = true
    @AppStorage("pmAnimateBeach") private var animateBeach = true
    @State private var panel: Panel?
    @State private var scrollOffset: CGFloat = 0
    @State private var remainder: CGFloat = 0
    @AppStorage("pmQuickDrag") private var quickDrag = true
    @AppStorage("pmKeepAwake") private var keepAwake = true
    @AppStorage("pmLeftHanded") private var leftHanded = false
    @AppStorage("pmAutoResume") private var autoResume = true
    @AppStorage("pmMonitorConnection") private var monitorConnection = true
    @AppStorage("pmHaptics") private var haptics = true
    @AppStorage("pmPinchZoom") private var pinchZoom = true
    @AppStorage("pmRGBEffect") private var rgbEffect = PMRGBEffect.wave
    @AppStorage("pmRGBSpeed") private var rgbSpeed = PMRGBSpeed.normal
    @AppStorage("pmRGBTouch") private var rgbTouch = true
    @State private var rgbTouchAt: Date?
    @AppStorage("pmTutorialSeen") private var tutorialSeen = false
    @State private var resumeAfterBackground = false
    @State private var retryGeneration = 0
    @State private var recoveryTimedOut = false
    @State private var batteryLevel: Float = -1
    @State private var help = false
    @State private var dragMode = false
    @State private var dragInProgress = false
    private enum Panel: String, Identifiable {
        case keyboard, preferences, media, tutorial
        var id: String { rawValue }
    }

    private var connected: Bool { bluetooth.hasInputSubscribers }
    private var ready: Bool { connected && !bluetooth.isInputPaused && phase == .active }

    private var awake: Bool { keepAwake && !bluetooth.isInputPaused && phase == .active && (connected || !recoveryTimedOut) }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 12) {
                header
                if geo.size.width > geo.size.height {
                    HStack(spacing: 12) {
                        trackpad
                        VStack(spacing: 9) { connection; clicks; tools }
                            .frame(width: geo.size.width * 0.38)
                    }
                } else {
                    connection
                    trackpad
                    clicks
                    tools
                }
            }
            .padding(16)
        }
        .background {
            ZStack {
                LinearGradient(colors: [palette.background, palette.base], startPoint: .topLeading, endPoint: .bottomTrailing)
                if palette == .rgb {
                    PMRGBLighting(effect: rgbEffect, speed: rgbSpeed, animated: animateRGB && !reduceMotion && phase == .active, border: false, touchAt: rgbTouch ? rgbTouchAt : nil)
                } else if palette == .sunset {
                    PMRealBeach(animated: animateBeach && !reduceMotion && phase == .active && panel == nil)
                }
            }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        }
        .foregroundColor(palette.ink)
        .preferredColorScheme(palette.scheme)
        .tint(palette.accent)
        .sheet(item: $panel, onDismiss: { bluetooth.releaseAllInputs() }) { selected in
            switch selected {
            case .keyboard: PMKeyboard(accent: palette.accent, scheme: palette.scheme)
            case .preferences: preferences
            case .media: mediaPanel
            case .tutorial: tutorial
            }
        }
        .alert("Pair your computer", isPresented: $help) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Keep PocketMouse open and tap Reconnect. This refreshes discovery without changing the paired HID services. On Chromebook, the saved mouse may reconnect automatically; the app cannot force the computer to connect. If it fails, copy the Bluetooth activity log in Preferences before trying Restart Bluetooth session.")
        }
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            batteryLevel = UIDevice.current.batteryLevel
            UIApplication.shared.isIdleTimerDisabled = awake
            if !tutorialSeen { panel = .tutorial; tutorialSeen = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            batteryLevel = UIDevice.current.batteryLevel
        }
        .task(id: retryGeneration) {
            recoveryTimedOut = false
            var misses = 0
            var healthyChecks = 0
            // Keep monitoring after connection, but never wake or move the host's pointer.
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                guard phase == .active, !bluetooth.isInputPaused else {
                    misses = 0
                    healthyChecks = 0
                    continue
                }
                if bluetooth.refreshInputSubscriptions() {
                    misses = 0
                    recoveryTimedOut = false
                    healthyChecks += 1
                    if monitorConnection && healthyChecks >= 6 {
                        healthyChecks = 0
                        bluetooth.idleBatteryNotification()
                    }
                    continue
                }
                healthyChecks = 0
                misses += 1
                if misses == 1 || misses == 3 || (monitorConnection && misses % 6 == 0) {
                    bluetooth.retryInputConnection()
                }
                if misses >= 3 { recoveryTimedOut = true }
                if !monitorConnection && misses >= 3 { return }
            }
        }
        .onChange(of: awake) { UIApplication.shared.isIdleTimerDisabled = $0 }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: phase) { value in
            if value != .active {
                panel = nil
                resetDrag()
                bluetooth.releaseAllInputs()
                if value == .background {
                    resumeAfterBackground = autoResume && !bluetooth.isInputPaused
                    if resumeAfterBackground { bluetooth.suspendInputs() } else { bluetooth.stop() }
                }
            } else {
                if resumeAfterBackground {
                    resumeAfterBackground = false
                    if autoResume { bluetooth.start(); bluetooth.releaseAllInputs() }
                }
                if !bluetooth.isInputPaused { retryGeneration += 1 }
            }
        }
        .onChange(of: monitorConnection) { _ in retryGeneration += 1 }
        .onChange(of: bluetooth.isInputPaused) { paused in
            if paused { panel = nil; resetDrag(); scrollOffset = 0; remainder = 0 }
        }
        .onChange(of: connected) { active in
            if !active { panel = nil; resetDrag(); bluetooth.releaseAllInputs(); retryGeneration += 1 }
            else { recoveryTimedOut = false }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "cursorarrow")
                .font(.system(size: 26, weight: .semibold))
                .foregroundColor(palette.accent)
                .frame(width: 49, height: 49)
                .background(palette.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 15))
            VStack(alignment: .leading, spacing: 3) {
                Text("pocketmouse").font(.system(size: 27, weight: .heavy, design: .rounded)).tracking(-1)
                Text("WIRELESS CONTROL / 13").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1).foregroundColor(palette.ink.opacity(0.55))
            }
            Spacer(minLength: 0)
            if batteryLevel >= 0 {
                VStack(spacing: 3) {
                    Image(systemName: "battery.100").font(.caption)
                    Text("\(Int(batteryLevel * 100))%").font(.caption2.monospacedDigit())
                }.foregroundColor(palette.accent).accessibilityLabel("Phone battery")
            }
            Button { resetDrag(); panel = .preferences } label: {
                Image(systemName: "slider.horizontal.3").font(.title3)
                    .frame(width: 44, height: 44).background(palette.card, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preferences")
        }
    }

    private var connection: some View {
        VStack(spacing: 8) {
        HStack(spacing: 10) {
            Circle().fill(ready ? palette.accent : .orange).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 3) {
                Text(ready ? "Ready to control" : (bluetooth.isInputPaused ? "Control paused" : (recoveryTimedOut ? "Connection not restored" : "Connecting…"))).font(.subheadline.bold()).lineLimit(1)
                Text(ready ? "Bluetooth HID" : (bluetooth.isInputPaused ? "Tap Resume or Reconnect" : (recoveryTimedOut ? "Check computer Bluetooth" : "Waiting for Bluetooth HID"))).font(.caption2).foregroundColor(palette.ink.opacity(0.65))
            }
            Spacer(minLength: 0)
            Button {
                if ready {
                    resumeAfterBackground = false
                    resetDrag()
                    bluetooth.suspendInputs()
                } else {
                    bluetooth.recoverSavedConnection()
                    retryGeneration += 1
                }
                Haptics.tap()
            } label: {
                Label(ready ? "Pause" : (connected ? "Resume" : "Reconnect"), systemImage: ready ? "pause.fill" : "antenna.radiowaves.left.and.right")
                    .font(.caption.bold())
                    .padding(.horizontal, 13).padding(.vertical, 11)
                    .foregroundColor(ready ? .white : palette.buttonInk)
                    .background(ready ? Color.red.opacity(0.76) : palette.accent, in: Capsule())
            }.buttonStyle(.plain)
        }
        if recoveryTimedOut && !connected && !bluetooth.isInputPaused {
            Text(bluetooth.connectionDiagnostic).font(.caption2.monospaced()).foregroundColor(palette.ink.opacity(0.7)).frame(maxWidth: .infinity, alignment: .leading)
            Button {
                resetDrag()
                bluetooth.recoverSavedConnection()
                retryGeneration += 1
            } label: {
                Label("Refresh saved connection", systemImage: "link").font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).foregroundColor(palette.accent)
            Button {
                resetDrag()
                bluetooth.restartInputSession()
                retryGeneration += 1
            } label: {
                Label("Restart Bluetooth session", systemImage: "arrow.clockwise")
                    .font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).foregroundColor(palette.accent)
            Button { help = true } label: {
                Label("Still not connected? Pairing help", systemImage: "questionmark.circle")
                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).foregroundColor(palette.accent)
        }
        }
        .padding(12)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 20))
    }

    private var trackpad: some View {
        HStack(spacing: 9) {
            if leftHanded { scrollStrip.frame(width: 53).allowsHitTesting(!dragInProgress).opacity(dragInProgress ? 0.35 : 1) }
            ZStack {
                RoundedRectangle(cornerRadius: 27).fill(LinearGradient(colors: [palette.surface, palette.background], startPoint: .topLeading, endPoint: .bottomTrailing)).opacity(palette == .sunset ? 0.48 : 1)
                if palette == .rgb {
                    PMRGBLighting(effect: rgbEffect, speed: rgbSpeed, animated: animateRGB && !reduceMotion && phase == .active, border: true, touchAt: rgbTouch ? rgbTouchAt : nil)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else {
                    RoundedRectangle(cornerRadius: 27).strokeBorder(palette.accent.opacity(0.46), lineWidth: 1)
                }
                VStack(spacing: 9) {
                    Image(systemName: dragMode ? "hand.point.up.left.fill" : "hand.draw").font(.system(size: 36, weight: .light)).foregroundColor(palette.accent)
                    Text(dragMode || dragInProgress ? "DRAG MODE" : "TRACKPAD").font(.system(size: 12, weight: .bold, design: .monospaced)).tracking(2.5)
                    Text(dragMode || dragInProgress ? "Slide to drag · Lift to release" : (quickDrag ? "Swipe · Tap · Double tap & hold to drag" : "Swipe · Tap · Two-finger scroll")).font(.caption2).foregroundColor(palette.ink.opacity(0.65)).multilineTextAlignment(.center)
                }.allowsHitTesting(false)
                TouchpadView(moveSensitivity: speed, scrollSensitivity: scrollSpeed,
                    onMove: { dx, dy in if ready && !dragInProgress { hid.move(dx: dx, dy: dy) } },
                    onScroll: { steps in if ready && !dragInProgress { hid.scroll(steps) } },
                    onLeftClick: { if ready { Haptics.tap(); hid.click(.left) } },
                    onRightClick: { if ready { Haptics.tap(); hid.click(.right) } },
                    dragMode: dragMode,
                    quickDrag: quickDrag,
                    pinchZoom: pinchZoom,
                    inputEnabled: ready && panel == nil,
                    onTouchStart: { if palette == .rgb && rgbTouch && !reduceMotion { rgbTouchAt = Date() } },
                    onDragReport: { held, dx, dy in
                        if held {
                            guard ready, panel == nil, !bluetooth.isInputPaused else { return }
                            dragInProgress = true
                            hid.sendMouse(MouseReport(buttons: .left, dX: dx, dY: dy))
                        } else {
                            dragInProgress = false
                            hid.sendMouse(.zero)
                        }
                    })
                    .allowsHitTesting(ready)
            }
            if !leftHanded { scrollStrip.frame(width: 53).allowsHitTesting(!dragInProgress).opacity(dragInProgress ? 0.35 : 1) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(ready ? 1 : 0.52)
    }

    private var scrollStrip: some View {
        VStack(spacing: 0) {
            Button { if ready && !dragInProgress { hid.scroll(3) } } label: {
                Image(systemName: "chevron.up").frame(maxWidth: .infinity).frame(height: 44)
            }.buttonStyle(.plain)
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(palette.accent.opacity(0.12))
                VStack(spacing: 8) {
                    Image(systemName: "arrow.up.and.down").font(.system(size: 19, weight: .medium))
                    Text("SCROLL").font(.system(size: 8, weight: .semibold, design: .monospaced))
                }.allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard ready, !dragInProgress else { return }
                    let delta = value.translation.height - scrollOffset
                    scrollOffset = value.translation.height
                    remainder -= delta * scrollSpeed / 10
                    let steps = max(-4, min(4, HIDInput.clamp(remainder)))
                    if steps != 0 { remainder = max(-1, min(1, remainder - CGFloat(steps))); hid.scroll(steps) }
                }
                .onEnded { _ in scrollOffset = 0; remainder = 0 })
            .accessibilityLabel("Scroll strip")
            Button { if ready && !dragInProgress { hid.scroll(-3) } } label: {
                Image(systemName: "chevron.down").frame(maxWidth: .infinity).frame(height: 44)
            }.buttonStyle(.plain)
        }
        .padding(5).foregroundColor(palette.accent)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 19))
        .allowsHitTesting(ready)
    }

    private var clicks: some View {
        HStack(spacing: 8) {
            clickButton(leftHanded ? "RIGHT" : "LEFT", button: leftHanded ? .right : .left)
            Button {
                guard ready, !dragInProgress else { return }
                if dragMode { resetDrag() } else { dragMode = true }
                Haptics.tap()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "hand.point.up.left")
                        .font(.title3)
                    Text(dragMode ? "DRAG ON" : "DRAG").font(.caption2.weight(.heavy))
                }
                .frame(maxWidth: .infinity).frame(height: 51)
                .foregroundColor(dragMode ? palette.buttonInk : palette.accent)
                .background(dragMode ? palette.accent : palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 17))
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .accessibilityLabel(dragMode ? "Turn drag mode off" : "Turn drag mode on")
            clickButton(leftHanded ? "LEFT" : "RIGHT", button: leftHanded ? .left : .right)
        }
    }

    private func clickButton(_ title: String, button: MouseButtons) -> some View {
        Button {
            guard ready, !dragInProgress, !dragMode else { return }
            Haptics.tap()
            hid.click(button)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "computermouse").font(.title3)
                Text(title).font(.caption.weight(.heavy))
            }
            .frame(maxWidth: .infinity).frame(height: 51).foregroundColor(palette.buttonInk)
            .background(palette.accent, in: RoundedRectangle(cornerRadius: 17))
        }.buttonStyle(.plain).disabled(!ready || dragMode || dragInProgress).opacity(ready && !dragMode && !dragInProgress ? 1 : 0.46)
    }

    private func resetDrag() {
        if dragInProgress { hid.sendMouse(.zero) }
        dragInProgress = false
        dragMode = false
    }

    private var tools: some View {
        HStack(spacing: 7) {
            tool("Type", "keyboard") { panel = .keyboard }
            tool("Media", "play.rectangle") { panel = .media }
            Button {
                resetDrag()
                resumeAfterBackground = false
                bluetooth.stop()
                panel = nil
                Haptics.tap()
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield").font(.system(size: 19, weight: .medium))
                    Text("Reset").font(.system(size: 9, weight: .semibold))
                }.frame(maxWidth: .infinity).frame(height: 51)
                    .foregroundColor(.orange)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
            }.buttonStyle(.plain).accessibilityLabel("Release all inputs and pause")
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { guard ready, !dragMode, !dragInProgress else { return }; Haptics.tap(); action() } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 51)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 15))
        }.buttonStyle(.plain).disabled(!ready || dragMode || dragInProgress).opacity(ready && !dragMode && !dragInProgress ? 1 : 0.46)
    }

    private var mediaPanel: some View {
        NavigationView {
            VStack(spacing: 24) {
                Image(systemName: "play.rectangle.fill").font(.system(size: 56)).foregroundColor(palette.accent)
                Text("Media remote").font(.largeTitle.bold())
                HStack(spacing: 12) {
                    tool("Previous", "backward.end.fill") { hid.tap(consumer: .scanPrev) }
                    tool("Play / pause", "playpause.fill") { hid.tap(consumer: .playPause) }
                    tool("Next", "forward.end.fill") { hid.tap(consumer: .scanNext) }
                }
                HStack(spacing: 12) {
                    tool("Volume −", "speaker.wave.1") { hid.tap(consumer: .volumeDown) }
                    tool("Mute", "speaker.slash") { hid.tap(consumer: .mute) }
                    tool("Volume +", "speaker.wave.3") { hid.tap(consumer: .volumeUp) }
                }
                Text("Controls the media and volume on your paired computer.").font(.footnote).foregroundColor(.secondary)
                Spacer()
            }.padding(24)
            .navigationTitle("Media").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { panel = nil } } }
        }.navigationViewStyle(.stack).preferredColorScheme(palette.scheme).tint(palette.accent)
    }

    private var tutorial: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Your phone. Your mouse.").font(.largeTitle.bold())
                    Label("Pair PocketMouse from your computer’s Bluetooth settings.", systemImage: "antenna.radiowaves.left.and.right")
                    Label("Swipe with one finger to move. Tap once to click.", systemImage: "hand.draw")
                    Label("Swipe with two fingers to scroll. Tap with two fingers to right-click.", systemImage: "arrow.up.and.down")
                    Label("Tap, then touch again quickly and hold while sliding to drag. Lift to release. You can also use the Drag button.", systemImage: "hand.point.up.left")
                    Label("Swipe with two fingers to scroll or pinch to zoom over a map. Double tap and hold to drag. No separate map mode.", systemImage: "map")
                    Label("Reset releases inputs and pauses control. Use Pause before disconnecting.", systemImage: "exclamationmark.shield")
                    Button { panel = nil } label: {
                        Text("Got it").font(.headline).frame(maxWidth: .infinity).padding(12)
                    }.buttonStyle(.borderedProminent)
                }.padding(24)
            }
            .navigationTitle("Getting started").navigationBarTitleDisplayMode(.inline)
        }.navigationViewStyle(.stack).preferredColorScheme(palette.scheme).tint(palette.accent)
    }

    private var preferences: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Make it yours").font(.largeTitle.bold())
                    Text("COLOR PALETTE").font(.caption.bold()).tracking(2)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(PMPalette.allCases, id: \.self) { item in
                            Button { palette = item } label: {
                                HStack {
                                    Circle().fill(item.accent).frame(width: 24, height: 24)
                                    .overlay {
                                        if item == .rgb {
                                            Circle().fill(AngularGradient(colors: PMRGBLighting.colors, center: .center))
                                        } else if item == .sunset {
                                            Circle().fill(LinearGradient(colors: [.orange, .pink, .purple, .teal], startPoint: .top, endPoint: .bottom))
                                        }
                                    }
                                    Text(item == .rgb ? "RGB" : (item == .sunset ? "Sunset Beach" : item.rawValue.capitalized)).font(.subheadline.bold()).foregroundColor(item.ink)
                                    Spacer(minLength: 0)
                                    if palette == item { Image(systemName: "checkmark.circle.fill").foregroundColor(item.accent) }
                                }.padding(12).background(item.surface, in: RoundedRectangle(cornerRadius: 13))
                            }.buttonStyle(.plain)
                        }
                    }
                    if palette == .rgb {
                        Toggle("Animated RGB lighting", isOn: $animateRGB)
                        Picker("Lighting effect", selection: $rgbEffect) {
                            ForEach(PMRGBEffect.allCases, id: \.self) { effect in Text(effect.rawValue).tag(effect) }
                        }
                        Picker("Lighting speed", selection: $rgbSpeed) {
                            ForEach(PMRGBSpeed.allCases, id: \.self) { speed in Text(speed.rawValue).tag(speed) }
                        }
                        Toggle("Touch-reactive glow", isOn: $rgbTouch)
                        PMRGBLighting(effect: rgbEffect, speed: rgbSpeed, animated: animateRGB && !reduceMotion && phase == .active, border: false, touchAt: nil)
                            .frame(height: 80).clipShape(RoundedRectangle(cornerRadius: 16))
                            .background(Color.black, in: RoundedRectangle(cornerRadius: 16))
                            .allowsHitTesting(false)
                        Text("Choose flowing waves, rotating spectrum, gentle pulses or steady lighting. Reduce Motion is respected.").font(.caption).foregroundColor(.secondary)
                    }
                    if palette == .sunset {
                        Toggle("Animate ocean waves", isOn: $animateBeach)
                        PMRealBeach(animated: animateBeach && !reduceMotion && phase == .active)
                            .frame(height: 130).clipShape(RoundedRectangle(cornerRadius: 16))
                            .allowsHitTesting(false).accessibilityHidden(true)
                        Text("Real ocean footage, muted and looped offline. Motion stops when disabled or when Reduce Motion is enabled.").font(.caption).foregroundColor(.secondary)
                        Link("Beach footage: Joaquim Baeta · CC BY 4.0 (cropped, shortened, muted and compressed)", destination: URL(string: "https://commons.wikimedia.org/wiki/File:Sunset_in_Pantai_Kukup.webm")!).font(.caption2)
                        Link("Video license", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!).font(.caption2)
                    }
                    Text("POINTER SPEED").font(.caption.bold()).tracking(2)
                    Slider(value: $speed, in: AppSettings.pointerSensitivityRange)
                    Text("SCROLL SPEED").font(.caption.bold()).tracking(2)
                    Slider(value: $scrollSpeed, in: AppSettings.scrollSensitivityRange)
                    Button("Reset speeds") { speed = AppSettings.defaultPointerSensitivity; scrollSpeed = AppSettings.defaultScrollSensitivity }
                    Divider()
                    Toggle("Double tap & hold to drag", isOn: $quickDrag)
                    Text("Single taps wait briefly to distinguish a drag. Use the LEFT button for instant clicks or a regular double-click.").font(.caption).foregroundColor(.secondary)
                    Toggle("Keep screen awake while connected", isOn: $keepAwake)
                    Toggle("Resume on return to app", isOn: $autoResume)
                    Toggle("Keep connection monitored", isOn: $monitorConnection)
                    Text("Checks Bluetooth while the app is open and retries if the connection drops. Does not move the computer cursor.").font(.caption).foregroundColor(.secondary)
                    Button("Refresh Bluetooth connection") {
                        resetDrag()
                        panel = nil
                        bluetooth.recoverSavedConnection()
                        retryGeneration += 1
                    }
                    Text(bluetooth.connectionDiagnostic).font(.caption2.monospaced()).foregroundColor(.secondary)
                    DisclosureGroup("Bluetooth activity log") {
                        Text(bluetooth.connectionLog).font(.caption2.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Copy Bluetooth log") { UIPasteboard.general.string = bluetooth.connectionLog }
                        Text("The log records Bluetooth events and service identifiers, not your keystrokes or device addresses. No input subscription means the computer has not completed HID setup.").font(.caption).foregroundColor(.secondary)
                    }
                    Button("Restart Bluetooth session") {
                        resetDrag()
                        panel = nil
                        bluetooth.restartInputSession()
                        retryGeneration += 1
                    }
                    Toggle("Left-handed layout", isOn: $leftHanded)
                    Toggle("Haptic feedback", isOn: $haptics)
                    Toggle("Pinch to zoom", isOn: $pinchZoom)
                    Text("Pinching sends mouse-wheel steps. Turn off for standard two-finger scrolling.").font(.caption).foregroundColor(.secondary)
                    Button("Show getting started guide") {
                        panel = nil
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 450_000_000)
                            if panel == nil { panel = .tutorial }
                        }
                    }
                    Text("Bluetooth name: \(bluetooth.localName)").font(.subheadline)
                    Text("Backgrounding pauses control. Optional resume restarts advertising when you return; manual Pause stays paused. Pause before disconnecting from your computer.").font(.caption).foregroundColor(.secondary)
                    Link("Source code & original project attribution", destination: URL(string: "https://github.com/josephgonzales431-netizen/PocketMouse")!).font(.footnote)
                    Text("PocketMouse 0.5.5 · Personal test build").font(.caption2).foregroundColor(.secondary)
                }.padding(22)
            }
            .navigationTitle("Preferences").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { panel = nil } } }
        }.navigationViewStyle(.stack).preferredColorScheme(palette.scheme).tint(palette.accent)
    }
}

private enum PMPalette: String, CaseIterable {
    case lagoon, ember, ultraviolet, rose, arctic, light, rgb, sunset
    var scheme: ColorScheme { self == .light ? .light : .dark }
    var ink: Color { self == .light ? Color(red: 0.08, green: 0.14, blue: 0.22) : .white }
    var buttonInk: Color { self == .light ? .white : .black }
    var card: Color { self == .light ? Color(red: 0.87, green: 0.92, blue: 0.97) : .white.opacity(0.08) }
    var base: Color { self == .light ? .white : Color(red: 0.035, green: 0.045, blue: 0.075) }
    var accent: Color {
        switch self {
        case .lagoon: return Color(red: 0.28, green: 0.94, blue: 0.77)
        case .ember: return Color(red: 1, green: 0.66, blue: 0.27)
        case .ultraviolet: return Color(red: 0.77, green: 0.62, blue: 1)
        case .rose: return Color(red: 1, green: 0.48, blue: 0.65)
        case .arctic: return Color(red: 0.48, green: 0.79, blue: 1)
        case .light: return Color(red: 0.06, green: 0.34, blue: 0.73)
        case .rgb: return Color(red: 0.72, green: 0.83, blue: 1)
        case .sunset: return Color(red: 1, green: 0.77, blue: 0.47)
        }
    }
    var background: Color {
        switch self {
        case .lagoon: return Color(red: 0.035, green: 0.15, blue: 0.18)
        case .ember: return Color(red: 0.22, green: 0.10, blue: 0.075)
        case .ultraviolet: return Color(red: 0.14, green: 0.075, blue: 0.25)
        case .rose: return Color(red: 0.23, green: 0.075, blue: 0.15)
        case .arctic: return Color(red: 0.065, green: 0.14, blue: 0.27)
        case .light: return Color(red: 0.94, green: 0.97, blue: 1)
        case .rgb: return Color(red: 0.055, green: 0.06, blue: 0.10)
        case .sunset: return Color(red: 0.12, green: 0.12, blue: 0.24)
        }
    }
    var surface: Color {
        switch self {
        case .lagoon: return Color(red: 0.06, green: 0.27, blue: 0.30)
        case .ember: return Color(red: 0.36, green: 0.19, blue: 0.10)
        case .ultraviolet: return Color(red: 0.25, green: 0.15, blue: 0.44)
        case .rose: return Color(red: 0.38, green: 0.14, blue: 0.25)
        case .arctic: return Color(red: 0.14, green: 0.25, blue: 0.42)
        case .light: return Color(red: 0.86, green: 0.92, blue: 0.99)
        case .rgb: return Color(red: 0.10, green: 0.11, blue: 0.17)
        case .sunset: return Color(red: 0.11, green: 0.18, blue: 0.26)
        }
    }
}

// Render only the decorative scene; the touchpad remains a separate view.
private struct PMRealBeach: View {
    let animated: Bool
    private var movie: URL? { Bundle.main.url(forResource: "SunsetBeach", withExtension: "mp4") }
    private var poster: UIImage? {
        guard let url = Bundle.main.url(forResource: "SunsetBeachPoster", withExtension: "jpg") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                } else {
                    PMSunsetBeach(animated: false)
                }
                if animated, let movie {
                    PMBeachVideo(url: movie)
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                }
                LinearGradient(colors: [Color.black.opacity(0.32), Color.black.opacity(0.10), Color.black.opacity(0.34)], startPoint: .top, endPoint: .bottom)
            }.clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct PMBeachVideo: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> BeachSurface {
        let view = BeachSurface()
        view.configure(url: url)
        return view
    }

    func updateUIView(_ uiView: BeachSurface, context: Context) {}

    static func dismantleUIView(_ uiView: BeachSurface, coordinator: ()) {
        uiView.stop()
    }

    final class BeachSurface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?

        func configure(url: URL) {
            isUserInteractionEnabled = false
            backgroundColor = .clear
            let queue = AVQueuePlayer()
            queue.isMuted = true
            queue.allowsExternalPlayback = false
            let item = AVPlayerItem(url: url)
            looper = AVPlayerLooper(player: queue, templateItem: item)
            player = queue
            if let video = layer as? AVPlayerLayer {
                video.videoGravity = .resizeAspectFill
                video.player = queue
            }
            queue.play()
        }

        func stop() {
            player?.pause()
            looper?.disableLooping()
            looper = nil
            player?.removeAllItems()
            (layer as? AVPlayerLayer)?.player = nil
            player = nil
        }
    }
}

// Offline fallback for builds that do not contain the optional video resources.
private struct PMSunsetBeach: View {
    let animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !animated)) { timeline in
            Canvas { context, size in
                let w = size.width, h = size.height
                let t = animated ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120) : 0
                let sky = Path(CGRect(origin: .zero, size: size))
                context.fill(sky, with: .linearGradient(Gradient(colors: [
                    Color(red: 0.13, green: 0.10, blue: 0.30),
                    Color(red: 0.43, green: 0.20, blue: 0.39),
                    Color(red: 0.93, green: 0.43, blue: 0.31),
                    Color(red: 1, green: 0.67, blue: 0.38),
                    Color(red: 0.20, green: 0.35, blue: 0.44),
                    Color(red: 0.06, green: 0.16, blue: 0.25)
                ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
                let horizon = h * 0.53
                let radius = min(w * 0.145, h * 0.13)
                let sunCenter = CGPoint(x: w * 0.69, y: horizon - radius * 0.32)
                let sun = Path(ellipseIn: CGRect(x: sunCenter.x - radius, y: sunCenter.y - radius, width: radius * 2, height: radius * 2))
                context.fill(sun, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.92, blue: 0.62), .orange]), startPoint: CGPoint(x: 0, y: sunCenter.y-radius), endPoint: CGPoint(x: 0, y: sunCenter.y+radius)))
                let water = Path(CGRect(x: 0, y: horizon, width: w, height: h-horizon))
                context.fill(water, with: .linearGradient(Gradient(colors: [
                    Color(red: 0.25, green: 0.39, blue: 0.49),
                    Color(red: 0.09, green: 0.35, blue: 0.42),
                    Color(red: 0.04, green: 0.19, blue: 0.27)
                ]), startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)))
                // Short golden reflections ripple across the water below the sun.
                for i in 0..<15 {
                    let f = Double(i) / 15
                    let y = horizon + CGFloat(f) * h * 0.36
                    let width = w * CGFloat(0.05 + 0.25 * f) * CGFloat(0.75 + 0.25 * sin(t * 1.6 + f * 12))
                    let x = sunCenter.x + CGFloat(sin(t * 0.8 + f * 8)) * w * 0.035
                    let reflection = Path(roundedRect: CGRect(x: x-width/2, y: y, width: width, height: max(1, h*0.003)), cornerRadius: 2)
                    context.fill(reflection, with: .color(Color.orange.opacity(0.25 + 0.25 * (1-f))))
                }
                for layer in 0..<5 {
                    let f = CGFloat(layer) / 4
                    let level = horizon + h * (0.045 + f * 0.40)
                    let amplitude = h * (0.005 + f * 0.014)
                    let phase = t * (0.65 + Double(layer) * 0.12) + Double(layer) * 1.7
                    var crest = Path()
                    var fill = Path()
                    for i in 0...64 {
                        let x = CGFloat(i) / 64 * w
                        let angle = Double(i) / 64 * Double.pi * (3 + Double(layer) * 0.4) + phase
                        let y = level + amplitude * CGFloat(sin(angle) + 0.26 * sin(angle * 2.1 - phase))
                        if i == 0 { crest.move(to: CGPoint(x: x, y: y)); fill.move(to: CGPoint(x: x, y: y)) }
                        else { crest.addLine(to: CGPoint(x: x, y: y)); fill.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    fill.addLine(to: CGPoint(x: w, y: h))
                    fill.addLine(to: CGPoint(x: 0, y: h))
                    fill.closeSubpath()
                    context.fill(fill, with: .color(Color(red: 0.04, green: 0.22 + Double(f) * 0.12, blue: 0.31).opacity(0.36)))
                    context.stroke(crest, with: .color(Color(red: 0.80, green: 0.93, blue: 0.90).opacity(0.25 + Double(f) * 0.31)), lineWidth: 0.8 + f * 1.7)
                }
                // Thin, breathing shoreline and foam.
                let shore = h * 0.94 + CGFloat(sin(t * 0.65)) * h * 0.012
                var sand = Path()
                sand.move(to: CGPoint(x: 0, y: shore))
                sand.addQuadCurve(to: CGPoint(x: w, y: shore-h*0.035), control: CGPoint(x: w*0.48, y: shore+h*0.035))
                sand.addLine(to: CGPoint(x: w, y: h))
                sand.addLine(to: CGPoint(x: 0, y: h))
                sand.closeSubpath()
                context.fill(sand, with: .color(Color(red: 0.68, green: 0.43, blue: 0.30).opacity(0.78)))
                var foam = Path()
                foam.move(to: CGPoint(x: 0, y: shore))
                foam.addQuadCurve(to: CGPoint(x: w, y: shore-h*0.035), control: CGPoint(x: w*0.48, y: shore+h*0.035))
                context.stroke(foam, with: .color(Color.white.opacity(0.56)), lineWidth: 2)
                // Keep text and controls legible over the scenery.
                context.fill(sky, with: .color(Color.black.opacity(0.22)))
            }
        }
    }
}

private enum PMRGBEffect: String, CaseIterable {
    case wave = "Wave", spectrum = "Spectrum", pulse = "Pulse", steady = "Steady"
}
private enum PMRGBSpeed: String, CaseIterable {
    case slow = "Slow", normal = "Normal", fast = "Fast"
    var period: Double {
        switch self { case .slow: return 14; case .normal: return 8; case .fast: return 4 }
    }
}
private struct PMRGBLighting: View {
    let effect: PMRGBEffect
    let speed: PMRGBSpeed
    let animated: Bool
    let border: Bool
    let touchAt: Date?
    static let colors: [Color] = [.pink, .purple, .blue, .cyan, .green, .yellow, .orange, .pink]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !animated || effect == .steady)) { context in
            let time = animated && effect != .steady ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: speed.period) / speed.period : 0
            let shift = sin(time * 2 * Double.pi) * 0.45
            let pulse = 0.58 + 0.32 * (0.5 + 0.5 * sin(time * 2 * Double.pi))
            let glow = animated && effect != .steady ? max(0, min(1, 1 - context.date.timeIntervalSince(touchAt ?? .distantPast) / 0.7)) : 0
            let rainbow = AngularGradient(gradient: Gradient(colors: Self.colors), center: .center, angle: .degrees(time * 360))
            let wave = LinearGradient(colors: Self.colors, startPoint: UnitPoint(x: -0.3 + shift, y: 0), endPoint: UnitPoint(x: 1.3 + shift, y: 1))
            let color = Color(hue: time, saturation: 0.8, brightness: 0.95)
            if border {
                ZStack {
                    if effect == .wave {
                        RoundedRectangle(cornerRadius: 27).strokeBorder(wave, lineWidth: 3)
                    } else if effect == .pulse {
                        RoundedRectangle(cornerRadius: 27).strokeBorder(color.opacity(pulse), lineWidth: 3)
                    } else {
                        RoundedRectangle(cornerRadius: 27).strokeBorder(rainbow, lineWidth: 3)
                    }
                    RoundedRectangle(cornerRadius: 27).strokeBorder(Color.white.opacity(glow * 0.35), lineWidth: 5)
                }
            } else {
                ZStack {
                    if effect == .wave { wave.opacity(0.23) }
                    else if effect == .pulse { color.opacity(pulse * 0.23) }
                    else { rainbow.opacity(0.20) }
                    Color.white.opacity(glow * 0.08)
                }
            }
        }
    }
}

private struct PMKeyboard: View {
    let accent: Color
    let scheme: ColorScheme
    @EnvironmentObject private var bluetooth: HIDPeripheral
    @Environment(\.hid) private var hid
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var text = ""
    @State private var sending = false
    @State private var task: Task<Void, Never>?
    private var ready: Bool { bluetooth.hasInputSubscribers && !bluetooth.isInputPaused && phase == .active }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Send text").font(.largeTitle.bold())
                    Text("Type here first. Nothing is sent until you tap Send. Supports US keyboard characters.").font(.subheadline).foregroundColor(.secondary)
                    TextField("Type your message", text: $text).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button { sendText() } label: {
                        Label(sending ? "Sending…" : "Send to computer", systemImage: "paperplane.fill").frame(maxWidth: .infinity).padding(10)
                    }.buttonStyle(.borderedProminent).disabled(!ready || sending || text.isEmpty)
                    HStack { key("Esc", .escape); key("Tab", .tab); key("Delete", .backspace); key("Enter", .return) }
                    HStack { key("←", .leftArrow); key("↑", .upArrow); key("↓", .downArrow); key("→", .rightArrow) }
                    Text("Modifier shortcuts are disabled in this stability build.").font(.caption).foregroundColor(.secondary)
                }.padding(22)
            }
            .navigationTitle("Keyboard").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { cancel(); dismiss() } } }
        }
        .navigationViewStyle(.stack).preferredColorScheme(scheme).tint(accent)
        .onDisappear { cancel() }
        .onChange(of: phase) { if $0 != .active { cancel() } }
        .onChange(of: ready) { if !$0 { cancel() } }
    }

    private func key(_ label: String, _ code: Keycode) -> some View {
        Button { if ready && !sending { hid.tap(code) } } label: {
            Text(label).font(.subheadline.bold()).frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).disabled(!ready || sending)
    }

    private func sendText() {
        guard ready, !sending else { return }
        let message = text
        sending = true
        task = Task { @MainActor in
            for character in message {
                guard !Task.isCancelled, bluetooth.hasInputSubscribers, !bluetooth.isInputPaused else { break }
                hid.type(character)
                try? await Task.sleep(nanoseconds: 35_000_000)
            }
            if !Task.isCancelled {
                text = ""
                sending = false
                task = nil
            }
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        sending = false
        bluetooth.releaseAllInputs()
    }
}
#endif
