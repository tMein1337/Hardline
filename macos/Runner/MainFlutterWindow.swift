import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Kept so the channel's handler lives as long as the window.
  private var soundChannel: FlutterMethodChannel?
  private var spellChannel: FlutterMethodChannel?
  private var windowsChannel: FlutterMethodChannel?
  /// The call overlay's channel, window and chords (OverlayBridge.swift).
  private var overlayBridge: OverlayBridge?
  private let callSounds = CallSoundPlayer()

  override func awakeFromNib() {
    // The command line reaches Dart's `main(args)` as on Windows and Linux:
    // `--account=…` is how "Open in new window" tells a second instance which
    // account it is for (lib/features/accounts/account_windows.dart).
    let project = FlutterDartProject()
    project.dartEntrypointArguments = Array(CommandLine.arguments.dropFirst())
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Back where it was last time, before the window is on screen
    // (lib/features/settings/system/window_geometry.dart).
    if Self.rememberWindowSetting() {
      setRememberFrame(true)
    }

    // Join and leave cues for calls (lib/features/voice/call_sounds.dart).
    // The Dart side synthesises a WAV file; this only plays it.
    let channel = FlutterMethodChannel(
      name: "hardline/sound",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "play" else {
        result(FlutterMethodNotImplemented)
        return
      }
      if let wav = call.arguments as? FlutterStandardTypedData {
        self?.callSounds.play(wav.data)
      }
      result(nil)
    }
    soundChannel = channel

    // The composer's spell check (lib/features/chat/spellcheck/), asking the
    // system checker so its dictionaries and learnt words are the ones every
    // other app uses.
    let spell = FlutterMethodChannel(
      name: "hardline/spellcheck",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    spell.setMethodCallHandler { call, result in
      let checker = NSSpellChecker.shared
      switch call.method {
      case "check":
        guard let args = call.arguments as? [String: Any],
          let text = args["text"] as? String
        else {
          result(nil)
          return
        }
        // Nil: the checker works the language out itself.
        let language = args["language"] as? String
        let length = (text as NSString).length
        var spans: [[Any]] = []
        var offset = 0
        while offset < length {
          let range = checker.checkSpelling(
            of: text, startingAt: offset, language: language, wrap: false,
            inSpellDocumentWithTag: 0, wordCount: nil)
          if range.location == NSNotFound || range.length == 0 { break }
          let guesses =
            checker.guesses(
              forWordRange: range, in: text, language: language,
              inSpellDocumentWithTag: 0) ?? []
          spans.append([range.location, range.length, Array(guesses.prefix(5))])
          offset = range.location + range.length
        }
        result(spans)
      case "learn":
        if let word = call.arguments as? String {
          checker.learnWord(word)
        }
        result(nil)
      case "languages":
        result(checker.availableLanguages)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    spellChannel = spell

    // "Open in new window": a second instance of this app, started through
    // LaunchServices. Running the executable directly would make it a child of
    // this sandboxed process, which the sandbox does not allow for an app.
    // And the window's title, which names the account once there is more than
    // one (lib/features/accounts/account_windows.dart).
    let windows = FlutterMethodChannel(
      name: "hardline/windows",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    windows.setMethodCallHandler { [weak self] call, result in
      if call.method == "setTitle", let title = call.arguments as? String {
        self?.title = title
        result(nil)
        return
      }
      if call.method == "setRememberGeometry", let on = call.arguments as? Bool {
        self?.setRememberFrame(on)
        result(nil)
        return
      }
      guard call.method == "openNewInstance",
        let arguments = call.arguments as? [String]
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.createsNewApplicationInstance = true
      configuration.arguments = arguments
      NSWorkspace.shared.openApplication(
        at: Bundle.main.bundleURL, configuration: configuration
      ) { _, error in
        DispatchQueue.main.async {
          if let error = error {
            result(
              FlutterError(
                code: "launch", message: error.localizedDescription,
                details: nil))
          } else {
            result(nil)
          }
        }
      }
    }
    windowsChannel = windows

    overlayBridge = OverlayBridge(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// Where AppKit keeps this window's frame in the app's defaults: one name
  /// for the main window, one per account for the windows "Open in new
  /// window" opened, so each comes back where it was.
  private lazy var frameName: String = {
    let prefix = "--account="
    if let argument = CommandLine.arguments.first(where: { $0.hasPrefix(prefix) }) {
      let account = argument.dropFirst(prefix.count)
      if !account.isEmpty { return "HardlineWindow-\(account)" }
    }
    return "HardlineWindow"
  }()

  /// Settings › System › "Remember window size and position", read from the
  /// JSON Dart's preferences keep under `system_prefs_v1` (system_prefs.dart),
  /// which shared_preferences stores in the standard defaults with a
  /// `flutter.` prefix. On unless it says otherwise.
  private static func rememberWindowSetting() -> Bool {
    guard let raw = UserDefaults.standard.string(forKey: "flutter.system_prefs_v1"),
      let data = raw.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return true }
    return (json["rememberWindow"] as? Bool) ?? true
  }

  /// With [on], puts the window back at the frame last saved under
  /// [frameName], if any (AppKit moves it onto a screen if that one is gone),
  /// and keeps saving it there as it moves. Without, forgets it.
  private func setRememberFrame(_ on: Bool) {
    if on {
      if frameAutosaveName == frameName { return }
      setFrameUsingName(frameName)
      setFrameAutosaveName(frameName)
    } else {
      setFrameAutosaveName("")
      NSWindow.removeFrame(usingName: frameName)
    }
  }
}

/// Plays short sounds from memory.
///
/// Holds on to each NSSound until it has finished: one that is released while
/// playing stops, and the two cues of a room switch (leave, then join) would
/// otherwise cut each other off.
final class CallSoundPlayer: NSObject, NSSoundDelegate {
  private var playing: [NSSound] = []

  func play(_ data: Data) {
    guard let sound = NSSound(data: data) else { return }
    sound.delegate = self
    playing.append(sound)
    if !sound.play() {
      playing.removeAll { $0 === sound }
    }
  }

  func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
    playing.removeAll { $0 === sound }
  }
}
