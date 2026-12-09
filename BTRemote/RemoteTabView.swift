import BTHIDKit
import Foundation
import SwiftUI

enum RemoteMode: String {
    case mouse, keyboard, remote
}

struct RemoteTabView: View {
    let goToSetup: () -> Void

    @AppStorage(AppSettings.remoteModeKey) private var mode = RemoteMode.mouse
    @AppStorage(AppSettings.liveTypingKey) private var liveTyping = true

    var body: some View {
        #if os(macOS)
            NavigationStack { titledContent }
        #else
            NavigationView { titledContent }
                .navigationViewStyle(.stack)
        #endif
    }

    private var titledContent: some View {
        VStack(spacing: 0) {
            Picker("Control mode", selection: $mode) {
                Label("Mouse", systemImage: "computermouse").tag(RemoteMode.mouse)
                Label("Keyboard", systemImage: "keyboard").tag(RemoteMode.keyboard)
                Label("Media", systemImage: "play.rectangle").tag(RemoteMode.remote)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            content
        }
            .navigationTitle("PocketMouse")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .toolbar { menu }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .mouse: PocketMousePanel(goToSetup: goToSetup)
        case .keyboard: KeyboardView(goToSetup: goToSetup)
        case .remote: RemoteView(goToSetup: goToSetup)
        }
    }

    @ToolbarContentBuilder
    private var menu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker(L10n.Remote.mode, selection: $mode) {
                    Label("Mouse", systemImage: "computermouse").tag(RemoteMode.mouse)
                    Label(L10n.Tab.keyboard, systemImage: "keyboard").tag(RemoteMode.keyboard)
                    Label(L10n.Tab.remote, systemImage: "gamecontroller").tag(RemoteMode.remote)
                }
                if mode == .keyboard {
                    Toggle(L10n.Keyboard.liveTyping, isOn: $liveTyping)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
        }
    }
}

struct NotConnectedView: View {
    let icon: String
    let goToSetup: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 56))
                .foregroundColor(.secondary)
            Text(L10n.Remote.notConnectedTitle)
                .font(.title2.weight(.semibold))
            Text(L10n.Remote.notConnectedMessage)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button(L10n.Remote.openSetup, action: goToSetup)
                .buttonStyle(.borderedProminent)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
    #Preview {
        RemoteTabView(goToSetup: {})
    }
#endif


struct PocketMousePanel: View {
    let goToSetup: () -> Void
    @Environment(\.hid) private var hid
    @AppStorage(HIDSettings.developerModeKey) private var developerMode = false
    @AppStorage(AppSettings.touchpadSensitivityKey) private var sensitivity = AppSettings.defaultPointerSensitivity
    @AppStorage("pocketmouseTheme") private var theme = PocketTheme.ocean
    @State private var focusMode = false

    var body: some View {
        Group {
            if hid.isConnected || developerMode {
                GeometryReader { geo in
                    VStack(spacing: 14) {
                        header
                        if geo.size.width > geo.size.height {
                            HStack(spacing: 14) {
                                pad
                                VStack(spacing: 10) {
                                    shortcutGrid
                                    speedControl
                                }.frame(width: geo.size.width * 0.42)
                            }
                        } else {
                            pad
                            shortcutGrid
                            speedControl
                        }
                    }
                    .padding(16)
                }
            } else {
                NotConnectedView(icon: "computermouse", goToSetup: goToSetup)
            }
        }
        .background(theme.color.opacity(0.055).ignoresSafeArea())
        .tint(theme.color)
        #if os(iOS)
        .fullScreenCover(isPresented: $focusMode) { focusScreen }
        #else
        .sheet(isPresented: $focusMode) { focusScreen.frame(minWidth: 440, minHeight: 500) }
        #endif
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text("TRACKPAD")
                    .font(.caption.weight(.bold))
                    .tracking(2)
                    .foregroundColor(.secondary)
                Label(hid.isConnected ? "Connected" : "Preview only",
                      systemImage: hid.isConnected ? "checkmark.circle.fill" : "circle.dotted")
                    .font(.headline)
                    .foregroundColor(hid.isConnected ? .green : .secondary)
            }
            Spacer()
            Menu {
                Picker("Accent color", selection: $theme) {
                    ForEach(PocketTheme.allCases, id: \.self) { item in
                        Text(item.rawValue.capitalized).tag(item)
                    }
                }
            } label: {
                Image(systemName: "paintpalette")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .background(theme.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 13))
            }
            .accessibilityLabel("Accent color")
            Button {
                focusMode = true
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .background(theme.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 13))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Full screen trackpad")
        }
    }

    private var pad: some View {
        TrackpadPanel(hid: hid, accent: theme.color)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(hid.isConnected)
    }

    private var focusScreen: some View {
        VStack(spacing: 12) {
            HStack {
                Label(hid.isConnected ? "Connected" : "Disconnected",
                      systemImage: "antenna.radiowaves.left.and.right")
                    .font(.headline)
                    .foregroundColor(hid.isConnected ? .green : .secondary)
                Spacer()
                Button("Done") { focusMode = false }
                    .buttonStyle(.borderedProminent)
            }
            pad
            Text("One finger to move • Tap to click • Two fingers to scroll")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .tint(theme.color)
        .background(theme.color.opacity(0.055).ignoresSafeArea())
    }

    private var shortcutGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CHROME SHORTCUTS")
                .font(.caption2.weight(.bold))
                .tracking(1.5)
                .foregroundColor(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                shortcut("Copy", "doc.on.doc") { hid.tap(.c, modifiers: .leftCtrl) }
                shortcut("Paste", "clipboard") { hid.tap(.v, modifiers: .leftCtrl) }
                shortcut("New tab", "plus.square") { hid.tap(.t, modifiers: .leftCtrl) }
                shortcut("Back", "arrow.left") { hid.tap(.leftArrow, modifiers: .leftAlt) }
                shortcut("Refresh", "arrow.clockwise") { hid.tap(.r, modifiers: .leftCtrl) }
                shortcut("Play / pause", "playpause") { hid.tap(consumer: .playPause) }
            }
        }
    }

    private func shortcut(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            guard hid.isConnected else { return }
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                Text(title).font(.caption2.weight(.medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 53)
            .foregroundColor(.primary)
            .background(theme.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!hid.isConnected)
    }

    private var speedControl: some View {
        HStack(spacing: 10) {
            Image(systemName: "tortoise")
            Slider(value: $sensitivity, in: AppSettings.pointerSensitivityRange)
                .accessibilityLabel("Pointer speed")
            Image(systemName: "hare")
            Text(String(format: "%.1f", sensitivity))
                .font(.caption.monospacedDigit())
                .frame(minWidth: 30)
        }
        .foregroundColor(.secondary)
    }
}

private enum PocketTheme: String, CaseIterable {
    case ocean, mint, violet, sunset

    var color: Color {
        switch self {
        case .ocean: return .blue
        case .mint: return .teal
        case .violet: return .purple
        case .sunset: return .orange
        }
    }
}
