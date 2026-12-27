// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import Carbon.HIToolbox
import Cocoa
import FlutterMacOS

/// The app engine's side of the call overlay on macOS: the `hardline/overlay`
/// control channel, the relay to the overlay's own engine, the foreground
/// application and the global chords.
///
/// The counterpart of windows/runner/overlay_bridge.h, answering the same
/// methods on the same channels, so lib/features/overlay/ is one
/// implementation for every system. Where macOS differs:
///
///  * The window is an `NSPanel` with a clear background and real alpha, so
///    there is no colour key: `setChromaKey` is accepted and ignored.
///  * Fading is the panel's `alphaValue`, the same window-wide fade as
///    Windows' layered-window alpha.
///  * Keeping it out of captures is `sharingType = .none`. ScreenCaptureKit
///    on macOS 15 and later ignores that, so there the settings do not offer
///    it (`OverlayChannel.canExcludeFromCapture`).
///  * Push to talk outside the app would need the Input Monitoring
///    permission, and is not done: `setPushToTalkKey` answers false.
final class OverlayBridge: NSObject {
  private let control: FlutterMethodChannel
  private let events: FlutterMethodChannel
  private var toOverlay: FlutterMethodChannel?
  private var panel: OverlayPanel?
  private var overlayController: FlutterViewController?

  private var monitorId = ""
  private var clickThrough = true
  private var excludedFromCapture = true
  private var opacity: CGFloat = 1

  private var lastExecutable = ""
  private var observers: [NSObjectProtocol] = []

  private var hotkeyHandler: EventHandlerRef?
  private var hotkeys: [Int: EventHotKeyRef] = [:]
  private var mouseMonitors: [Any] = []

  /// 'HDLN': which application a Carbon hotkey belongs to.
  private static let hotkeySignature: OSType = 0x4844_4C4E

  init(messenger: FlutterBinaryMessenger) {
    control = FlutterMethodChannel(name: "hardline/overlay", binaryMessenger: messenger)
    events = FlutterMethodChannel(
      name: "hardline/overlay_events", binaryMessenger: messenger)
    super.init()
    control.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      self.handle(call, result: result)
    }

