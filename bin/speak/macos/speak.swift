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
//   makes it. The document is read as one utterance, so the intonation runs on
//   across a break (cut into one utterance per break, each began cold, as if
//   recorded separately), and the silence goes into the quiet just before the
//   word after the break, found by the voice's word markers.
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
// How to write a script that sounds spoken is example.ssml, beside this file:
// a story to hear, with the rules as comments, which are never read aloud.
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

/// One piece to speak as one utterance, the silences to put inside it, and
/// the silence after it in seconds.
struct Piece: Equatable { var text: String; var pause: Double; var breaks: [Break] = [] }

/// Silence before the word that starts at `at`, a UTF-16 offset into the
/// piece's text, which is what the voice's word markers count in.
struct Break: Equatable { var at: Int; var seconds: Double }

/// A .txt: one piece per paragraph, each followed by the paragraph pause.
func pieces(text: String) -> [Piece] {
  paragraphs(text).map { Piece(text: $0, pause: paragraphPause) }
}

/// A .ssml: one piece, so the voice reads it as one utterance and the
/// intonation runs on across a break. Each <break time="…"/> is taken out
/// and remembered where it stood; the voice would drop it anyway.
func pieces(ssml: String) -> [Piece] {
  let inner = ssml
    .replacingOccurrences(of: #"(?s)<!--.*?-->"#, with: "", options: .regularExpression)  // notes for the writer
    .replacingOccurrences(of: #"(?s)^\s*(<\?xml[^>]*\?>)?\s*<speak[^>]*>"#, with: "", options: .regularExpression)
    .replacingOccurrences(of: #"(?s)</speak>\s*$"#, with: "", options: .regularExpression)
  let brk = try! NSRegularExpression(pattern: #"<break\s+time\s*=\s*"(\d+(?:\.\d+)?)(ms|s)"\s*/>"#)
  let ns = inner as NSString
  let open = ("<speak>" as NSString).length
  var body = ""
  var breaks: [Break] = []
  var cursor = 0
  for m in brk.matches(in: inner, range: NSRange(location: 0, length: ns.length)) {
    body += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
    cursor = m.range.location + m.range.length
    let value = Double(ns.substring(with: m.range(at: 1)))!
    let seconds = ns.substring(with: m.range(at: 2)) == "ms" ? value / 1000 : value
    if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }  // a leading break
    let at = open + (body as NSString).length
    if breaks.last?.at == at { breaks[breaks.count - 1].seconds += seconds }  // in a row: they add up
    else { breaks.append(Break(at: at, seconds: seconds)) }
  }
  body += ns.substring(from: cursor)
  let spoken = body.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
  if spoken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
  let end = open + (spoken as NSString).length
  let trailing = breaks.filter { $0.at >= end }.reduce(0) { $0 + $1.seconds }
  return [Piece(text: "<speak>\(spoken)</speak>", pause: paragraphPause + trailing,
                breaks: breaks.filter { $0.at < end })]
}

/// Where each word starts, in frames from the start of the utterance. The
/// voice counts a word's byteSampleOffset from the start of the chunk it is
/// synthesising, about 20 s long, and starts again from 0 with the next one
/// (measured). A marker arrives just before its word's audio, so a chunk
/// starts at the frames handed over by the time its offset drops.
func wordFrames(_ words: [(at: Int, byte: Int, seen: Int)], bytesPerFrame: Int) -> [(at: Int, frame: Int)] {
  var base = 0
  var last = -1
  return words.map { w in
    let f = w.byte / bytesPerFrame
    if f < last { base = w.seen - f }
    last = f
    return (w.at, base + f)
  }
}

/// Where to open a break that belongs before the word starting at `frame`:
/// the middle of the quiet stretch just before it (a word marker sits up to
/// ~50 ms into the word's sound), searched at most `look` windows back; with
/// none quiet, the quietest window. `levels` is RMS per window of `w` frames.
func quietFrame(levels: [Float], w: Int, before frame: Int, look: Int = 60, quiet: Float = 0.005) -> Int {
  let end = min(frame / w, levels.count)
  let start = max(0, end - look)
  guard start < end else { return frame }
  var hi = end - 1
  while hi >= start && levels[hi] >= quiet { hi -= 1 }
  guard hi >= start else { return (start..<end).min { levels[$0] < levels[$1] }! * w }
  var lo = hi
  while lo > start && levels[lo - 1] < quiet { lo -= 1 }
  return (lo + hi + 1) / 2 * w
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
        == [Piece(text: "<speak>One.  Two.</speak>", pause: paragraphPause, breaks: [Break(at: 12, seconds: 0.4)])],
        "a break leaves one utterance and is remembered where it stood")
  check(pieces(ssml: #"<speak><break time="1s"/>A.<break time="2s"/><break time="500ms"/>B.<break time="1s"/> </speak>"#)
        == [Piece(text: "<speak>A.B.</speak>", pause: paragraphPause + 1, breaks: [Break(at: 9, seconds: 2.5)])],
        "breaks in a row add up, a leading one is dropped, a trailing one goes after")
  check(pieces(ssml: #"<?xml version="1.0"?><speak version="1.1">Just <prosody rate="90%">this</prosody>.</speak>"#)
        == [Piece(text: #"<speak>Just <prosody rate="90%">this</prosody>.</speak>"#, pause: paragraphPause)],
        "other tags stay as they are, inside a fresh <speak>")
  check(pieces(ssml: #"<!-- a note --><speak>A.<!-- no <break time="1s"/> here --><break time="400ms"/><!-- x -->B.</speak>"#)
        == [Piece(text: "<speak>A.B.</speak>", pause: paragraphPause, breaks: [Break(at: 9, seconds: 0.4)])],
        "comments are notes for the writer: not read, and a break inside one is no break")
  check(wordFrames([(7, 0, 120), (10, 400, 200), (14, 0, 5000), (18, 40, 5010)], bytesPerFrame: 4).map(\.frame) == [0, 100, 5000, 5010],
        "a word offset that drops starts a new chunk where the audio had got to")
  check(quietFrame(levels: [0.1, 0.1, 0, 0, 0, 0.1, 0.1], w: 10, before: 65) == 30,
        "a break opens in the middle of the quiet stretch before its word")
  check(quietFrame(levels: [0.1, 0.05, 0.2], w: 10, before: 30) == 10,
        "with no quiet stretch, at the quietest moment")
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
  var utterances: [(AVSpeechUtterance, Piece)] = []
  var piece = Piece(text: "", pause: 0)
  var buffers: [AVAudioPCMBuffer] = []
  var words: [(at: Int, byte: Int, seen: Int)] = []
  var seen = 0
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
    // A piece is kept whole until it ends, so its breaks can be opened where
    // its words turned out to be. write() also hands over empty buffers in the
    // middle of an utterance, so its end is didFinish below, never an empty one.
    let u: AVSpeechUtterance
    (u, piece) = utterances.removeFirst()
    buffers = []
    words = []
    seen = 0
    synth.write(u, toBufferCallback: { [self] buffer in
      guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
      buffers.append(slice(pcm, 0, Int(pcm.frameLength)))  // a copy: the voice may reuse its buffer
      seen += Int(pcm.frameLength)
    }, toMarkerCallback: { [self] markers in
      for m in markers where m.mark == .word { words.append((m.textRange.location, m.byteSampleOffset, seen)) }
    })
  }

  func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
    guard let format = buffers.first?.format else { DispatchQueue.main.async { self.next() }; return }
    let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
    let rate = format.sampleRate
    let total = buffers.reduce(0) { $0 + Int($1.frameLength) }
    if !piece.breaks.isEmpty && words.isEmpty {
      fputs("this voice gives no word positions, so the breaks go to the end of the piece\n", stderr)
    }
    let w = Int(rate / 100)  // 10 ms
    let levels = rms(buffers, w)
    let gaps: [(frame: Int, seconds: Double)] = piece.breaks.map { b in
      let word = wordFrames(words, bytesPerFrame: bytesPerFrame).first { $0.at >= b.at }?.frame ?? total
      return (word >= total ? total : quietFrame(levels: levels, w: w, before: word), b.seconds)
    }.sorted { $0.frame < $1.frame }
    do {
      if file == nil { file = try aacFile(like: format) }
      var start = 0
      var pending = gaps[...]
      for b in buffers {
        let n = Int(b.frameLength)
        var from = 0
        while let g = pending.first, g.frame < start + n {
          let cut = max(g.frame - start, from)
          if cut > from { try file!.write(from: slice(b, from, cut - from)) }
          try file!.write(from: silence(format, g.seconds))
          from = cut
          pending = pending.dropFirst()
        }
        if from < n { try file!.write(from: from == 0 ? b : slice(b, from, n - from)) }
        start += n
      }
      for g in pending { try file!.write(from: silence(format, g.seconds)) }
      if piece.pause > 0 { try file!.write(from: silence(format, piece.pause)) }
    } catch {
      fputs("cannot write \(out.path): \(error)\n", stderr)
      exit(1)
    }
    DispatchQueue.main.async { self.next() }
  }

  func silence(_ format: AVAudioFormat, _ seconds: Double) -> AVAudioPCMBuffer {
    let gap = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * seconds))!
    gap.frameLength = gap.frameCapacity  // zero-filled
    return gap
  }

  /// count frames of b from frame `from`, copied.
  func slice(_ b: AVAudioPCMBuffer, _ from: Int, _ count: Int) -> AVAudioPCMBuffer {
    let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(max(count, 1)))!
    c.frameLength = AVAudioFrameCount(count)
    let bpf = Int(b.format.streamDescription.pointee.mBytesPerFrame)
    let src = UnsafeMutableAudioBufferListPointer(b.mutableAudioBufferList)
    let dst = UnsafeMutableAudioBufferListPointer(c.mutableAudioBufferList)
    for (s, d) in zip(src, dst) { memcpy(d.mData!, s.mData! + from * bpf, count * bpf) }
    return c
  }

  /// RMS of the first channel per window of w frames, on a -1…1 scale.
  func rms(_ buffers: [AVAudioPCMBuffer], _ w: Int) -> [Float] {
    var x: [Float] = []
    for b in buffers {
      let n = Int(b.frameLength), stride = b.stride
      if let f = b.floatChannelData { for i in 0..<n { x.append(f[0][i * stride]) } }
      else if let s = b.int16ChannelData { for i in 0..<n { x.append(Float(s[0][i * stride]) / 32768) } }
    }
    return Swift.stride(from: 0, to: x.count - w + 1, by: w).map { a in
      (x[a..<a + w].reduce(0) { $0 + $1 * $1 } / Float(w)).squareRoot()
    }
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
    return (u, p)
  }
  speaker.out = URL(fileURLWithPath: outputPath(input: first, out: args.count > 1 ? args[1] : nil))
  DispatchQueue.main.async { speaker.next() }
}

// The answers above arrive on the main queue, so it must not be blocked.
RunLoop.main.run()
