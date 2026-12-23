// How many words Apple's speech model gets wrong when speech is fast, quiet or whispered.
// Computer voices only: whispers are made by swapping the voice for breath, so real ones will differ.
// Usage: swiftc -O -swift-version 5 tools/speech-bench.swift -o build/speech-bench && build/speech-bench
import AVFoundation
import Speech
setvbuf(stdout, nil, _IOLBF, 0)
let folder = FileManager.default.temporaryDirectory.appending(path: "wordflow-bench", directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let texts = [
 "This is a test of a really long sentence where I talk fast and quietly, and then I start whispering because my roommate is asleep and I still want to finish writing this message before I go to bed.",
 "Can you move the meeting with the design team to Thursday afternoon, and tell them that I will bring the new drawings, the budget and the list of parts we still have to order?",
 "I think the problem is that the server restarts every time somebody uploads a large picture, so we should check the memory first and then look at the settings.",
 "Remind me to buy milk, bread and coffee on the way home, and ask my sister whether she wants to come to the lake with us on Saturday morning.",
 "The train leaves at seven, so we have to be at the station before then, and somebody needs to bring the tickets because I left mine at the office.",
 "I read the whole report yesterday and I agree with most of it, but the second chapter is too long and the pictures are hard to understand.",
 "Please call the dentist and ask if they can see me next week, because my tooth hurts whenever I drink something cold.",
 "We should paint the kitchen first, then the hallway, and leave the bedroom for the spring when we can keep the windows open."]
let rate = 16000.0
let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
struct LCG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 29) } }
func gauss(_ g: inout LCG) -> Float { let u = Float.random(in: 1e-6..<1, using: &g), v = Float.random(in: 0..<1, using: &g); return sqrt(-2*log(u))*cos(2 * .pi * v) }
func say(_ t: String, wpm: Int, _ i: Int) throws -> [Float] {
  let p = folder.appending(path: "\(i)-\(wpm).wav").path
  if !FileManager.default.fileExists(atPath: p) {
    let q = Process(); q.executableURL = URL(filePath: "/usr/bin/say"); q.arguments = ["-v","Samantha","-r","\(wpm)","-o",p,"--data-format=LEF32@16000",t]; try q.run(); q.waitUntilExit() }
  let f = try AVAudioFile(forReading: URL(filePath: p), commonFormat: .pcmFormatFloat32, interleaved: false)
  let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!; try f.read(into: b)
  let pad = [Float](repeating: 0, count: 8000)
  return pad + Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))) + pad
}
/// Keeps the shape of the mouth (LPC), replaces the voice with breath.
func whisper(_ x: [Float]) -> [Float] {
  var g = LCG(s: 7); let N = 400, H = 160, P = 18
  var pre = x; for i in stride(from: x.count-1, to: 0, by: -1) { pre[i] = x[i] - 0.95*x[i-1] }
  var out = [Float](repeating: 0, count: x.count + N)
  let win = (0..<N).map { 0.5 - 0.5*cos(2 * .pi * Float($0)/Float(N)) }
  var s = 0
  while s + N < x.count {
    let fr = (0..<N).map { pre[s+$0]*win[$0] }
    var r = [Float](repeating: 0, count: P+1); for k in 0...P { for n in k..<N { r[k] += fr[n]*fr[n-k] } }
    r[0] = r[0]*1.0001 + 1e-9
    var a = [Float](repeating: 0, count: P+1); a[0]=1; var e = r[0]
    for i in 1...P { var acc = r[i]; for j in 1..<i { acc += a[j]*r[i-j] }; let k = -acc/e; var b = a; for j in 1..<i { b[j] = a[j]+k*a[i-j] }; b[i]=k; a=b; e *= (1-k*k) }
    let gain = sqrt(max(e,0)/Float(N)*2.6)
    var y = [Float](repeating: 0, count: N)
    for n in 0..<N { var v = gain*gauss(&g); for k in 1...P where n>=k { v -= a[k]*y[n-k] }; y[n]=v }
    for n in 0..<N { out[s+n] += y[n]*win[n]*0.8 }
    s += H }
  // half of the natural tilt back: whispers are brighter than speech
  for i in 1..<out.count { out[i] += 0.5*out[i-1] }
  return Array(out.prefix(x.count))
}
func rms(_ x: [Float]) -> Float { let l = x.filter { abs($0) > 1e-5 }; return sqrt(l.reduce(0){$0+$1*$1}/Float(max(1,l.count))) }
func level(_ x: [Float], _ db: Float, noise: Float) -> [Float] {
  var g = LCG(s: 99); let k = pow(10,db/20)/max(rms(x),1e-9), n = pow(10,noise/20); var lp: Float = 0
  return x.map { lp = 0.7*lp + 0.71*gauss(&g); return ((($0*k + lp*n)*32767).rounded()/32767) } }
func buffer(_ x: ArraySlice<Float>) -> AVAudioPCMBuffer { let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(x.count))!; b.frameLength = b.frameCapacity; for (i,v) in x.enumerated() { b.floatChannelData![0][i]=v }; return b }
let loc = Locale(identifier: "en_US")
func hear(_ x: [Float]) async throws -> String {
  let (st, c) = AsyncStream.makeStream(of: AnalyzerInput.self)
  func run(_ m: any SpeechModule, _ res: Task<String, any Error>) async throws -> String {
    let an = SpeechAnalyzer(modules: [m]); let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [m])!
    let conv = AnalyzerInputConverter(analyzerFormat: f)
    for i in stride(from: 0, to: x.count, by: 1024) { for q in try conv.convert(buffer(x[i..<min(x.count,i+1024)]), at: nil) { c.yield(q) } }
    for q in try conv.flush() { c.yield(q) }; c.finish()
    try await an.start(inputSequence: st); try await an.finalizeAndFinishThroughEndOfInput(); return try await res.value }
  let t = SpeechTranscriber(locale: loc, preset: .transcription)
  return try await run(t, Task { var s = ""; for try await r in t.results where r.isFinal { s += String(r.text.characters) }; return s }) }
func words(_ s: String) -> [String] { s.lowercased().split { !($0.isLetter || $0.isNumber || $0=="'") }.map(String.init) }
func errors(_ a: [String], _ b: [String]) -> Int { var d = Array(0...b.count); for i in 1...max(1,a.count) { var p = d[0]; d[0]=i; for j in stride(from: 1, through: b.count, by: 1) { let t = d[j]; d[j] = min(d[j]+1, d[j-1]+1, p+(a[i-1]==b[j-1] ? 0:1)); p=t } }; return d[b.count] }


let cases: [(String, Int, Bool, Float, Float)] = [
  ("normal", 180, false, -25, -70), ("very fast", 380, false, -25, -70), ("very quiet", 200, false, -62, -72),
  ("whisper", 180, true, -50, -70), ("fast whisper", 270, true, -50, -70), ("faint whisper", 180, true, -60, -72),
  ("whisper, noisy room", 200, true, -50, -56)]
print("wrong words (of \(texts.flatMap(words).count) each)")
for (name, wpm, whispered, loudness, noise) in cases {
  var wrong = 0, total = 0
  for (i, t) in texts.enumerated() {
    let voice = try say(t, wpm: wpm, i)
    let heard = try await hear(level(whispered ? whisper(voice) : voice, loudness, noise: noise))
    wrong += errors(words(t), words(heard)); total += words(t).count }
  print(name.padding(toLength: 22, withPad: " ", startingAt: 0) + String(format: "%3d  %.1f%%", wrong, Double(wrong) * 100 / Double(total))) }