    let workspace = NSWorkspace.shared.notificationCenter
    observers.append(
      workspace.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
      ) { [weak self] notification in
        guard
          let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
            as? NSRunningApplication
        else { return }
        self?.reportForeground(app)
      })
    // A monitor plugged in, unplugged or rearranged moves the one the overlay
    // is on, or takes it away.
    observers.append(
      NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.place()
      })
  }

  deinit {
    for observer in observers {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      NotificationCenter.default.removeObserver(observer)
    }
    for monitor in mouseMonitors { NSEvent.removeMonitor(monitor) }
    for ref in hotkeys.values { UnregisterEventHotKey(ref) }
    if let handler = hotkeyHandler { RemoveEventHandler(handler) }
  }

  // MARK: - Control channel

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "isSupported":
      result(true)
    case "unavailableReason":
      result(nil)
    case "listMonitors":
      result(
        Self.monitors().map { monitor in
          ["id": monitor.id, "label": monitor.label, "primary": monitor.primary]
        })
    case "show":
      ensureOverlay()
      monitorId = args["monitor"] as? String ?? ""
      excludedFromCapture = args["excludeFromCapture"] as? Bool ?? true
      clickThrough = args["clickThrough"] as? Bool ?? true
      opacity = Self.alpha(args["opacity"])
      applyWindowState()
      place()
      // Never `makeKeyAndOrderFront`: showing the overlay must not take the
      // keyboard from the game.
      panel?.orderFrontRegardless()
      if !clickThrough { panel?.makeKey() }
      pushState(args["state"] as? String)
      result(nil)
    case "hide":
      panel?.orderOut(nil)
      result(nil)
    case "setClickThrough":
      clickThrough = args["value"] as? Bool ?? true
      applyWindowState()
      result(nil)
    case "setChromaKey":
      // Real alpha; there is no key to set.
      result(nil)
    case "setOpacity":
      opacity = Self.alpha(args["value"])
      panel?.alphaValue = opacity
      result(nil)
    case "setMonitor":
      monitorId = args["id"] as? String ?? ""
      place()
      result(nil)
    case "setCaptureExclusion":
      excludedFromCapture = args["value"] as? Bool ?? true
      applyWindowState()
      result(nil)
    case "pushState":
      pushState(args["state"] as? String)
      result(nil)
    case "registerHotkey":
      result(
        registerHotkey(
          id: args["id"] as? Int ?? 0, modifiers: args["modifiers"] as? Int ?? 0,
          key: args["key"] as? Int ?? 0))
    case "unregisterHotkey":
      unregisterHotkey(id: args["id"] as? Int ?? 0)
      result(nil)
    case "watchMouseButtons":
      result(watchMouseButtons(Set(args["buttons"] as? [Int] ?? [])))
    case "setPushToTalkKey":
      result(false)
    case "foregroundApp":
      let app = NSWorkspace.shared.frontmostApplication
      result(["executable": Self.executable(of: app), "title": app?.localizedName ?? ""])
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func alpha(_ value: Any?) -> CGFloat {
    let raw = value as? Int ?? 255
    return CGFloat(min(max(raw, 0), 255)) / 255
  }

  // MARK: - The overlay window and its engine

  /// Brings the overlay's engine up on the first `show`, so somebody who never
  /// turns the overlay on never pays for a second engine.
  private func ensureOverlay() {
    if panel != nil { return }

    // The overlay's engine starts at `main` with this flag, which sends it to
    // the overlay's entry point before anything of the app runs; see
    // `kOverlayEngineFlag` in lib/features/overlay/overlay_app.dart. No
    // plugins are registered on it, for the reason windows/runner/
    // overlay_window.h gives: flutter_webrtc keeps process-wide state that a
    // second registration would take over.
    let project = FlutterDartProject()
    project.dartEntrypointArguments = ["--hardline-overlay"]
    let controller = FlutterViewController(project: project)
    controller.backgroundColor = .clear
    // Hover over the HUD while it is being arranged, though the panel is
    // never the key window while it is only being looked at.
    controller.mouseTrackingMode = .always

    let panel = OverlayPanel(
      contentRect: NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 720),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.isReleasedWhenClosed = false
    // A panel hides whenever its app is not active by default — which, with
    // a game in front, is always.
    panel.hidesOnDeactivate = false
    // Above the menu bar and the Dock, on every Space, including a game's
    // own fullscreen Space, and never in the window cycle.
    panel.level = .screenSaver
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
    ]
    panel.title = "Hardline Overlay"
    panel.contentViewController = controller
    panel.alphaValue = 0

    let channel = FlutterMethodChannel(
      name: "hardline/overlay_state", binaryMessenger: controller.engine.binaryMessenger)
    // Drag results, Done, ready and drawn, forwarded verbatim.
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "event", let payload = call.arguments as? String {
        self?.events.invokeMethod("overlayEvent", arguments: payload)
      }
      result(nil)
    }

    self.panel = panel
    overlayController = controller
    toOverlay = channel

    // Call video is drawn on this engine's textures: the patched
    // flutter_webrtc creates the overlay's renderers there. By name, since the
    // plugin is not a module the runner imports. The engine lives as long as
    // the app, so it is never cleared.
    let textures = controller.engine.registrar(forPlugin: "HardlineOverlayVideo").textures
    let setter = NSSelectorFromString("hardlineSetOverlayTextureRegistry:")
    if let plugin = NSClassFromString("FlutterWebRTCPlugin") as? NSObject.Type,
      plugin.responds(to: setter)
    {
      _ = plugin.perform(setter, with: textures)
    }
  }

  private func applyWindowState() {
    guard let panel = panel else { return }
    panel.ignoresMouseEvents = clickThrough
    panel.sharingType = excludedFromCapture ? .none : .readOnly
    panel.alphaValue = opacity
    // Being arranged: the panel takes clicks (and the keyboard, which a
    // non-activating panel can have without making Hardline the active app,
    // so the game stays in front).
    if !clickThrough && panel.isVisible {
      panel.makeKey()
    } else if clickThrough && panel.isKeyWindow {
      // Done: the keyboard goes back to whatever is in front, or a game would
      // keep typing into an overlay nobody can see. Taking the panel off the
      // screen is what gives up key status; it comes straight back without
      // it, since it can no longer be key once it ignores the mouse.
      panel.orderOut(nil)
      panel.orderFrontRegardless()
    }
  }

  private func pushState(_ payload: String?) {
    guard let payload = payload, !payload.isEmpty else { return }
    toOverlay?.invokeMethod("state", arguments: payload)
  }

  /// Covers the chosen monitor, or the primary one when it is gone.
  private func place() {
    guard let panel = panel else { return }
    let monitors = Self.monitors()
    guard
      let chosen = monitors.first(where: { !monitorId.isEmpty && $0.id == monitorId })
        ?? monitors.first(where: { $0.primary }) ?? monitors.first
    else { return }
    panel.setFrame(chosen.screen.frame, display: true)
  }

  private struct Monitor {
    let id: String
    let label: String
    let primary: Bool
    let screen: NSScreen
  }

  private static func monitors() -> [Monitor] {
    // The first screen is the one with the menu bar: macOS's primary.
    NSScreen.screens.enumerated().map { index, screen in
      let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      let id = number.map { "display-\($0.uint32Value)" } ?? "screen-\(index)"
      let scale = screen.backingScaleFactor
      let size = "\(Int(screen.frame.width * scale))x\(Int(screen.frame.height * scale))"
      var label = "\(screen.localizedName), \(size)"
      if index == 0 { label += " (primary)" }
      return Monitor(id: id, label: label, primary: index == 0, screen: screen)
    }
  }

  // MARK: - Foreground application

  /// The program's executable, lowercased, like the Windows runner reports:
  /// the key layouts are assigned to.
  private static func executable(of app: NSRunningApplication?) -> String {
    app?.executableURL?.lastPathComponent.lowercased() ?? ""
  }

  private func reportForeground(_ app: NSRunningApplication) {
    // Hardline itself, the overlay included, is not a game.
    if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
    let executable = Self.executable(of: app)
    if executable.isEmpty || executable == lastExecutable { return }
    lastExecutable = executable
    events.invokeMethod(
      "foregroundApp", arguments: ["executable": executable, "title": app.localizedName ?? ""])
  }

  // MARK: - Global chords

  /// Registers a Carbon hotkey: still the only way to claim a chord for the
  /// whole system without the Accessibility permission, and allowed in the
  /// sandbox.
  private func registerHotkey(id: Int, modifiers: Int, key: Int) -> Bool {
    unregisterHotkey(id: id)
    guard let code = Self.keyCode(forVirtualKey: key) else { return false }
    installHotkeyHandler()

    var carbon: UInt32 = 0
    // The Win32 bits Dart sends (`HotkeyModifier`).
    if modifiers & 1 != 0 { carbon |= UInt32(optionKey) }
    if modifiers & 2 != 0 { carbon |= UInt32(controlKey) }
    if modifiers & 4 != 0 { carbon |= UInt32(shiftKey) }
    if modifiers & 8 != 0 { carbon |= UInt32(cmdKey) }

    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      code, carbon, EventHotKeyID(signature: Self.hotkeySignature, id: UInt32(id)),
      GetApplicationEventTarget(), 0, &ref)
    guard status == noErr, let registered = ref else { return false }
    hotkeys[id] = registered
    return true
  }

  private func unregisterHotkey(id: Int) {
    if let ref = hotkeys.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
  }

  /// Watches the mouse buttons hotkeys are bound to; none stops.
  ///
  /// Carbon takes no mouse button as a hotkey. An event monitor sees the
  /// presses and leaves them with the program they were meant for, and for
  /// the mouse, unlike the keyboard, needs no permission. One monitor covers
  /// the other programs, the other Hardline's own windows.
  private func watchMouseButtons(_ buttons: Set<Int>) -> Bool {
    for monitor in mouseMonitors { NSEvent.removeMonitor(monitor) }
    mouseMonitors = []
    if buttons.isEmpty { return true }

    let report: (NSEvent) -> Void = { [weak self] event in
      // Middle, back and forward, as the Win32 codes Dart uses.
      guard let key = [2: 0x04, 3: 0x05, 4: 0x06][event.buttonNumber],
        buttons.contains(key)
      else { return }
      var modifiers = 0
      if event.modifierFlags.contains(.option) { modifiers |= 1 }
      if event.modifierFlags.contains(.control) { modifiers |= 2 }
      if event.modifierFlags.contains(.shift) { modifiers |= 4 }
      self?.events.invokeMethod(
        "mouseButton", arguments: ["key": key, "modifiers": modifiers])
    }
    let others = NSEvent.addGlobalMonitorForEvents(matching: .otherMouseDown, handler: report)
    let own = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
      report(event)
      return event
    }
    mouseMonitors = [others, own].compactMap { $0 }
    return others != nil
  }

  private func installHotkeyHandler() {
    if hotkeyHandler != nil { return }
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let this = Unmanaged.passUnretained(self).toOpaque()
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, userData in
        guard let event = event, let userData = userData else { return noErr }
        var hotkey = EventHotKeyID()
        let status = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
          nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
        guard status == noErr, hotkey.signature == OverlayBridge.hotkeySignature else {
          return OSStatus(eventNotHandledErr)
        }
        let bridge = Unmanaged<OverlayBridge>.fromOpaque(userData).takeUnretainedValue()
        bridge.events.invokeMethod("hotkey", arguments: Int(hotkey.id))
        return noErr
      }, 1, &spec, this, &hotkeyHandler)
  }

  /// The macOS key code for one of the Win32 virtual-key codes Dart's capture
  /// produces: letters, digits and F1-F12 (`virtualKeyFor` in
  /// hotkey_keys.dart).
  ///
  /// A letter is the letter the user pressed, whatever the layout, while a
  /// macOS key code is a position on the keyboard. So a letter is looked up
  /// in the current layout — on a German keyboard Z is where a US one has Y —
  /// and only falls back to the US position when the layout has no table
  /// (some input methods). Digits and function keys sit in the same place on
  /// every layout.
  private static func keyCode(forVirtualKey key: Int) -> UInt32? {
    if (0x41...0x5A).contains(key),
      let code = keyCode(producing: Character(UnicodeScalar(UInt8(key + 0x20))))
    {
      return code
    }
    let letters = [
      kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
      kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
      kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
      kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
    ]
    let digits = [
      kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6,
      kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]
    let functions = [
      kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
      kVK_F11, kVK_F12,
    ]
    switch key {
    case 0x41...0x5A: return UInt32(letters[key - 0x41])
    case 0x30...0x39: return UInt32(digits[key - 0x30])
    case 0x70...0x7B: return UInt32(functions[key - 0x70])
    default: return nil
    }
  }
}

extension OverlayBridge {
  /// The key that types [character] in the current keyboard layout, without
  /// modifiers, or nil when the layout has no table or no such key.
  fileprivate static func keyCode(producing character: Character) -> UInt32? {
    guard
      let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
      let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
    let target = String(character)
    return data.withUnsafeBytes { buffer -> UInt32? in
      guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self)
      else { return nil }
      for code in 0..<128 {
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(
          layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
          OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, chars.count, &length,
          &chars)
        if status == noErr, length > 0,
          String(utf16CodeUnits: chars, count: length).lowercased() == target
        {
          return UInt32(code)
        }
      }
      return nil
    }
  }
}

/// The overlay's window: never main, and key only while it is being arranged
/// (when it takes the mouse), so merely showing it never takes the keyboard
/// from the game.
final class OverlayPanel: NSPanel {
  override var canBecomeKey: Bool { !ignoresMouseEvents }
  override var canBecomeMain: Bool { false }
}
