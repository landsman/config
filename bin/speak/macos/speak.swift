// The macOS half of make speak; the Linux one is not written yet and goes
// beside it in bin/speak/linux/.
//
// Reads a text aloud into an .m4a, with a voice `say` cannot use: my Personal
// Voice (System Settings → Accessibility → Personal Voice, which also has to
// allow apps to request it) or any other installed voice.
//
//   swift speak.swift <file.txt|file.ssml> [out.m4a] [voice]
//   swift speak.swift voices
//   swift speak.swift selftest
//
// out defaults to the input with .m4a; voice to the first Personal Voice. The
// language is the voice's own, there is no setting for it.
//
// A .txt is read a paragraph at a time (an empty line between), with a pause
// after each. A .ssml is one <speak> document, which is where pauses and pace
// go. Measured with my Personal Voice (2026-12-08):
//
// - <break time="400ms"/> (or "2s") is ignored by the voice, so this script
//   makes it: the document is cut at each break and that much silence goes in.
//   A break therefore has to sit outside other tags, between sentences.
// - <prosody rate="75%"> works, but weakly: 75% read 11% slower, 125% 16%
//   faster. Punctuation and short sentences shape it more than any tag.
// - postUtteranceDelay adds no samples to what write() hands over (two
//   utterances with 2 s between were exactly as long as with none), so it
//   cannot stand in for the silence written here.
// - AVSpeechUtterance.rate and pitchMultiplier do nothing on an SSML
//   utterance, Apple says so (init(ssmlRepresentation:)); on plain text rate
//   is weak too: 0.4 against the default 0.5 read only 9% slower.
// - <prosody pitch> (+40%, x-high, x-low) and pitchMultiplier change nothing,
//   the output is identical. <emphasis> reads a word 14% slower, not higher.
//   Only the text moves the melody: a question widened it from 60 to 81 Hz,
//   an exclamation mark narrowed it to 43.
// - Inside one utterance the voice pauses at most 0.25 s: a full stop 0.23,
//   ". . ." 0.25, a comma or "..." 0.09.
// Apple documents no list of the SSML it supports, per voice or at all.
//
// What made a talk and a story sound spoken rather than read (2026-12-08):
//
// - Short sentences, each with a verb. Fragments in a row ("Twelve steps
//   long. Eight steps wide.") sound choppy.
// - A question instead of a heading ("So why do we want it?").
// - A break only where a new thought starts on its own. Each break starts a
//   new utterance, which begins cold, as if recorded separately, so never
//   before "And", "Obviously" or anything that continues the last sentence.
// - 1.2 s before and after a punchline; longer breaks towards the end.
//
//   <speak>
//     Second question. Who decides?
//     <break time="700ms"/>             <!-- after an intro line -->
//     The owner decides, not the system.
//     <break time="400ms"/>             <!-- between thoughts -->
//     A request is approved, declined, or withdrawn.
//     <break time="1s"/>                <!-- between blocks -->
//     ...
//     <break time="1200ms"/>
//     And he decided that he had won.   <!-- a punchline: 1.2 s around it -->
//     <break time="1600ms"/>            <!-- before a new part -->
//   </speak>
import AVFoundation

// MARK: decisions, covered by selftest

/// A .txt split into paragraphs: blank-line separated, trimmed, none empty.
func paragraphs(_ text: String) -> [String] {
  text.replacingOccurrences(of: "\r\n", with: "\n")
    .components(separatedBy: "\n\n")
    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    .filter { !$0.isEmpty }
}

/// Where the audio goes: the given path, or the input with .m4a.
func outputPath(input: String, out: String?) -> String {
  if let out, !out.isEmpty { return out }
  return URL(fileURLWithPath: input).deletingPathExtension().appendingPathExtension("m4a").path
}

/// The voice to read with: the one named, else the first Personal Voice.
/// nil when the named one is missing, or none was named and there is no
/// Personal Voice; never a different voice than asked for.
func pickVoice(named wanted: String?, from voices: [(name: String, personal: Bool)]) -> Int? {
  if let wanted, !wanted.isEmpty { return voices.firstIndex { $0.name == wanted } }
  return voices.firstIndex { $0.personal }
}

