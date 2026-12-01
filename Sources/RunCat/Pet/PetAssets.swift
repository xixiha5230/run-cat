import AppKit

enum PetAssets {
    static let normal = load("pet.png")
    static let done = load("pet-done.png")
    static let sleep = load("pet-sleep.png")

    static func dataURLs() -> (normal: String, done: String, sleep: String) {
        (
            dataURL(named: "pet.png") ?? "",
            dataURL(named: "pet-done.png") ?? "",
            dataURL(named: "pet-sleep.png") ?? ""
        )
    }

    private static func dataURL(named name: String) -> String? {
        for url in candidates(name) {
            guard let image = NSImage(contentsOf: url),
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                continue
            }
            return "data:image/png;base64,\(png.base64EncodedString())"
        }
        guard let image = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: nil),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        return "data:image/png;base64,\(png.base64EncodedString())"
    }

    private static func load(_ name: String) -> NSImage? {
        for url in candidates(name) {
            if let image = NSImage(contentsOf: url) {
                image.isTemplate = false
                return image
            }
        }
        return NSImage(
            systemSymbolName: "pawprint.fill",
            accessibilityDescription: "Cat Pet"
        )
    }

    private static func candidates(_ name: String) -> [URL] {
        var result: [URL] = []
        if let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            result.append(
                base
                    .appendingPathComponent("cat-pet-codex", isDirectory: true)
                    .appendingPathComponent(name)
            )
            result.append(
                base
                    .appendingPathComponent("RunCat", isDirectory: true)
                    .appendingPathComponent("Pet", isDirectory: true)
                    .appendingPathComponent(name)
            )
        }
        if let resources = Bundle.main.resourceURL {
            result.append(
                resources
                    .appendingPathComponent("Pet", isDirectory: true)
                    .appendingPathComponent(name)
            )
        }
        result.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources", isDirectory: true)
                .appendingPathComponent("Pet", isDirectory: true)
                .appendingPathComponent(name)
        )
        return result
    }
}
