import Foundation

enum PetSkinCLI {
    static func runFromCommandLine() -> Int32? {
        let args = CommandLine.arguments
        guard args.count >= 2 else { return nil }

        if args[1] == "--validate-pet-skins" {
            var failed = 0
            let root = PetSkinLoader.builtinRoot
            print("内置目录: \(root?.path ?? "无")")
            for skin in PetSkinLoader.allSkins() {
                let states = skin.pack.states.keys.sorted().joined(separator: ",")
                print("✓ \(skin.id) [\(skin.source.rawValue)] \(skin.name)  states=\(states)  parts=\(skin.pack.parts.count)  animations=\(skin.pack.animations.count)")
            }
            if let root, let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                for entry in entries where entry.pathExtension == "" {
                    var isDirectory: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory),
                          isDirectory.boolValue else { continue }
                    do {
                        _ = try PetSkinLoader.load(at: entry, source: .builtin)
                    } catch {
                        failed += 1
                        print("✗ \(entry.lastPathComponent): \(error.localizedDescription)")
                    }
                }
            }
            return failed == 0 ? 0 : 1
        }

        if args[1] == "--export-pet-skin", args.count >= 3 {
            let id = args[2]
            guard let skin = PetSkinLoader.load(id: id) else {
                print("找不到皮肤 \(id)")
                return 1
            }
            let destination = args.count >= 4
                ? URL(fileURLWithPath: args[3])
                : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("\(skin.id).zip")
            do {
                try PetSkinStore.export(skin, to: destination)
                print("已导出到 \(destination.path)")
                return 0
            } catch {
                print(error.localizedDescription)
                return 1
            }
        }

        if args[1] == "--import-pet-skin", args.count >= 3 {
            do {
                let skin = try PetSkinStore.importPack(from: URL(fileURLWithPath: args[2]))
                print("已导入 \(skin.id) \(skin.name) -> \(skin.root.path)")
                return 0
            } catch {
                print(error.localizedDescription)
                return 1
            }
        }

        return nil
    }
}
