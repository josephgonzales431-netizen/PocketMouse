#if os(iOS)
import BTHIDKit
import SwiftUI
import UIKit

struct PocketMouseHome: View {
    @EnvironmentObject private var bluetooth: HIDPeripheral
    @Environment(\.hid) private var hid
    @Environment(\.scenePhase) private var phase
    @AppStorage(AppSettings.touchpadSensitivityKey) private var speed = AppSettings.defaultPointerSensitivity
    @AppStorage(AppSettings.scrollSensitivityKey) private var scrollSpeed = AppSettings.defaultScrollSensitivity
    @AppStorage("pocketmousePaletteV3") private var palette = PMPalette.lagoon
    @State private var panel: Panel?
    @State private var scrollOffset: CGFloat = 0
    @State private var remainder: CGFloat = 0
    @State private var help = false
    @State private var dragMode = false
    @State private var dragInProgress = false
    private enum Panel: String, Identifiable {
        case keyboard, preferences
        var id: String { rawValue }
    }

    private var connected: Bool { bluetooth.hasInputSubscribers }
    private var ready: Bool { connected && !bluetooth.isInputPaused && phase == .active }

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
        .background(LinearGradient(colors: [palette.background, Color(red: 0.035, green: 0.045, blue: 0.075)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
        .foregroundColor(.white)
        .preferredColorScheme(.dark)
        .tint(palette.accent)
        .sheet(item: $panel, onDismiss: { bluetooth.releaseAllInputs() }) { selected in
            switch selected {
            case .keyboard: PMKeyboard(accent: palette.accent)
            case .preferences: preferences
            }
        }
        .alert("Pair your computer", isPresented: $help) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Keep PocketMouse open. On your Chromebook, open Bluetooth settings, select Pair new device, and choose the name shown in Preferences. Pause control before disconnecting.")
        }
        .onChange(of: phase) { value in
            if value != .active {
                panel = nil
                resetDrag()
                bluetooth.releaseAllInputs()
                if value == .background { bluetooth.stop() }
            }
        }
        .onChange(of: bluetooth.isInputPaused) { paused in
            if paused { panel = nil; resetDrag(); scrollOffset = 0; remainder = 0 }
        }
        .onChange(of: connected) { active in
            if !active { panel = nil; resetDrag(); bluetooth.releaseAllInputs() }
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
                Text("WIRELESS CONTROL / 04").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1).foregroundColor(.white.opacity(0.55))
            }
            Spacer(minLength: 0)
            Button { resetDrag(); panel = .preferences } label: {
                Image(systemName: "slider.horizontal.3").font(.title3)
                    .frame(width: 44, height: 44).background(.white.opacity(0.09), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preferences")
        }
    }

    private var connection: some View {
        HStack(spacing: 10) {
            Circle().fill(ready ? palette.accent : .orange).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 3) {
                Text(ready ? "Ready to control" : (bluetooth.isInputPaused ? "Control paused" : "Pair your computer")).font(.subheadline.bold()).lineLimit(1)
                Text(ready ? "Bluetooth HID" : (bluetooth.isAdvertising ? "Discoverable" : "Start to reconnect")).font(.caption2).foregroundColor(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            Button {
                if ready {
                    resetDrag()
                    bluetooth.stop()
                } else {
                    bluetooth.start()
                    bluetooth.releaseAllInputs()
                    if !connected { help = true }
                }
                Haptics.tap()
            } label: {
                Label(ready ? "Pause" : "Connect", systemImage: ready ? "pause.fill" : "antenna.radiowaves.left.and.right")
                    .font(.caption.bold())
                    .padding(.horizontal, 13).padding(.vertical, 11)
                    .foregroundColor(ready ? .white : .black)
                    .background(ready ? Color.red.opacity(0.76) : palette.accent, in: Capsule())
            }.buttonStyle(.plain)
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20))
    }

    private var trackpad: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 27).fill(LinearGradient(colors: [palette.surface, palette.background], startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: 27).strokeBorder(palette.accent.opacity(0.46), lineWidth: 1)
                VStack(spacing: 9) {
                    Image(systemName: dragMode ? "hand.point.up.left.fill" : "hand.draw").font(.system(size: 36, weight: .light)).foregroundColor(palette.accent)
                    Text(dragMode ? "DRAG MODE" : "TRACKPAD").font(.system(size: 12, weight: .bold, design: .monospaced)).tracking(2.5)
                    Text(dragMode ? "Slide to drag · Lift to release" : "Swipe · Tap · Two-finger scroll").font(.caption2).foregroundColor(.white.opacity(0.65)).multilineTextAlignment(.center)
                }.allowsHitTesting(false)
                TouchpadView(moveSensitivity: speed, scrollSensitivity: scrollSpeed,
                    onMove: { dx, dy in if ready { hid.move(dx: dx, dy: dy) } },
                    onScroll: { steps in if ready { hid.scroll(steps) } },
                    onLeftClick: { if ready { Haptics.tap(); hid.click(.left) } },
                    onRightClick: { if ready { Haptics.tap(); hid.click(.right) } },
                    dragMode: dragMode,
                    inputEnabled: ready && panel == nil,
                    onDragReport: { held, dx, dy in
                        if held {
                            guard ready, panel == nil, dragMode, !bluetooth.isInputPaused else { return }
                            dragInProgress = true
                            hid.sendMouse(MouseReport(buttons: .left, dX: dx, dY: dy))
                        } else {
                            dragInProgress = false
                            hid.sendMouse(.zero)
                        }
                    })
                    .allowsHitTesting(ready)
            }
            scrollStrip.frame(width: 53).allowsHitTesting(!dragMode).opacity(dragMode ? 0.35 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(ready ? 1 : 0.52)
    }

