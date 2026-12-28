import AVFoundation
import CoreMedia

/// How loud a sound is, to show that it is getting through.
public enum AudioLevel {
    /// Even a quiet room is louder than this through a microphone that works.
    public static let silence: Float = 0.000_5

    /// Loudest value, from 0 to 1. 0 if the samples aren't 32-bit floating point.
    public static func peak(of sample: CMSampleBuffer) -> Float {
        guard let format = sample.formatDescription?.audioStreamBasicDescription, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        else { return 0 }
        let peak = try? sample.withAudioBufferList { buffers, _ in
            buffers.reduce(Float(0)) { result, buffer in
                UnsafeBufferPointer<Float>(buffer).reduce(result) { max($0, abs($1)) }
            }
        }
        return min(peak ?? 0, 1)
    }

    /// From 0 to 1 as people hear it, which is what a meter shows. Normal speech is a bit above the middle.
    public static func meter(_ peak: Float) -> Double {
        guard peak > 0 else { return 0 }
        return min(max((20 * log10(Double(peak)) + 54) / 54, 0), 1)
    }
}
