import AppKit
import Foundation

extension Notification.Name {
    static let customFramesDidChange = Notification.Name("RunCat.customFramesDidChange")
}

enum CustomFrameStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent("RunCat", isDirectory: true)
            .appendingPathComponent("Frames", isDirectory: true)
    }

    @discardableResult
    static func ensureDirectory() -> URL {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func frameURLs() -> [URL] {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }

        let supported: Set<String> = ["png", "jpg", "jpeg", "tiff", "tif", "heic"]
        return files
            .filter { supported.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func loadImages(height: CGFloat) -> [NSImage] {
        frameURLs().compactMap { url in
            guard let image = NSImage(contentsOf: url), image.size.height > 0 else { return nil }
            let ratio = image.size.width / image.size.height
            image.size = NSSize(width: height * ratio, height: height)
            return image
        }
    }

    static func revealInFinder() {
        ensureDirectory()
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }

    static func sampleFramesIfNeeded() {
        ensureDirectory()
        let files = frameURLs()
        guard files.isEmpty else { return }
        // 首次打开「自制」时放入一张说明图，避免用户不知道格式
        for (index, frame) in CatRenderer.images(
            style: .classic,
            height: 96,
            frames: 4,
            color: .white,
            template: false
        ).enumerated() {
            guard let tiff = frame.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            let url = directory.appendingPathComponent(String(format: "frame_%02d.png", index + 1))
            try? png.write(to: url)
        }
    }
}
