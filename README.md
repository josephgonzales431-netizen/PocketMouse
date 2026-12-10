# PocketMouse

PocketMouse is an independent, open-source personal-use fork of [Bluetooth HID Remote](https://github.com/jqssun/darwin-bt-remote) by jqssun. It adds a mouse-first interface for controlling a paired Chromebook from an iPhone. The original Bluetooth implementation is credited and has been modified for safer input handling; the AGPL-3.0-only license remains intact. This fork is not the upstream App Store app. Personal test builds are unsigned and require compatible signing before installation. No public App Store release is planned without resolving licensing and signing requirements.

## Version 0.5.2 — idle connection recovery, map gestures and new themes

- Add a high-contrast Light palette and an RGB gaming-style palette with a slowly rotating rainbow trackpad border. RGB lighting is cosmetic, can be disabled, and respects Reduce Motion. Existing palettes remain available.

- Defer the first trackpad tap while recognizing a quick drag; cancel it when the second touch starts a drag. This avoids sending a double-click that can zoom a map. Single trackpad clicks have a short delay with quick drag enabled; explicit LEFT clicks remain immediate.
- Map mode recognizes both two-finger vertical movement and pinch gestures, locks the gesture type, and sends paced individual mouse-wheel steps instead of bursts. No keyboard modifier or native precision scrolling is used; the computer application determines the zoom behavior.

- Foreground subscription checks every five seconds, with recurring discovery retries after a lost connection.
- Keep the iPhone awake during initial recovery if enabled; respect manual Pause and backgrounding.
- Only send an idle battery-level notification to a subscribed host; never synthesize pointer movement or keypresses to keep a computer awake.
- Route reports only to actual characteristic subscribers; clear stale queues when input subscriptions disappear.
- Explicit Restart Bluetooth session action without deleting pairings.
- Keeps the existing gestures, map controls and themes; previous device-tested 0.5.1 preserved in `backup-v0.5.1-tested`.

An iOS peripheral cannot guarantee that a sleeping or disconnected computer will reconnect. Idle monitoring and restart require real-device validation.

## Version 0.5.1 — reconnection recovery

- Reconcile input subscriptions with CoreBluetooth, retry discovery a limited number of times on launch/resume, and request GATT service rediscovery when no input subscribers are available.
- A Reconnect action and pairing help replace the misleading immediate pairing prompt.
- No pairing deletion, HID report map changes, or new mouse gestures. Manual Pause remains respected.
- Force-quitting is controlled by iOS and the host may retain stale connection state; automatic reconnection cannot be guaranteed. If recovery fails, disconnect and reconnect on the computer.
- Previous tested version preserved in `backup-v0.5.0-tested`.

## Version 0.5.0 — usability update

- Optional double-tap-and-hold dragging alongside the tested manual Drag mode.
- Map toolbar with pan and ordinary mouse-wheel zoom steps; cursor must be over a map that supports wheel zoom.
- Separate media controls, phone battery display, keep-awake option, left-handed layout, haptic feedback toggle, and first-run guide.
- Emergency Reset releases inputs and pauses control; optional foreground resume restarts advertising after backgrounding, but does not override a manual pause.
- No new Ctrl shortcuts or pinch gestures in this build. Bluetooth host reconnection is OS-dependent.
- The device-tested 0.4.0 build is preserved in `backup-v0.4.0-tested`.

New gestures and safety behavior need hardware validation before daily work use.

## Version 0.4.0 — click and drag

- Dedicated Drag mode for map panning, selection, and drag-and-drop.
- Position the pointer normally, tap Drag, then swipe with one finger. Each touch presses the left mouse button, carries the held button bit with movement, and releases when lifted or cancelled.
- Tap Drag again to return to normal pointer movement and scrolling. Other mouse controls are disabled while Drag mode is armed to avoid conflicting reports.
- Drag mode resets on pause, loss of connection, backgrounding, and opening preferences.
- Preserves the 0.3.0 Bluetooth notification queue and dashboard. The previous build is saved in `backup-v0.3.0`.

Real-device testing is required; test dragging on a harmless page before using work maps.

## Version 0.3.0 — stability-first iPhone redesign

- Ordered, bounded BLE notification buffering instead of overwriting one pending report.
- Neutral reports on pause and lifecycle transitions; no stale relative mouse movement on subscription.
- New touch state machine separates one-finger pointer motion from two-finger wheel input.
- Dedicated scroll strip, explicit pause/resume, and mouse-only default dashboard.
- Keyboard is a separate, deliberate-send sheet. Modifier-based quick shortcuts are temporarily removed.
- Original artwork and custom dashboard; retains attribution and AGPL-3.0-only license.
- The 0.2.0 build is retained in `backup-v0.2.0`; 0.1.0 remains in `backup-v0.1.0-tested`.

This is an experimental stability update. Release delivery cannot be guaranteed if a host disconnects abruptly. Test on a blank browser tab, pause control before disconnecting, and disable Bluetooth on the host if input gets stuck. No claims of fixed hardware behavior until tested.

## Version 0.2.0 — personal test upgrade

- Mouse-first dashboard with full-screen focus mode, direct mode switching, and four accent colors.
- Chrome keyboard shortcuts and media play/pause.
- Custom iPhone icon generated at build time.
- Preserves the upstream HID stack, keyboard/media controls, and the same PocketMouse bundle identifier.
- The first device-tested release is preserved in branch `backup-v0.1.0-tested`.

Run the PocketMouse iPhone Test Build workflow to generate an unsigned IPA, then sign it locally using your chosen personal signing tool. Bluetooth reconnection and all new controls require real-device testing.

---

# Bluetooth HID Remote for iOS & macOS

[![Stars](https://img.shields.io/github/stars/jqssun/darwin-bt-remote?label=stars&logo=GitHub)](https://github.com/jqssun/darwin-bt-remote)
[![GitHub](https://img.shields.io/github/downloads/jqssun/darwin-bt-remote/total?label=GitHub&logo=GitHub)](https://github.com/jqssun/darwin-bt-remote/releases)
[![license](https://img.shields.io/badge/License-AGPLv3-blue.svg)](LICENSE)
[![build](https://img.shields.io/github/actions/workflow/status/jqssun/darwin-bt-remote/build.yml?label=build)](https://github.com/jqssun/darwin-bt-remote/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/jqssun/darwin-bt-remote)](https://github.com/jqssun/darwin-bt-remote/releases)

**Remote** is the first device-agnostic open-source app that turns an iPhone, iPad, or Mac into a generic Bluetooth keyboard, mouse, and trackpad, and that works reliably across every major platform. Use any Apple device as a serverless wireless remote for anything that accepts Bluetooth input, with no companion app needed on the target.

As the Apple counterpart of [BT Remote for Android](https://github.com/jqssun/android-bt-remote), it acts as a Bluetooth HID controller for Windows, Linux, macOS, iOS (and iPadOS), tvOS, Android (and Android TV, Google TV, Fire OS), ChromeOS, and SteamOS, plus any other host that supports a standard Bluetooth keyboard or mouse.

Unlike network remote-control tools, it needs nothing installed on the target and relies solely on the host's built-in Bluetooth HID support. Your Apple device presents itself as a standard [Bluetooth Human Interface Device (HID)](https://www.bluetooth.com/specifications/specs/hid-service-specification/) and sends keyboard, media, and mouse input directly over Bluetooth. It also features a direct input mode where you can forward the currently connected hardware input straight to the target device.

[<img height="48" alt="Get it on App Store" src="https://jqssun.github.io/images/badges/apple-app-store.svg">](https://apps.apple.com/app/id6778921831)
[<img height="48" alt="Get it on GitHub" src="https://jqssun.github.io/images/badges/github.svg">](https://github.com/jqssun/darwin-bt-remote/releases/latest)

| Devices | Android | Apple (iOS or macOS) | Windows |
| :---: | :---: | :---: | :---: |
| **iOS Controller** | <video loop src='https://github.com/user-attachments/assets/7a1853ba-d4b0-4def-97dc-4de5f4a5a114' alt="iOS controlling Android" width="260"></video> | <video loop src='https://github.com/user-attachments/assets/bab84d16-b154-40d4-b9ed-f27c462b67b0' alt="iOS controlling macOS" width="260"></video> | <video loop src='https://github.com/user-attachments/assets/ad35c59a-f1bb-4e09-a53c-2433c37ade7a' alt="iOS controlling Windows" width="260"></video> |
| **macOS Controller** | <video loop src='https://github.com/user-attachments/assets/da88c42e-680c-43d2-8263-0180486860e0' alt="macOS controlling Android" width="260"></video> | <video loop src='https://github.com/user-attachments/assets/913a7cb7-b9d4-4d33-be6f-0262dc1ea8d2' alt="macOS controlling iOS" width="260"></video> | <video loop src='https://github.com/user-attachments/assets/d29c964a-3d34-400d-bc5d-fe1670c91c29' alt="macOS controlling Windows" width="260"></video> |

## Compatibility

- HID device (controller):
    - iOS 15 (iPadOS 15) and later
    - macOS 13 and later

- HID host (target):
    - Android 4 and later
    - Android TV, Google TV, and Fire OS
    - ChromeOS
    - iOS 13 (iPadOS 13) and later
    - iOS 4 and later (keyboard only)
    - tvOS 9.2 and later
    - Mac OS X 10.3 and later
    - Linux kernel 2.6 and later
    - SteamOS
    - Windows XP Service Pack 2 and later

## Implementation

The app includes two HID backends and picks the right one depending on platform:

| backend | profile | platform | path | description |
|---|---|---|---|---|
| Bluetooth Classic | HID Profile | macOS | [`BTHIDKit/Classic`](BTHIDKit/Sources/BTHIDKit/Classic) | IOBluetooth SDP record with L2CAP control and interrupt channels |
| Bluetooth Low Energy | HID over GATT Profile | macOS, iOS | [`BTHIDKit/LowEnergy`](BTHIDKit/Sources/BTHIDKit/LowEnergy) | CoreBluetooth peripheral exposing the HID service |

Both backends emit the same HID report descriptors, supporting HID usages for `mouse` (relative mouse input with scroll wheel), `keyboard` (with LED output reports for state indicators), `consumerControl` (for multimedia keys), and `systemControl` (including power and sleep management).

Check out [`build.sh`](build.sh) for development builds, or the [CI](.github/workflows/build.yml) for building with [`fastlane`](https://github.com/fastlane/fastlane).

## Development

This Bluetooth HID stack is manually developed over weeks of working around a list of undocumented platform behaviors to ensure it pairs and streams input fast and reliably on all OS versions above iOS 15 and macOS 13. Making changes to this stack is highly discouraged as it is likely to break SDP negotiation, GATT layout, or bonding handshake, with no clear error logs. Some key constraints to be aware of:

### iOS (HOGP)

- iOS exposes no HID device role, so the full HOGP GATT tree must be manually constructed in `CBPeripheralManager` and the existing implementation of service, characteristic, and descriptor layout must be adhered to for pairing and input streaming to consistently work
- SIG UUIDs must be declared with the full 128-bit canonical string since the 16-bit short form is rejected as system reserved
- `.extendedProperties` must not be set on Protocol Mode, Boot Keyboard Output, or Output Report characteristics since it implicitly appends a descriptor that alters the GATT layout and breaks host's HID binding
- Hosts may stall after subscribing until a baseline input report is pushed, and therefore an initial report on subscribe is required
- Encryption and bonding are mandatory, and a stale bond on either side triggers teardowns that only a full re-pair clears

### macOS (HIDP)

- `bluetoothd` binds the HID L2CAP ports at startup and always operates as the HID host; this means the stack is restricted to outbound connections and can never listen for inbound
- `bluetoothd` performs an SDP lookup for HID device record on the peer on every inbound attempt; Windows hosts expose no such record, so the daemon resets the connection
- `bluetoothd` withdraws competing outbound L2CAP channels, which surfaces on Windows as the outbound open failing with "No Resources Available"
- `bluetoothd` cannot be switched into device role by any SDP attribute or IOBluetooth flag, so in HIDP mode it can only reach stacks that accept device-initiated connections, namely Android; Windows is unreachable via HIDP by design

## License

[AGPL-3.0-only](LICENSE). Commercial license is available upon request.

Bundling this software into closed-source commercial applications, proprietary products, or App Store distributions without an explicit commercial license is copyright infringement.

## Version 0.5.3

Unified scroll and pinch gestures without a map mode. No time-gated wheel throttling. Drag releases before two-finger scrolling. RGB-only full-screen wave, spectrum, pulse and steady effects with speed and touch glow controls. Background suspension retains HID services where possible; retries no longer repeatedly cycle the service database. Bluetooth pairing remains controlled by the host and iOS; reconnection is not guaranteed.

## Version 0.5.4

Sunset Beach theme with procedural animated ocean waves, golden reflection, and shoreline, with a separate animation toggle. Existing gesture and RGB code retained. Opt in to iOS peripheral state preservation/restoration and adopt restored GATT services when available; expose connection diagnostics and explicit saved-connection refresh. No pairing keys are deleted and no promise of force-quit or update recovery is made. Verify with the paired computer.

### Real Sunset Beach (build 12)

Replaces the animated illustration with a bundled, muted portrait video from real sunset footage, with a still-photo fallback when motion is disabled. The Actions build prepares the H.264 loop and embeds the clip and poster in the unsigned IPA. No network playback. See [footage credit and license](BEACH_FOOTAGE_LICENSE.md). The existing 0.5.4 Bluetooth changes and tested gestures are unchanged.

## Version 0.5.5 — saved-pairing recovery experiment

The original HID service builders, report map, security permissions and gesture/appearance code are unchanged. Disable automatic temporary GATT service cycling in the iOS app. Manual reconnect refreshes advertising only; automatic retries are rate-limited and defer during host GATT activity. Pause suspends input without removing the advertisement or registered services. Preferences exposes a bounded, copyable Bluetooth event log with host read/write/subscription counts (no typed contents or central identifiers). This is a diagnostic recovery experiment, not a guaranteed fix: CoreBluetooth does not provide a peripheral API to force a disconnected host to reconnect. Explicit session restart remains available as a last resort. Prior build saved at backup-v0.5.4-beach-tested.
