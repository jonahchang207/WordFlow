import AVFoundation
import Accelerate

/// Turns microphone audio into the overlay's bars. Not thread safe: its owner holds a lock.
nonisolated final class Spectrum {
  struct Reading: Sendable {
    /// `AppModel.bandCount` values, 0...1, low to high.
    var bands: [Float]
    var hearsSpeech: Bool
  }

  private static let size = 1024
  private static let bandCount = 16
  private static let frequencies: ClosedRange<Float> = 100...6500
  /// Quieter than this is silence, however quiet the room.
  private static let faintest: Float = -66
  /// Speech is at least this much louder than the room. Judged by the room, whispering counts too.
  private static let aboveRoom: Float = 9
  /// Louder than this is speech, however loud the room.
  private static let certain: Float = -45
  /// Quiet voices are drawn as if they were this loud.
  private static let drawnLevel: Float = -28
  /// Keeps the light on through the gaps between words.
  private static let hold: Float = 0.35

  private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningNormalized, count: size, isHalfWindow: false)
  private let fft = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self)
  private var pending: [Float] = []
  private var quietFor = Float.infinity
  /// How loud the room is without speech: drops at once, rises slowly.
  private var room: Float = -60
  /// How loud the voice has been lately.
  private var voice: Float = -28

  /// One reading per ~30th of a second of audio.
  func read(_ buffer: AVAudioPCMBuffer) -> [Reading] {
    guard let channel = buffer.floatChannelData?[0] else { return [] }
    let rate = Float(buffer.format.sampleRate)
    pending.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    let hop = Int(rate / 30)
    var readings: [Reading] = []
    while pending.count >= max(Self.size, hop) {
      readings.append(measure(Array(pending.prefix(Self.size)), rate: rate, seconds: Float(hop) / rate))
      pending.removeFirst(hop)
    }
    return readings
  }

  private func measure(_ samples: [Float], rate: Float, seconds: Float) -> Reading {
    let loudness = 20 * log10(max(vDSP.rootMeanSquare(samples), 1e-7))
    // Digital silence, as when the microphone starts, says nothing about the room.
    if loudness > -100 { room = min(loudness, room + 2 * seconds) }
    let speaks = loudness > Self.certain || loudness > max(Self.faintest, room + Self.aboveRoom)
    quietFor = speaks ? 0 : quietFor + seconds
    if speaks { voice = max(loudness, voice - 20 * seconds) }
    // Not so much that the room itself would show.
    let boost = max(0, min(Self.drawnLevel - voice, -52 - room))
    return Reading(bands: bands(samples, rate: rate, boost: boost), hearsSpeech: quietFor < Self.hold)
  }

  private func bands(_ samples: [Float], rate: Float, boost: Float) -> [Float] {
    guard let fft else { return [Float](repeating: 0, count: Self.bandCount) }
    let half = Self.size / 2
    let windowed = vDSP.multiply(samples, window)
    var real = [Float](repeating: 0, count: half)
    var imaginary = [Float](repeating: 0, count: half)
    var power = [Float](repeating: 0, count: half)
    real.withUnsafeMutableBufferPointer { real in
      imaginary.withUnsafeMutableBufferPointer { imaginary in
        guard let realBase = real.baseAddress, let imaginaryBase = imaginary.baseAddress else { return }
        var split = DSPSplitComplex(realp: realBase, imagp: imaginaryBase)
        windowed.withUnsafeBytes {
          vDSP.convert(interleavedComplexVector: [DSPComplex]($0.bindMemory(to: DSPComplex.self)), toSplitComplexVector: &split)
        }
        fft.forward(input: split, output: &split)
        vDSP.squareMagnitudes(split, result: &power)
      }
    }
    let ratio = Self.frequencies.upperBound / Self.frequencies.lowerBound
    func bin(_ band: Int) -> Int {
      let hertz = Self.frequencies.lowerBound * pow(ratio, Float(band) / Float(Self.bandCount))
      return min(max(1, Int(hertz * Float(Self.size) / rate)), half - 1)
    }
    return (0..<Self.bandCount).map { band in
      let low = bin(band)
      let peak = power[low..<max(low + 1, bin(band + 1))].max() ?? 0
      // vDSP's real FFT doubles amplitudes; a full-scale sine lands near 0 dB after this.
      let decibels = 10 * log10(max(peak, 1e-12)) - 20 * log10(Float(Self.size))
      return min(max((decibels + boost + 72) / 48, 0), 1)
    }
  }
}