func isSSML(_ path: String) -> Bool { path.lowercased().hasSuffix(".ssml") }

/// One piece to speak, and the silence after it in seconds.
struct Piece: Equatable { var text: String; var pause: Double }

/// A .txt: one piece per paragraph, each followed by the paragraph pause.
func pieces(text: String) -> [Piece] {
  paragraphs(text).map { Piece(text: $0, pause: paragraphPause) }
}

/// A .ssml: cut at every <break time="…"/>, each piece wrapped in its own
/// <speak> and followed by that break's silence, since the voice drops it.
func pieces(ssml: String) -> [Piece] {
  let inner = ssml
    .replacingOccurrences(of: #"(?s)^\s*(<\?xml[^>]*\?>)?\s*<speak[^>]*>"#, with: "", options: .regularExpression)
    .replacingOccurrences(of: #"(?s)</speak>\s*$"#, with: "", options: .regularExpression)
  let brk = try! NSRegularExpression(pattern: #"<break\s+time\s*=\s*"(\d+(?:\.\d+)?)(ms|s)"\s*/>"#)
  let ns = inner as NSString
  var out: [Piece] = []
  var cursor = 0
  func add(_ text: String, _ pause: Double) {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !t.isEmpty { out.append(Piece(text: "<speak>\(t)</speak>", pause: pause)) }
    else if !out.isEmpty { out[out.count - 1].pause += pause }  // breaks in a row add up
  }
  for m in brk.matches(in: inner, range: NSRange(location: 0, length: ns.length)) {
    let value = Double(ns.substring(with: m.range(at: 1)))!
    let seconds = ns.substring(with: m.range(at: 2)) == "ms" ? value / 1000 : value
    add(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)), seconds)
    cursor = m.range.location + m.range.length
  }
  add(ns.substring(from: cursor), paragraphPause)
  return out
}

let paragraphPause = 0.8

func selftest() -> Int32 {
  var failed = false
  func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok   \(what)" : "FAIL \(what)")
    if !ok { failed = true }
  }
  check(paragraphs("One.\n\n\n  Two.  \n\n") == ["One.", "Two."], "blank lines split paragraphs and empty ones are dropped")
  check(paragraphs("A line\nwrapped.\r\n\r\nNext.") == ["A line\nwrapped.", "Next."], "a single newline stays inside a paragraph, CRLF splits too")
  check(outputPath(input: "/x/notes.txt", out: nil) == "/x/notes.m4a", "the audio goes beside the text by default")
  check(outputPath(input: "/x/notes.txt", out: "") == "/x/notes.m4a", "an empty OUT from make means the default")
  check(outputPath(input: "/x/notes.txt", out: "/y/a.m4a") == "/y/a.m4a", "OUT is used as given")
  let voices: [(name: String, personal: Bool)] = [("Samantha", false), ("me", true), ("Zuzana", false)]
  check(pickVoice(named: nil, from: voices) == 1, "with no voice named, the Personal Voice reads")
  check(pickVoice(named: "", from: voices) == 1, "an empty VOICE from make means the Personal Voice")
  check(pickVoice(named: "Zuzana", from: voices) == 2, "a named voice is used")
  check(pickVoice(named: "Nobody", from: voices) == nil, "an unknown voice is refused, not swapped for another")
  check(pickVoice(named: nil, from: [("Samantha", false)]) == nil, "no Personal Voice and none named is refused")
  check(isSSML("/x/a.SSML") && !isSSML("/x/a.txt"), "a .ssml file is read as SSML")
  check(pieces(ssml: #"<speak>One. <break time="400ms"/> Two.</speak>"#)
        == [Piece(text: "<speak>One.</speak>", pause: 0.4), Piece(text: "<speak>Two.</speak>", pause: paragraphPause)],
        "a break cuts the SSML and becomes that much silence")
  check(pieces(ssml: #"<speak><break time="1s"/>A.<break time="2s"/><break time="500ms"/>B.</speak>"#)
        == [Piece(text: "<speak>A.</speak>", pause: 2.5), Piece(text: "<speak>B.</speak>", pause: paragraphPause)],
        "breaks in a row add up, and a leading one is dropped")
  check(pieces(ssml: #"<?xml version="1.0"?><speak version="1.1">Just <prosody rate="90%">this</prosody>.</speak>"#)
        == [Piece(text: #"<speak>Just <prosody rate="90%">this</prosody>.</speak>"#, pause: paragraphPause)],
        "other tags stay as they are, inside a fresh <speak>")
  check(pieces(text: "A.\n\nB.").map(\.pause) == [paragraphPause, paragraphPause], "a .txt pauses after every paragraph")
  return failed ? 1 : 0
}

// MARK: speaking

let args = Array(CommandLine.arguments.dropFirst())
guard let first = args.first else {
  fputs("usage: speak.swift <file.txt|file.ssml> [out.m4a] [voice] | voices | selftest\n", stderr)
  exit(64)
}
if first == "selftest" { exit(selftest()) }

final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
  let synth = AVSpeechSynthesizer()
  var utterances: [(AVSpeechUtterance, Double)] = []
  var pause = 0.0
  var out: URL!
  var file: AVAudioFile?

  override init() {
    super.init()
    synth.delegate = self
  }

  func next() {
    guard !utterances.isEmpty else {
      file = nil  // closes it
      print("wrote \(out.path)")
      exit(0)
    }
    // write() also hands over empty buffers in the middle of an utterance, so
    // its end is the delegate's didFinish below, never an empty buffer.
    let (u, after) = utterances.removeFirst()
    pause = after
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
                                                frameCapacity: AVAudioFrameCount(f.processingFormat.sampleRate * pause)), pause > 0 {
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
      // No bit rate: a fixed one is refused at some voices' sample rates
      // (96k at Samantha's 22 kHz), the encoder picks a fitting one.
    ]
    return try AVAudioFile(forWriting: out, settings: settings,
                           commonFormat: format.commonFormat, interleaved: format.isInterleaved)
  }
}

let speaker = Speaker()

AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
  let voices = AVSpeechSynthesisVoice.speechVoices()
  let personal = Set(voices.filter { $0.voiceTraits.contains(.isPersonalVoice) }.map(\.identifier))
  if status != .authorized {
    fputs("no access to Personal Voice (status \(status.rawValue)): allow apps to request it in System Settings → Accessibility → Personal Voice\n", stderr)
  }
  if first == "voices" {
    for v in voices.sorted(by: { personal.contains($0.identifier) && !personal.contains($1.identifier) }) {
      print("\(v.name)\t\(v.language)\(personal.contains(v.identifier) ? "\tpersonal" : "")")
    }
    exit(0)
  }
  guard let text = try? String(contentsOfFile: first, encoding: .utf8) else {
    fputs("cannot read \(first)\n", stderr)
    exit(66)
  }
  let wanted = args.count > 2 ? args[2] : nil
  guard let i = pickVoice(named: wanted, from: voices.map { ($0.name, personal.contains($0.identifier)) }) else {
    fputs("no voice \(wanted.flatMap { $0.isEmpty ? nil : $0 } ?? "(no Personal Voice found)"); list them with: speak.swift voices\n", stderr)
    exit(1)
  }
  let ssml = isSSML(first)
  speaker.utterances = (ssml ? pieces(ssml: text) : pieces(text: text)).map { p in
    guard let u = ssml ? AVSpeechUtterance(ssmlRepresentation: p.text) : AVSpeechUtterance(string: p.text) else {
      fputs("\(first) is not valid SSML near: \(p.text.prefix(80))\n", stderr)
      exit(65)
    }
    u.voice = voices[i]
    return (u, p.pause)
  }
  speaker.out = URL(fileURLWithPath: outputPath(input: first, out: args.count > 1 ? args[1] : nil))
  DispatchQueue.main.async { speaker.next() }
}

// The answers above arrive on the main queue, so it must not be blocked.
RunLoop.main.run()
