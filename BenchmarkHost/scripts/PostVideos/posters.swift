// posters.swift

import AVFoundation
import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let clips = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "mp4" }
for clip in clips {
    let poster = clip.deletingPathExtension().appendingPathExtension("jpg")
    guard !FileManager.default.fileExists(atPath: poster.path) else { continue }
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip))
    generator.appliesPreferredTrackTransform = true
    let (image, _) = try await generator.image(at: .zero)
    let rep = NSBitmapImageRep(cgImage: image)
    try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])!.write(to: poster)
    print("poster \(poster.lastPathComponent) \(image.width)x\(image.height)")
}
