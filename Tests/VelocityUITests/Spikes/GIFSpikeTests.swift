// GIFSpikeTests.swift

#if canImport(UIKit)
import XCTest
import ImageIO
import Darwin
@_spi(Diagnostics) @testable import VelocityUI

/// Spike VelocityUI-z3fn.2: ring budget, decode path, lazy-decode trap, delay rule,
/// decode cap and disposal for GIF frames. Fixtures are built in-process (no binaries).
/// Timings are logged as `GIFSPIKE ...` lines; only correctness properties are asserted.
final class GIFSpikeTests: XCTestCase {

    // MARK: - Helpers

    private func log(_ s: String) { print("GIFSPIKE \(s)") }

    private func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

    private func stats(_ ms: [Double]) -> String {
        let s = ms.sorted()
        guard !s.isEmpty else { return "n=0" }
        return String(format: "n=%d median=%.2fms p99=%.2fms max=%.2fms", s.count, s[s.count / 2],
                      s[min(s.count - 1, Int(Double(s.count) * 0.99))], s.last!)
    }

    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Int(info.phys_footprint)
    }

    private func mb(_ bytes: Int) -> String { String(format: "%.1fMB", Double(bytes) / 1_048_576) }

    private func makeSource(_ data: Data) throws -> CGImageSource {
        try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
    }

    private func rawFrame(_ src: CGImageSource, _ i: Int) -> CGImage? {
        CGImageSourceCreateImageAtIndex(src, i, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    private func thumbFrame(_ src: CGImageSource, _ i: Int, maxPixel: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(src, i, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    /// Candidate production rule: unclamped delay, else clamped, and <= 0.01s becomes 0.1s.
    private func frameDelay(_ src: CGImageSource, _ i: Int) -> (rule: Double, unclamped: Double?, clamped: Double?) {
        let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
        let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let u = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
        let c = (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
        let raw = u ?? c ?? 0.1
        return (raw <= 0.01 ? 0.1 : raw, u, c)
    }

    private func bytes(_ image: CGImage) -> Int { image.bytesPerRow * image.height }

    // MARK: - Q1 ring buffer budget and resident memory

    func testQ1_ringNeverExceedsBudget() throws {
        let frameCount = 200
        let data = SpikeGIF.build(width: 160, height: 160,
                                  frames: (0..<frameCount).map { SpikeGIF.patternFrame(size: 160, index: $0) })
        let target = CGSize(width: 300, height: 300), scale: CGFloat = 3
        let frameBytes = pixelLength(300, scale: 3) * pixelLength(300, scale: 3) * 4
        log("Q1 frameBytes(300pt@3x)=\(frameBytes) (\(mb(frameBytes)))")

        for budget in [4, 8, 16] {
            let src = try makeSource(data)
            XCTAssertEqual(CGImageSourceGetCount(src), frameCount)
            let base = footprint()
            var ring: [Int: CGImage] = [:]
            var peakCount = 0, peakBytes = 0, peakFootprint = base
            for i in 0..<frameCount {
                if i >= budget { ring[i - budget] = nil }
                let raw = try XCTUnwrap(rawFrame(src, i))
                ring[i] = try XCTUnwrap(normaliseAndRound(raw, targetSize: target, cornerRadius: 12, scale: scale))
                peakCount = max(peakCount, ring.count)
                peakBytes = max(peakBytes, ring.values.reduce(0) { $0 + bytes($1) })
                if i % 10 == 0 { peakFootprint = max(peakFootprint, footprint()) }
            }
            peakFootprint = max(peakFootprint, footprint())
            let delta = peakFootprint - base
            log("Q1 budget=\(budget) peakFrames=\(peakCount) ringBytes=\(mb(peakBytes)) footprintDelta=\(mb(delta)) allFramesWouldBe=\(mb(frameBytes * frameCount))")
            XCTAssertLessThanOrEqual(peakCount, budget)
            XCTAssertLessThan(delta, frameBytes * frameCount / 4, "resident memory must track the ring, not all frames")
        }
    }

    // MARK: - Q2 decode cost, Q3 lazy-decode trap

    func testQ2Q3_decodePathsAndLazyDecode() throws {
        let data = SpikeGIF.build(width: 480, height: 480, frames: (0..<30).map { SpikeGIF.patternFrame(size: 480, index: $0) })
        let src = try makeSource(data)
        let target = CGSize(width: 200, height: 200), scale: CGFloat = 2     // 400px
        let px = pixelLength(200, scale: 2)
        var tA: [Double] = [], tB: [Double] = [], tThumbOnly: [Double] = []
        var samePixels = 0

        for i in 0..<30 {
            var t = now()
            let raw = try XCTUnwrap(rawFrame(src, i))
            let a = try XCTUnwrap(normaliseAndRound(raw, targetSize: target, cornerRadius: 12, scale: scale))
            tA.append(now() - t)
            t = now()
            let th = try XCTUnwrap(thumbFrame(src, i, maxPixel: px))
            tThumbOnly.append(now() - t)
            let b = try XCTUnwrap(normaliseAndRound(th, targetSize: target, cornerRadius: 12, scale: scale))
            tB.append(now() - t)
            XCTAssertTrue(isBGRA8888(a)); XCTAssertTrue(isBGRA8888(b))
            XCTAssertEqual(a.width, px); XCTAssertEqual(b.width, px)
            if i == 0 {
                log("Q2/Q3 raw: \(raw.width)x\(raw.height) bgra=\(isBGRA8888(raw)) | thumb: \(th.width)x\(th.height) bgra=\(isBGRA8888(th))")
            }
            if let pa = SpikePixels(a), let pb = SpikePixels(b) {
                let p = (px / 2, px / 2)
                let (ca, cb) = (pa.at(p.0, p.1), pb.at(p.0, p.1))
                if abs(ca.r - cb.r) + abs(ca.g - cb.g) + abs(ca.b - cb.b) <= 24 { samePixels += 1 }
            }
        }
        log("Q2 CreateImageAtIndex+normalise: \(stats(tA))")
        log("Q2 CreateThumbnailAtIndex(cacheImmediately)+normalise: \(stats(tB)) (thumbnail alone: \(stats(tThumbOnly)))")
        log("Q2 centre pixel within tolerance on \(samePixels)/30 frames")

        // Q3: does the fast path return the source-backed image, and is the raw image lazy?
        let raw0 = try XCTUnwrap(rawFrame(src, 0))
        let rawIsBGRA = isBGRA8888(raw0)
        let sameSize = CGSize(width: raw0.width, height: raw0.height)
        let fast = normaliseAndRound(raw0, targetSize: sameSize, cornerRadius: 0, scale: 1)
        log("Q3 fastPath: rawIsBGRA=\(rawIsBGRA) returnedSource=\(fast === raw0)")
        let th0 = try XCTUnwrap(thumbFrame(src, 0, maxPixel: 480))
        let fastTh = normaliseAndRound(th0, targetSize: CGSize(width: th0.width, height: th0.height), cornerRadius: 0, scale: 1)
        log("Q3 fastPath(thumbnail): thumbIsBGRA=\(isBGRA8888(th0)) returnedSource=\(fastTh === th0)")
        let rounded = try XCTUnwrap(normaliseAndRound(raw0, targetSize: sameSize, cornerRadius: 8, scale: 1))
        XCTAssertFalse(rounded === raw0, "rounded output must be a fresh bitmap")

        func firstDraw(_ img: CGImage) -> Double {
            let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            let t = now()
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            return now() - t
        }
        var rawFirst: [Double] = [], rawSecond: [Double] = [], normFirst: [Double] = [], thumbFirst: [Double] = []
        for i in 0..<10 {
            let r = try XCTUnwrap(rawFrame(src, i))
            rawFirst.append(firstDraw(r)); rawSecond.append(firstDraw(r))
            let n = try XCTUnwrap(normaliseAndRound(try XCTUnwrap(rawFrame(src, i)), targetSize: sameSize, cornerRadius: 8, scale: 1))
            normFirst.append(firstDraw(n))
            thumbFirst.append(firstDraw(try XCTUnwrap(thumbFrame(src, i, maxPixel: 480))))
        }
        log("Q3 first draw of raw (ShouldCache false): \(stats(rawFirst)); second draw: \(stats(rawSecond))")
        log("Q3 first draw of normalised: \(stats(normFirst)); of thumbnail(cacheImmediately): \(stats(thumbFirst))")

        // Large-dimension source decoded straight to display size.
        let big = SpikeGIF.build(width: 3000, height: 2000, frames: (0..<2).map { f in
            var fr = SpikeGIF.patternFrame(size: 1, index: f)
            fr.width = 3000; fr.height = 2000
            fr.indices = (0..<(3000 * 2000)).map { UInt8(4 + ($0 + f) % 250) }
            return fr
        })
        let bigSrc = try makeSource(big)
        let tr = now()
        let bigRaw = try XCTUnwrap(rawFrame(bigSrc, 0))
        let bigA = normaliseAndRound(bigRaw, targetSize: CGSize(width: 300, height: 200), cornerRadius: 12, scale: 2)
        let tRaw = now() - tr
        let tt = now()
        let bigTh = try XCTUnwrap(thumbFrame(bigSrc, 0, maxPixel: 600))
        let bigB = normaliseAndRound(bigTh, targetSize: CGSize(width: 300, height: 200), cornerRadius: 12, scale: 2)
        let tThumb = now() - tt
        log("Q2 large 3000x2000 -> 600x400: raw+normalise=\(String(format: "%.1f", tRaw))ms thumb+normalise=\(String(format: "%.1f", tThumb))ms thumbSize=\(bigTh.width)x\(bigTh.height)")
        XCTAssertEqual(bigA.map(isBGRA8888), true); XCTAssertEqual(bigB.map(isBGRA8888), true)
    }

    // MARK: - Q4 delay rule

    func testQ4_delayRule() throws {
        let delays: [UInt16] = [0, 1, 2, 5, 10, 50]
        let frames = delays.enumerated().map { SpikeGIF.patternFrame(size: 8, index: $0.offset, delay: $0.element) }
        let src = try makeSource(SpikeGIF.build(width: 8, height: 8, frames: frames))
        let expected: [Double] = [0.1, 0.1, 0.02, 0.05, 0.1, 0.5]
        for (i, cs) in delays.enumerated() {
            let d = frameDelay(src, i)
            log("Q4 stored=\(cs)cs unclamped=\(String(describing: d.unclamped)) clamped=\(String(describing: d.clamped)) rule=\(d.rule)")
            XCTAssertEqual(d.rule, expected[i], accuracy: 0.0001, "delay \(cs)cs")
        }
    }

    // MARK: - Q5 concurrency cap

    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var current = 0
        private(set) var peak = 0
        func enter() { lock.lock(); current += 1; peak = max(peak, current); lock.unlock() }
        func leave() { lock.lock(); current -= 1; lock.unlock() }
    }

    @MainActor
    func testQ5_concurrencyCapAndMainThreadGaps() async throws {
        let data = SpikeGIF.build(width: 480, height: 480, frames: (0..<30).map { SpikeGIF.patternFrame(size: 480, index: $0) })
        let queue = DispatchQueue(label: "gif.spike.decode", qos: .utility, attributes: .concurrent)
        for cap in [2, 8] {
            let sem = AsyncSemaphore(value: cap)
            let probe = Probe()
            var gaps: [Double] = []
            var stop = false
            let ticker = Task { @MainActor in
                while !stop {
                    let t = DispatchTime.now().uptimeNanoseconds
                    try? await Task.sleep(nanoseconds: 4_000_000)
                    gaps.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6 - 4)
                }
            }
            let t0 = now()
            await withTaskGroup(of: Void.self) { group in
                for n in 0..<60 {
                    group.addTask {
                        try? await sem.wait()
                        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                            queue.async {
                                probe.enter()
                                if let s = CGImageSourceCreateWithData(data as CFData, nil),
                                   let raw = CGImageSourceCreateImageAtIndex(s, n % 30, [kCGImageSourceShouldCache: false] as CFDictionary) {
                                    _ = normaliseAndRound(raw, targetSize: CGSize(width: 200, height: 200), cornerRadius: 12, scale: 2)
                                }
                                probe.leave()
                                c.resume()
                            }
                        }
                        await sem.signal()
                    }
                }
            }
            let total = now() - t0
            stop = true
            await ticker.value
            log("Q5 cap=\(cap) peakConcurrent=\(probe.peak) total=\(String(format: "%.0f", total))ms mainTickOverrun: \(stats(gaps))")
            XCTAssertLessThanOrEqual(probe.peak, cap)
        }
    }

    // MARK: - Q6 disposal and partial frames

    func testQ6_partialFramesAndDisposal() throws {
        let n = 16
        let f0 = SpikeGIFFrame(width: n, height: n, indices: [UInt8](repeating: 1, count: n * n), disposal: 1)
        let f1 = SpikeGIFFrame(x: 4, y: 4, width: 8, height: 8, indices: [UInt8](repeating: 2, count: 64), disposal: 2)
        let f2 = SpikeGIFFrame(x: 2, y: 2, width: 4, height: 4, indices: [UInt8](repeating: 3, count: 16),
                               disposal: 1, transparentIndex: 0)
        let src = try makeSource(SpikeGIF.build(width: n, height: n, frames: [f0, f1, f2]))
        XCTAssertEqual(CGImageSourceGetCount(src), 3)

        func check(_ img: CGImage, label: String) throws -> [(r: Int, g: Int, b: Int, a: Int)] {
            let p = try XCTUnwrap(SpikePixels(img))
            return [p.at(1, 1), p.at(8, 8), p.at(3, 3), p.at(10, 10)]
        }
        for (label, make) in [("create", { (i: Int) in self.rawFrame(src, i) }),
                              ("thumb", { (i: Int) in self.thumbFrame(src, i, maxPixel: n) })] {
            let frames = try (0..<3).map { try XCTUnwrap(make($0), "\(label) frame \($0)") }
            let p1 = try check(frames[1], label: label), p2 = try check(frames[2], label: label)
            log("Q6 \(label) f1 (1,1)=\(p1[0]) (8,8)=\(p1[1])")
            log("Q6 \(label) f2 (1,1)=\(p2[0]) (3,3)=\(p2[2]) (10,10)=\(p2[3])")
            XCTAssertGreaterThan(p1[0].r, 200, "\(label): f1 keeps red from f0 outside its patch")
            XCTAssertGreaterThan(p1[1].b, 200, "\(label): f1 patch is blue")
            XCTAssertGreaterThan(p2[0].r, 200, "\(label): f2 keeps red outside f1's disposed rect")
            XCTAssertGreaterThan(p2[2].g, 200, "\(label): f2 patch is green")
        }
    }

    // MARK: - Q7 sequential versus random frame access

    func testQ7_sequentialVersusRandomAccess() throws {
        let count = 60, canvas = 480
        let base = SpikeGIF.patternFrame(size: canvas, index: 0)
        let data = SpikeGIF.build(width: canvas, height: canvas,
                                  frames: [base] + (1..<count).map { SpikeGIF.patchFrame(canvas: canvas, index: $0, patch: 120) })
        var order = Array(0..<count)
        var rng = SystemRandomNumberGenerator()
        order.shuffle(using: &rng)

        func run(_ indices: [Int]) throws -> [Double] {
            let src = try makeSource(data)
            return try indices.map { i in
                let t = now()
                _ = try XCTUnwrap(rawFrame(src, i))
                return now() - t
            }
        }
        let seq = try run(Array(0..<count)), rnd = try run(order)
        log("Q7 sequential: \(stats(seq)) mean=\(String(format: "%.2f", seq.reduce(0, +) / Double(count)))ms")
        log("Q7 random: \(stats(rnd)) mean=\(String(format: "%.2f", rnd.reduce(0, +) / Double(count)))ms")
        let wrap = try run([count - 1, 0])
        log("Q7 wrap last->0: \(wrap.map { String(format: "%.2f", $0) })ms")
    }
}
#endif
