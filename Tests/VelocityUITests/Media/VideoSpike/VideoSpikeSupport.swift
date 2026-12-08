// VideoSpikeSupport.swift

import AVFoundation
import CoreVideo
import XCTest

/// Spike helpers (VelocityUI-ns55.1): tiny generated H.264 fixtures and percentile stats.
enum VideoSpikeSupport {
    struct Stats: CustomStringConvertible {
        let median: Double
        let p99: Double
        let count: Int
        var description: String {
            String(format: "n=%d median=%.3f ms p99=%.3f ms", count, median, p99)
        }
    }

    static func stats(_ samplesMs: [Double], dropFirst warmup: Int = 0) -> Stats {
        let s = Array(samplesMs.dropFirst(warmup)).sorted()
        precondition(!s.isEmpty)
        return Stats(median: s[s.count / 2], p99: s[min(s.count - 1, Int(Double(s.count) * 0.99))], count: s.count)
    }

    static func timeMs(_ body: () -> Void) -> Double {
        let t0 = DispatchTime.now().uptimeNanoseconds
        body()
        return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
    }

    /// Writes a small H.264 mp4 (160x90, 30 fps) into the temp dir and returns its URL.
    static func makeFixture(name: String, frames: Int = 30, hue: CGFloat = 0.1) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90,
            ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? URLError(.cannotCreateFile) }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { await Task.yield() }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &pb)
            guard let buf = pb else { throw URLError(.cannotCreateFile) }
            CVPixelBufferLockBaseAddress(buf, [])
            if let base = CVPixelBufferGetBaseAddress(buf) {
                let v = UInt8((Int(hue * 255) + i * 6) % 256)
                memset(base, Int32(v), CVPixelBufferGetBytesPerRow(buf) * 90)
            }
            CVPixelBufferUnlockBaseAddress(buf, [])
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? URLError(.cannotCreateFile) }
        return url
    }
}
