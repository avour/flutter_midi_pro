import FlutterMacOS
import CoreMIDI
import AVFAudio
import AVFoundation
import CoreAudio

public class FlutterMidiProPlugin: NSObject, FlutterPlugin {
  var _arguments = [String: Any]()
  var audioEngine = AVAudioEngine()
  var samplerNode = AVAudioUnitSampler()
  var tempFileURL = FileManager.default.temporaryDirectory.appendingPathComponent("temp.sf2")

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "flutter_midi_pro", binaryMessenger: registrar.messenger)
    let instance = FlutterMidiProPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public override init() {
    super.init()
    audioEngine.attach(samplerNode)
    audioEngine.connect(samplerNode, to: audioEngine.mainMixerNode, format: nil)
    do {
        try audioEngine.start()
    } catch {
        print("Error starting audio engine: \(error.localizedDescription)")
    }
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleConfigurationChange),
      name: .AVAudioEngineConfigurationChange,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  /// The engine is stopped by the system when the output configuration changes
  /// (output device switched, sample rate changed). Restart it so playback
  /// recovers instead of staying silent until the app restarts.
  private func ensureEngineRunning() {
    guard !audioEngine.isRunning else { return }
    do {
        try audioEngine.start()
    } catch {
        print("Error restarting audio engine: \(error.localizedDescription)")
    }
  }

  @objc private func handleConfigurationChange(_ notification: Notification) {
    guard (notification.object as? AVAudioEngine) === audioEngine else { return }
    DispatchQueue.main.async {
        // Benign configuration changes (e.g. another player nudging the output
        // unit's format) leave the engine running. Touching the graph then
        // would cut off every sounding note, so only act when the system
        // actually stopped the engine (a disruptive device/sample-rate change).
        guard !self.audioEngine.isRunning else { return }
        self.audioEngine.disconnectNodeOutput(self.samplerNode)
        self.audioEngine.connect(self.samplerNode, to: self.audioEngine.mainMixerNode, format: nil)
        self.ensureEngineRunning()
    }
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "loadSoundfont":
        guard let map = call.arguments as? Dictionary<String, Any>,
              let sf2Data = map["sf2Data"] as? FlutterStandardTypedData else {
            result(FlutterError(code: "INVALID_ARGUMENT", message: "sf2Data is required and must be a FlutterStandardTypedData", details: nil))
            return
        }
        let instrumentIndex = map["instrumentIndex"] as? Int ?? 0
        let soundfontData = sf2Data.data as Data
        do {
            try soundfontData.write(to: tempFileURL, options: .atomic)
        } catch {
            print("Error writing temp file: \(error)")
            return
        }
        ensureEngineRunning()
        do {
              // implementing an instrument from a soundfont into a samplerNode
            try samplerNode.loadSoundBankInstrument(at: tempFileURL, program: UInt8(instrumentIndex), bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
        } catch {
            print("Error preparing MIDI: \(error.localizedDescription)")
        }
        result("Soundfont changed successfully")
    case "loadInstrument":
        _arguments = call.arguments as! [String : Any];
        let instrumentIndex = _arguments["instrumentIndex"] as! Int
        ensureEngineRunning()
        do {
              // implementing an instrument from a soundfont into a samplerNode
            try samplerNode.loadSoundBankInstrument(at: tempFileURL, program: UInt8(instrumentIndex), bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
        } catch {
            print("Error preparing MIDI: \(error.localizedDescription)")
        }
        result("Instrument changed successfully")
    case "playMidiNote":
        _arguments = call.arguments as! [String : Any];
        let note = UInt8(_arguments["note"] as! Int)
        let velocity = UInt8(_arguments["velocity"] as! Int)
        ensureEngineRunning()
        samplerNode.startNote(note, withVelocity: velocity, onChannel: 0)
        result(nil)
    case "stopMidiNote":
        _arguments = call.arguments as! [String : Any];
        let note = UInt8(_arguments["note"] as! Int)
        samplerNode.stopNote(note, onChannel: 0)
        result(nil)
    case "stopAllMidiNotes":
        for note in 0...127 {
            samplerNode.stopNote(UInt8(note), onChannel: 0)
        }
        result(nil)
    case "dispose":
        audioEngine.stop()
        audioEngine.detach(samplerNode)
        result(nil)
    default:
      result(FlutterMethodNotImplemented)
        break
    }
  }
}
