// VideoSpikeViewController.swift

import AVFoundation
import UIKit

/// On-device spike screen for VelocityUI-ns55.1. Plain UIKit, not part of the library.
final class VideoSpikeViewController: UIViewController {
    private static let mp4s: [URL] = [
        "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4",
        "https://test-videos.co.uk/vids/jellyfish/mp4/h264/360/Jellyfish_360_10s_1MB.mp4",
        "https://test-videos.co.uk/vids/sintel/mp4/h264/360/Sintel_360_10s_1MB.mp4",
        "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4",
        "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/friday.mp4",
        "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/720/Big_Buck_Bunny_720_10s_2MB.mp4",
    ].compactMap(URL.init(string:))
    private static let hls = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!

    private let container = UIView()
    private let logView = UITextView()
    private let meterLabel = UILabel()
    private var slots: [VideoSpikeSlot] = []
    private var meter = VideoSpikeFrameMeter()
    private var link: CADisplayLink?
    private var corners = false
    private var runCounter = 0
    private let started = CACurrentMediaTime()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Video spike"
        view.backgroundColor = .systemBackground
        buildUI()
        log("session category=\(AVAudioSession.sharedInstance().category.rawValue) options=\(AVAudioSession.sharedInstance().categoryOptions.rawValue) otherAudioPlaying=\(AVAudioSession.sharedInstance().isOtherAudioPlaying)")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        link?.invalidate()
        link = nil
        reset()
    }

    @objc private func tick(_ l: CADisplayLink) {
        meter.tick(l.timestamp)
        if Int(l.timestamp * 60) % 30 == 0 { meterLabel.text = meter.text }
        for s in slots { s.pollLoopFrame(hostTime: l.timestamp) }
    }

    // MARK: Scenarios

    private func musicTest(ambient: Bool) {
        reset()
        let s = AVAudioSession.sharedInstance()
        if ambient {
            do { try s.setCategory(.ambient, options: [.mixWithOthers]) } catch { log("setCategory failed: \(error)") }
        }
        log("MUSIC \(ambient ? "ambient+mixWithOthers" : "default session"): category=\(s.category.rawValue) otherAudioPlaying=\(s.isOtherAudioPlaying)")
        let slot = makeSlot("music", frame: container.bounds, poster: false)
        slot.attach(AVPlayerItem(url: Self.mp4s[0]), play: true)
        slot.enableLoop(measure: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.log("MUSIC +2s: otherAudioPlaying=\(AVAudioSession.sharedInstance().isOtherAudioPlaying) rate=\(slot.player.rate). Did your music stop?")
        }
    }

    private func decoderTest(count: Int) {
        reset()
        let cols = 4, w = container.bounds.width / CGFloat(cols), h = w * 0.75
        log("DECODER: attaching \(count) players")
        for i in 0..<count {
            let f = CGRect(x: CGFloat(i % cols) * w, y: CGFloat(i / cols) * h, width: w - 2, height: h - 2)
            let slot = makeSlot("p\(i)", frame: f, poster: false)
            slot.attach(AVPlayerItem(url: i == count - 1 ? Self.hls : Self.mp4s[i % Self.mp4s.count]), play: true)
            slot.enableLoop(measure: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self else { return }
            self.log("DECODER +6s summary (status 1=ready/playing ok, 2=failed):")
            self.slots.forEach { self.log("  " + $0.summary()) }
        }
    }

    private func firstFrameTest(prepared: Bool) {
        reset()
        runCounter += 1
        let url = Self.mp4s[runCounter % Self.mp4s.count]
        let slot = makeSlot("first", frame: container.bounds, poster: true)
        log("FIRST FRAME \(prepared ? "PREPARED" : "UNPREPARED") \(url.lastPathComponent). Orange poster must switch straight to video, no black.")
        if !prepared {
            slot.attach(AVPlayerItem(asset: AVURLAsset(url: url)), play: true)
            return
        }
        Task { @MainActor [weak self] in
            let t0 = CACurrentMediaTime()
            let asset = AVURLAsset(url: url)
            do { _ = try await asset.load(.isPlayable, .tracks) } catch { self?.log("asset load failed: \(error)") }
            self?.log(String(format: "asset load(isPlayable,tracks) took %.0f ms", (CACurrentMediaTime() - t0) * 1000))
            let t1 = CACurrentMediaTime()
            let item = AVPlayerItem(asset: asset)
            self?.log(String(format: "AVPlayerItem create on main %.2f ms", (CACurrentMediaTime() - t1) * 1000))
            slot.attach(item, play: true)
        }
    }

    private func toggleCorners() {
        corners.toggle()
        log("CORNERS \(corners ? "ON (16pt + masksToBounds)" : "OFF"). Before toggle: \(meter.text)")
        slots.forEach { $0.setCorners(corners) }
        meter = VideoSpikeFrameMeter()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            self.log("CORNERS \(self.corners ? "ON" : "OFF") after 4s, \(self.slots.count) players: \(self.meter.text)")
        }
    }

    private func loopTest() {
        reset()
        let slot = makeSlot("loop", frame: container.bounds, poster: false)
        slot.attach(AVPlayerItem(url: Self.mp4s[4]), play: true)
        slot.enableLoop(measure: true)
        log("LOOP: friday.mp4, seek-to-zero on DidPlayToEndTime. Watch for a visible hitch.")
    }

    // MARK: Helpers

    private func makeSlot(_ name: String, frame: CGRect, poster: Bool) -> VideoSpikeSlot {
        let slot = VideoSpikeSlot(name: name, frame: frame, parent: container.layer, withPoster: poster) { [weak self] in self?.log($0) }
        slot.setCorners(corners)
        slots.append(slot)
        return slot
    }

    private func reset() {
        slots.forEach { $0.teardown() }
        slots.removeAll()
    }

    private func log(_ s: String) {
        let line = String(format: "%6.2f %@", CACurrentMediaTime() - started, s)
        print("[VideoSpike] \(line)")
        logView.text += line + "\n"
        logView.scrollRangeToVisible(NSRange(location: logView.text.utf16.count - 1, length: 1))
    }

    // MARK: UI

    private func buildUI() {
        let info = UILabel()
        info.numberOfLines = 0
        info.font = .systemFont(ofSize: 12)
        info.text = "Music: start music in another app, come back, press button 1, watch whether the music stops. "
            + "Then force-quit this app, start music again, relaunch, and press button 2.\n"
            + "Run each test once, then read the log (also in Xcode console as [VideoSpike])."
        let rows: [[(String, () -> Void)]] = [
            [("1 Music: default", { [unowned self] in musicTest(ambient: false) }),
             ("2 Music: ambient", { [unowned self] in musicTest(ambient: true) })],
            [("Decoders 4", { [unowned self] in decoderTest(count: 4) }),
             ("6", { [unowned self] in decoderTest(count: 6) }),
             ("8", { [unowned self] in decoderTest(count: 8) })],
            [("First frame: prepared", { [unowned self] in firstFrameTest(prepared: true) }),
             ("unprepared", { [unowned self] in firstFrameTest(prepared: false) })],
            [("Corners on/off", { [unowned self] in toggleCorners() }),
             ("Loop", { [unowned self] in loopTest() }),
             ("Stop", { [unowned self] in reset() })],
        ]
        let stack = UIStackView(arrangedSubviews: [info] + rows.map(makeRow) + [meterLabel, container, logView])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        meterLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        meterLabel.text = "frame: warming up"
        container.backgroundColor = .darkGray
        container.heightAnchor.constraint(equalToConstant: 190).isActive = true
        logView.isEditable = false
        logView.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        logView.backgroundColor = .secondarySystemBackground
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    private func makeRow(_ items: [(String, () -> Void)]) -> UIStackView {
        let row = UIStackView(arrangedSubviews: items.map { title, action in
            var cfg = UIButton.Configuration.tinted()
            cfg.title = title
            cfg.buttonSize = .small
            cfg.titleLineBreakMode = .byTruncatingTail
            return UIButton(configuration: cfg, primaryAction: UIAction { _ in action() })
        })
        row.distribution = .fillEqually
        row.spacing = 6
        return row
    }
}
