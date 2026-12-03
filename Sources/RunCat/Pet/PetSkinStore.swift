import AppKit
import Foundation

enum PetSkinStore {
    static func ensureUserDirectory() throws -> URL {
        let root = PetSkinLoader.userRoot
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// 导入文件夹或 zip；返回导入后的皮肤。
    @discardableResult
    static func importPack(from url: URL) throws -> PetSkin {
        let manager = FileManager.default
        var temporary: URL?
        defer {
            if let temporary { try? manager.removeItem(at: temporary) }
        }

        let source: URL
        if url.pathExtension.lowercased() == "zip" {
            let dir = manager.temporaryDirectory
                .appendingPathComponent("RunCatSkin-\(UUID().uuidString)", isDirectory: true)
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
            temporary = dir
            try runDitto(["-x", "-k", "--noextattr", "--noqtn", url.path, dir.path])
            source = try findPackRoot(in: dir)
        } else {
            source = try findPackRoot(in: url)
        }

        let skin = try PetSkinLoader.load(at: source, source: .user)
        let destination = try ensureUserDirectory().appendingPathComponent(skin.id, isDirectory: true)
        if source.standardizedFileURL.path == destination.standardizedFileURL.path {
            return skin
        }
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.copyItem(at: source, to: destination)
        // 重新从目标位置加载，确保复制完整、校验通过。
        return try PetSkinLoader.load(at: destination, source: .user)
    }

    static func export(_ skin: PetSkin, to url: URL) throws {
        let manager = FileManager.default
        var destination = url
        if destination.pathExtension.isEmpty {
            destination.appendPathExtension("zip")
        }
        let isZip = destination.pathExtension.lowercased() == "zip"
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        if isZip {
            try runDitto([
                "-c", "-k", "--norsrc", "--noextattr",
                "--keepParent", skin.root.path, destination.path
            ])
        } else {
            try manager.copyItem(at: skin.root, to: destination)
        }
    }

    static func delete(skin: PetSkin) throws {
        guard skin.source == .user else {
            throw PetSkinError.invalid("内置皮肤不能删除")
        }
        try FileManager.default.removeItem(at: skin.root)
    }

    private static func findPackRoot(in url: URL) throws -> URL {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw PetSkinError.invalid("请选择皮肤文件夹或 .zip")
        }
        if manager.fileExists(atPath: url.appendingPathComponent("skin.json").path) {
            return url
        }
        let children = (try? manager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let candidates = children.filter {
            manager.fileExists(atPath: $0.appendingPathComponent("skin.json").path)
        }
        if candidates.count == 1 {
            return candidates[0]
        }
        if candidates.count > 1 {
            throw PetSkinError.invalid("压缩包里包含多个 skin.json，请只保留一个皮肤")
        }
        throw PetSkinError.invalid("没有找到 skin.json")
    }

    private static func runDitto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw PetSkinError.io(message?.isEmpty == false ? message! : "ditto 失败")
        }
    }
}
