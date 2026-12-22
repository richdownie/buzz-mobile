import AVFoundation
import Flutter

/// Reads message text with the system voice. Speech stays on the device.
@MainActor
final class ReadAloudPlugin: NSObject, @preconcurrency AVSpeechSynthesizerDelegate {
  private let channel: FlutterMethodChannel
  private let synthesizer = AVSpeechSynthesizer()
  private let session = AVAudioSession.sharedInstance()
  private var utterance: AVSpeechUtterance?
  private var reply: FlutterResult?
  private var interruptionObserver: NSObjectProtocol?
  private var toneEngine: AVAudioEngine?
  private var toneTimer: Timer?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "buzz/read_aloud", binaryMessenger: messenger)
    super.init()
    synthesizer.delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "speak":
        guard let text = (call.arguments as? [String: Any])?["text"] as? String, !text.isEmpty else {
          result(FlutterError(code: "arguments", message: "Missing text.", details: nil))
          return
        }
        let speaker = (call.arguments as? [String: Any])?["speaker"] as? String ?? ""
        speak(text, speaker: speaker, reply: result)
      case "stop":
        stop()
        result(nil)
      case "voices":
        let speaker = (call.arguments as? [String: Any])?["speaker"] as? String ?? ""
        result(Self.voiceList(speaker: speaker))
      case "setVoice":
        // Empty id goes back to the automatic pick.
        let id = (call.arguments as? [String: Any])?["id"] as? String ?? ""
        let speaker = (call.arguments as? [String: Any])?["speaker"] as? String ?? ""
        if !speaker.isEmpty {
          // One speaker's own voice; the rest keep theirs.
          var picks = Self.speakerVoices(Self.speakerPickKey)
          picks[speaker] = id.isEmpty ? nil : id
          UserDefaults.standard.set(picks, forKey: Self.speakerPickKey)
        } else if id.isEmpty {
          UserDefaults.standard.removeObject(forKey: Self.voiceKey)
        } else {
          UserDefaults.standard.set(id, forKey: Self.voiceKey)
        }
        result(nil)
      case "keepAwake":
        // Voice mode keeps the screen on so the conversation is not suspended.
        let on = (call.arguments as? [String: Any])?["on"] as? Bool ?? false
        UIApplication.shared.isIdleTimerDisabled = on
        result(nil)
      case "thinkingTone":
        // Voice mode plays a soft chime while it waits for a reply.
        let on = (call.arguments as? [String: Any])?["on"] as? Bool ?? false
        if on { startTone() } else { stopTone() }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    // A phone call or another app's audio ends the reading instead of pausing it.
    interruptionObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification, object: session, queue: .main
    ) { [weak self] notification in
      let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
      guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
      MainActor.assumeIsolated {
        self?.stop()
        self?.stopTone()
      }
    }
  }

  deinit {
    if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
  }

  private func speak(_ text: String, speaker: String, reply: @escaping FlutterResult) {
    stopTone()
    completeCurrent()
    synthesizer.stopSpeaking(at: .immediate)
    do {
      // Playback is heard with the ring switch on silent and the screen locked.
      try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
      try session.setActive(true)
    } catch {
      reply(FlutterError(code: "audio_session_failed", message: error.localizedDescription, details: nil))
      return
    }
    let next = AVSpeechUtterance(string: text)
    next.voice = speaker.isEmpty ? Self.bestVoice() : Self.voice(for: speaker)
    utterance = next
    self.reply = reply
    synthesizer.speak(next)
  }

  private func stop() {
    guard utterance != nil else { return }
    completeCurrent()
    synthesizer.stopSpeaking(at: .immediate)
    releaseSession()
  }

  private func completeCurrent() {
    utterance = nil
    let pending = reply
    reply = nil
    pending?(nil)
  }

  /// A huddle that started meanwhile has its own category; leave it active.
  private func releaseSession() {
    guard session.category == .playback else { return }
    try? session.setActive(false, options: [.notifyOthersOnDeactivation])
  }

  /// One regular chime, then one faint chime every 15 seconds until the reply arrives.
  private func startTone() {
    guard toneEngine == nil else { return }
    do {
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
    } catch {
      return
    }
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
      let first = Self.chime(format: format, volume: 0.08),
      let faint = Self.chime(format: format, volume: 0.015)
    else { return }
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    do {
      try engine.start()
    } catch {
      return
    }
    player.scheduleBuffer(first, at: nil)
    player.play()
    toneEngine = engine
    toneTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
      guard self?.toneEngine === engine else { return }
      player.scheduleBuffer(faint, at: nil)
    }
  }

  private func stopTone() {
    toneTimer?.invalidate()
    toneTimer = nil
    guard let engine = toneEngine else { return }
    toneEngine = nil
    engine.stop()
    releaseSession()
  }

  /// Two soft sine notes, then silence, about 2.5 seconds in all.
  private static func chime(format: AVAudioFormat, volume: Double) -> AVAudioPCMBuffer? {
    let rate = format.sampleRate
    let frames = AVAudioFrameCount(rate * 2.5)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
      let samples = buffer.floatChannelData?[0]
    else { return nil }
    buffer.frameLength = frames
    for i in 0..<Int(frames) { samples[i] = 0 }
    let notes: [(start: Double, hz: Double)] = [(0.0, 660), (0.18, 880)]
    let length = 0.32
    for note in notes {
      let first = Int(note.start * rate)
      let count = Int(length * rate)
      for n in 0..<count where first + n < Int(frames) {
        let t = Double(n) / rate
        // Quick fade in, slow fade out, so it reads as a soft ping.
        let envelope = min(t / 0.02, 1) * pow(1 - t / length, 2)
        samples[first + n] += Float(volume * envelope * sin(2 * .pi * note.hz * t))
      }
    }
    return buffer
  }

  private static let voiceKey = "buzz.readAloud.voice"

  /// Voices in the phone's language, best quality first, with the saved choice marked.
  private static func voiceList(speaker: String) -> [[String: Any]] {
    let prefix = String(AVSpeechSynthesisVoice.currentLanguageCode().prefix(2))
    let chosen =
      speaker.isEmpty
      ? UserDefaults.standard.string(forKey: voiceKey)
      : speakerVoices(speakerPickKey)[speaker]
    return AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language.hasPrefix(prefix) }
      .sorted {
        $0.quality.rawValue != $1.quality.rawValue
          ? $0.quality.rawValue > $1.quality.rawValue
          : $0.name < $1.name
      }
      .map { voice in
        let quality: String
        switch voice.quality {
        case .premium: quality = "Premium"
        case .enhanced: quality = "Enhanced"
        default: quality = "Compact"
        }
        return [
          "id": voice.identifier,
          "name": voice.name,
          "language": voice.language,
          "quality": quality,
          "selected": voice.identifier == chosen,
        ]
      }
  }

  private static let speakerPickKey = "buzz.readAloud.speakerVoices"
  private static let speakerAutoKey = "buzz.readAloud.speakerAutoVoices"

  private static func speakerVoices(_ key: String) -> [String: String] {
    UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
  }

  /// The voice picked for this speaker, else one kept for them so each
  /// speaker in a conversation sounds different.
  private static func voice(for speaker: String) -> AVSpeechSynthesisVoice? {
    let picks = speakerVoices(speakerPickKey)
    if let id = picks[speaker], let picked = AVSpeechSynthesisVoice(identifier: id) {
      return picked
    }
    // A voice picked for everyone wins over the automatic per-speaker ones.
    if let id = UserDefaults.standard.string(forKey: voiceKey),
      let everyone = AVSpeechSynthesisVoice(identifier: id)
    {
      return everyone
    }
    var auto = speakerVoices(speakerAutoKey)
    if let id = auto[speaker], let kept = AVSpeechSynthesisVoice(identifier: id) {
      return kept
    }
    let fallback = bestVoice()
    let prefix = String(AVSpeechSynthesisVoice.currentLanguageCode().prefix(2))
    var taken = Set(picks.values).union(auto.filter { $0.key != speaker }.values)
    if let fallback { taken.insert(fallback.identifier) }
    // Natural voices only: the compact ones sound choppy.
    let free = AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language.hasPrefix(prefix) && $0.quality != .default }
      .filter { !taken.contains($0.identifier) }
      .sorted {
        $0.quality.rawValue != $1.quality.rawValue
          ? $0.quality.rawValue > $1.quality.rawValue
          : $0.name < $1.name
      }
    guard let next = free.first else { return fallback }
    auto[speaker] = next.identifier
    UserDefaults.standard.set(auto, forKey: speakerAutoKey)
    return next
  }

  /// The voice picked in voice mode, else a downloaded Premium or Enhanced voice.
  private static func bestVoice() -> AVSpeechSynthesisVoice? {
    if let id = UserDefaults.standard.string(forKey: voiceKey),
      let picked = AVSpeechSynthesisVoice(identifier: id)
    {
      return picked
    }
    let language = AVSpeechSynthesisVoice.currentLanguageCode()
    let natural = AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language == language && $0.quality != .default }
      .max { $0.quality.rawValue < $1.quality.rawValue }
    return natural ?? AVSpeechSynthesisVoice(language: language)
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish finished: AVSpeechUtterance) {
    // A replaced message can report late.
    guard finished === utterance else { return }
    completeCurrent()
    releaseSession()
  }
}