    private var scrollStrip: some View {
        VStack(spacing: 0) {
            Button { if ready { hid.scroll(3) } } label: {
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
                    guard ready else { return }
                    let delta = value.translation.height - scrollOffset
                    scrollOffset = value.translation.height
                    remainder -= delta * scrollSpeed / 8
                    let steps = HIDInput.clamp(remainder)
                    if steps != 0 { remainder -= CGFloat(steps); hid.scroll(steps) }
                }
                .onEnded { _ in scrollOffset = 0; remainder = 0 })
            .accessibilityLabel("Scroll strip")
            Button { if ready { hid.scroll(-3) } } label: {
                Image(systemName: "chevron.down").frame(maxWidth: .infinity).frame(height: 44)
            }.buttonStyle(.plain)
        }
        .padding(5).foregroundColor(palette.accent)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 19))
        .allowsHitTesting(ready)
    }

    private var clicks: some View {
        HStack(spacing: 8) {
            clickButton("LEFT", button: .left)
            Button {
                guard ready else { return }
                if dragMode { resetDrag() } else { dragMode = true }
                Haptics.tap()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "hand.point.up.left")
                        .font(.title3)
                    Text(dragMode ? "DRAG ON" : "DRAG").font(.caption2.weight(.heavy))
                }
                .frame(maxWidth: .infinity).frame(height: 51)
                .foregroundColor(dragMode ? .black : palette.accent)
                .background(dragMode ? palette.accent : palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 17))
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .accessibilityLabel(dragMode ? "Turn drag mode off" : "Turn drag mode on")
            clickButton("RIGHT", button: .right)
        }
    }

    private func clickButton(_ title: String, button: MouseButtons) -> some View {
        Button {
            guard ready else { return }
            Haptics.tap()
            hid.click(button)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "computermouse").font(.title3)
                Text(title).font(.caption.weight(.heavy))
            }
            .frame(maxWidth: .infinity).frame(height: 51).foregroundColor(.black)
            .background(palette.accent, in: RoundedRectangle(cornerRadius: 17))
        }.buttonStyle(.plain).disabled(!ready || dragMode).opacity(ready && !dragMode ? 1 : 0.46)
    }

    private func resetDrag() {
        if dragInProgress { hid.sendMouse(.zero) }
        dragInProgress = false
        dragMode = false
    }

    private var tools: some View {
        HStack(spacing: 7) {
            tool("Type", "keyboard") { panel = .keyboard }
            tool("Volume −", "speaker.wave.1") { hid.tap(consumer: .volumeDown) }
            tool("Play", "playpause.fill") { hid.tap(consumer: .playPause) }
            tool("Volume +", "speaker.wave.3") { hid.tap(consumer: .volumeUp) }
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { guard ready, !dragMode else { return }; Haptics.tap(); action() } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 51)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
        }.buttonStyle(.plain).disabled(!ready || dragMode).opacity(ready && !dragMode ? 1 : 0.46)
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
                                    Text(item.rawValue.capitalized).font(.subheadline.bold())
                                    Spacer(minLength: 0)
                                    if palette == item { Image(systemName: "checkmark.circle.fill") }
                                }.padding(12).background(item.surface, in: RoundedRectangle(cornerRadius: 13))
                            }.buttonStyle(.plain)
                        }
                    }
                    Text("POINTER SPEED").font(.caption.bold()).tracking(2)
                    Slider(value: $speed, in: AppSettings.pointerSensitivityRange)
                    Text("SCROLL SPEED").font(.caption.bold()).tracking(2)
                    Slider(value: $scrollSpeed, in: AppSettings.scrollSensitivityRange)
                    Button("Reset speeds") { speed = AppSettings.defaultPointerSensitivity; scrollSpeed = AppSettings.defaultScrollSensitivity }
                    Divider()
                    Text("Bluetooth name: \(bluetooth.localName)").font(.subheadline)
                    Text("Leaving the app pauses control. Resume when you return. Pause before disconnecting from your computer.").font(.caption).foregroundColor(.secondary)
                    Link("Source code & original project attribution", destination: URL(string: "https://github.com/josephgonzales431-netizen/PocketMouse")!).font(.footnote)
                    Text("PocketMouse 0.4.0 · Personal test build").font(.caption2).foregroundColor(.secondary)
                }.padding(22)
            }
            .navigationTitle("Preferences").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { panel = nil } } }
        }.navigationViewStyle(.stack).preferredColorScheme(.dark).tint(palette.accent)
    }
}

