import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Kept so the channel's handler lives as long as the window.
  private var soundChannel: FlutterMethodChannel?
  private var spellChannel: FlutterMethodChannel?
  private let callSounds = CallSoundPlayer()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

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

    super.awakeFromNib()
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
