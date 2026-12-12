import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Kept so the channel's handler lives as long as the window.
  private var soundChannel: FlutterMethodChannel?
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