private enum PMPalette: String, CaseIterable {
    case lagoon, ember, ultraviolet, rose, arctic
    var accent: Color {
        switch self {
        case .lagoon: return Color(red: 0.28, green: 0.94, blue: 0.77)
        case .ember: return Color(red: 1, green: 0.66, blue: 0.27)
        case .ultraviolet: return Color(red: 0.77, green: 0.62, blue: 1)
        case .rose: return Color(red: 1, green: 0.48, blue: 0.65)
        case .arctic: return Color(red: 0.48, green: 0.79, blue: 1)
        }
    }
    var background: Color {
        switch self {
        case .lagoon: return Color(red: 0.035, green: 0.15, blue: 0.18)
        case .ember: return Color(red: 0.22, green: 0.10, blue: 0.075)
        case .ultraviolet: return Color(red: 0.14, green: 0.075, blue: 0.25)
        case .rose: return Color(red: 0.23, green: 0.075, blue: 0.15)
        case .arctic: return Color(red: 0.065, green: 0.14, blue: 0.27)
        }
    }
    var surface: Color {
        switch self {
        case .lagoon: return Color(red: 0.06, green: 0.27, blue: 0.30)
        case .ember: return Color(red: 0.36, green: 0.19, blue: 0.10)
        case .ultraviolet: return Color(red: 0.25, green: 0.15, blue: 0.44)
        case .rose: return Color(red: 0.38, green: 0.14, blue: 0.25)
        case .arctic: return Color(red: 0.14, green: 0.25, blue: 0.42)
        }
    }
}

private struct PMKeyboard: View {
    let accent: Color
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
        .navigationViewStyle(.stack).preferredColorScheme(.dark).tint(accent)
        .onDisappear { cancel() }
        .onChange(of: phase) { if $0 != .active { cancel() } }
        .onChange(of: ready) { if !$0 { cancel() } }
    }

    private func key(_ label: String, _ code: Keycode) -> some View {
        Button { if ready && !sending { hid.tap(code) } } label: {
            Text(label).font(.subheadline.bold()).frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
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
