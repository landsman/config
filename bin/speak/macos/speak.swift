// The macOS half of make speak; the Linux one is not written yet and goes
// beside it in bin/speak/linux/.
//
// Reads a text file aloud into an .m4a, with a voice `say` cannot use: my
// Personal Voice (System Settings → Accessibility → Personal Voice, which also
// has to allow apps to request it) or any other installed voice.
//
//   swift bin/speak/macos/speak.swift <text file> [out.m4a] [voice]
//   swift bin/speak/macos/speak.swift voices
//
// out defaults to the text file with .m4a; voice to the first Personal Voice.
// Paragraphs are separated by an empty line and get a short pause between them.
// Personal Voice speaks only its own language (mine is en-US), not Czech.
import AVFoundation

let args = Array(CommandLine.arguments.dropFirst())
guard let first = args.first else {
  fputs("usage: speak.swift <text file> [out.m4a] [voice] | voices\n", stderr)
  exit(64)
}

final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
  let synth = AVSpeechSynthesizer()
  var paragraphs: [String] = []
  var voice: AVSpeechSynthesisVoice!
  var out: URL!
  var file: AVAudioFile?

  override init() {
    super.init()
    synth.delegate = self
  }

  func next() {
    guard !paragraphs.isEmpty else {
      file = nil  // closes it
      print("wrote \(out.path)")
      exit(0)
    }
    let u = AVSpeechUtterance(string: paragraphs.removeFirst())
    u.voice = voice
    // write() also hands over empty buffers in the middle of an utterance, so
    // its end is the delegate's didFinish below, never an empty buffer.
    synth.write(u) { [self] buffer in
      guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
      do {
        if file == nil { file = try aacFile(like: pcm.format) }
        try file!.write(from: pcm)
      } catch {
        fputs("cannot write \(out.path): \(error)\n", stderr)
        exit(1)
      }
    }
  }

  func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
    if let f = file, let gap = AVAudioPCMBuffer(pcmFormat: f.processingFormat,
                                                frameCapacity: AVAudioFrameCount(f.processingFormat.sampleRate * 0.8)) {
      gap.frameLength = gap.frameCapacity  // zero-filled: silence
      try? f.write(from: gap)
    }
    DispatchQueue.main.async { self.next() }
  }

  func aacFile(like format: AVAudioFormat) throws -> AVAudioFile {
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: format.sampleRate,
      AVNumberOfChannelsKey: format.channelCount,
      AVEncoderBitRateKey: 96_000,
    ]
    return try AVAudioFile(forWriting: out, settings: settings,
                           commonFormat: format.commonFormat, interleaved: format.isInterleaved)
  }
}

let speaker = Speaker()

AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
  let voices = AVSpeechSynthesisVoice.speechVoices()
  let personal = voices.filter { $0.voiceTraits.contains(.isPersonalVoice) }
  if status != .authorized {
    fputs("no access to Personal Voice (status \(status.rawValue)): allow apps to request it in System Settings → Accessibility → Personal Voice\n", stderr)
  }
  if first == "voices" {
    for v in personal { print("\(v.name)\t\(v.language)\tpersonal") }
    for v in voices where !personal.contains(v) { print("\(v.name)\t\(v.language)") }
    exit(0)
  }
  let input = URL(fileURLWithPath: first)
  guard let text = try? String(contentsOf: input, encoding: .utf8) else {
    fputs("cannot read \(first)\n", stderr)
    exit(66)
  }
  let wanted = args.count > 2 && !args[2].isEmpty ? args[2] : nil
  guard let voice = wanted.map({ w in voices.first { $0.name == w } }) ?? personal.first else {
    fputs("no voice \(wanted ?? "(no Personal Voice found)"); list them with: speak.swift voices\n", stderr)
    exit(1)
  }
  speaker.voice = voice
  speaker.out = args.count > 1 && !args[1].isEmpty
    ? URL(fileURLWithPath: args[1])
    : input.deletingPathExtension().appendingPathExtension("m4a")
  speaker.paragraphs = text.components(separatedBy: "\n\n")
    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    .filter { !$0.isEmpty }
  DispatchQueue.main.async { speaker.next() }
}

// The answers above arrive on the main queue, so it must not be blocked.
RunLoop.main.run()
