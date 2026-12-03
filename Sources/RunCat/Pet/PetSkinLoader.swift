import AppKit
import Foundation

enum PetSkinError: LocalizedError {
    case notFound(String)
    case invalid(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let value): return "找不到皮肤：\(value)"
        case .invalid(let value): return "皮肤格式错误：\(value)"
        case .io(let value): return "皮肤读写失败：\(value)"
        }
    }
}

enum PetSkinLoader {
    static let builtinID = "orange"

    static var userRoot: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent("RunCat", isDirectory: true)
            .appendingPathComponent("PetSkins", isDirectory: true)
    }

    static var legacyRoot: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent("RunCat", isDirectory: true)
            .appendingPathComponent("Pet", isDirectory: true)
    }

    static var builtinRoot: URL? {
        if let resources = Bundle.main.resourceURL {
            let bundled = resources.appendingPathComponent("PetSkins", isDirectory: true)
            if FileManager.default.fileExists(atPath: bundled.path) {
                return bundled
            }
        }
        let dev = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("PetSkins", isDirectory: true)
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }

    // MARK: - 读取

    static func allSkins() -> [PetSkin] {
        var result: [PetSkin] = []
        if let root = builtinRoot,
           let entries = try? FileManager.default.contentsOfDirectory(
               at: root,
               includingPropertiesForKeys: [.isDirectoryKey],
               options: [.skipsHiddenFiles]
           ) {
            for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard isDirectory(url) else { continue }
                if let skin = try? load(at: url, source: .builtin) {
                    result.append(skin)
                }
            }
        }
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: userRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard isDirectory(url) else { continue }
                if let skin = try? load(at: url, source: .user),
                   !result.contains(where: { $0.id == skin.id }) {
                    result.append(skin)
                }
            }
        }
        if let legacy = legacySkin() {
            result.append(legacy)
        }
        return result
    }

    static func load(id: String) -> PetSkin? {
        allSkins().first { $0.id == id }
    }

    static func preferredSkin(id: String) -> PetSkin {
        if let skin = load(id: id) { return skin }
        if let fallback = load(id: builtinID) { return fallback }
        if let any = allSkins().first { return any }
        // 理论上不会走到这里；给一个空包保证 UI 不崩。
        return PetSkin(
            pack: PetSkinPack.empty,
            root: userRoot,
            source: .builtin
        )
    }

    static func load(at url: URL, source: PetSkin.Source) throws -> PetSkin {
        let manifest = url.appendingPathComponent("skin.json")
        guard FileManager.default.fileExists(atPath: manifest.path) else {
            throw PetSkinError.notFound("\(url.lastPathComponent)/skin.json")
        }
        let data: Data
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: manifest.path)
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            if size > 5 * 1024 * 1024 {
                throw PetSkinError.invalid("skin.json 超过 5MB")
            }
            data = try Data(contentsOf: manifest)
        } catch {
            if let error = error as? PetSkinError { throw error }
            throw PetSkinError.io(error.localizedDescription)
        }
        var pack: PetSkinPack
        do {
            pack = try JSONDecoder().decode(PetSkinPack.self, from: data)
        } catch let error as DecodingError {
            throw PetSkinError.invalid(describe(error))
        } catch {
            throw PetSkinError.invalid(error.localizedDescription)
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: manifest.path)
        let modified = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        pack.revision = "\(Int(modified))-\(data.count)"
        try validate(pack, root: url)
        return PetSkin(pack: pack, root: url, source: source)
    }

    /// 旧版 Cat Pet 目录（只有三张 PNG）自动包装成一个兼容包。
    private static func legacySkin() -> PetSkin? {
        let manager = FileManager.default
        let normal = legacyRoot.appendingPathComponent("pet.png")
        guard manager.fileExists(atPath: normal.path) else { return nil }
        let hasDone = manager.fileExists(atPath: legacyRoot.appendingPathComponent("pet-done.png").path)
        let hasSleep = manager.fileExists(atPath: legacyRoot.appendingPathComponent("pet-sleep.png").path)
        let doneAsset = hasDone ? "pet-done.png" : "pet.png"
        // 与原版 CSS 一致：有睡觉图时切横躺图 + sleep-breathe，否则原图做 snooze。
        let sleepPart = hasSleep ? """
            ,"sleep": {
              "parent": "wrap",
              "asset": "pet-sleep.png",
              "box": [192, 112.5],
              "anchor": [0.5, 0],
              "position": [60, 0],
              "z": 3,
              "hidden": true,
              "shadow": { "dy": 4, "blur": 6, "alpha": 0.28 }
            }
            """ : ""
        let sleepState = hasSleep
            ? #"{ "parts": { "body": { "hidden": true }, "sleep": { "hidden": false } }, "play": [ { "part": "sleep", "animation": "sleepBreathe" } ], "bubble": { "show": false } }"#
            : #"{ "parts": { "body": "pet.png" }, "play": [ { "part": "body", "animation": "snooze" } ], "bubble": { "show": false } }"#
        let json = """
        {
          "schema": 1,
          "id": "user.legacy",
          "name": "旧版自定义",
          "author": "Cat Pet",
          "version": "0",
          "stage": { "size": [240, 270], "contentBox": [120, 120], "contentBottom": 10 },
          "parts": {
            "wrap": { "box": [120, 120], "anchor": [0.5, 0], "position": [120, 10], "z": 2 },
            "body": {
              "parent": "wrap",
              "asset": "pet.png",
              "box": [120, 120],
              "anchor": [0.5, 0],
              "position": [60, 0],
              "z": 2,
              "shadow": { "dy": 4, "blur": 6, "alpha": 0.28 },
              "hover": { "brightness": 1.04, "shadow": { "dy": 6, "blur": 10, "alpha": 0.32 } }
            }
            \(sleepPart)
          },
          "animations": {
            "breathe": {
              "duration": 3.2, "easing": "ease-in-out", "repeat": "infinite",
              "tracks": [ { "property": "scale", "keys": [[0,1,1],[0.5,1.025,0.975],[1,1,1]] } ]
            },
            "tilt": {
              "duration": 1.4, "easing": "ease-in-out", "repeat": "infinite",
              "tracks": [ { "property": "rotate", "keys": [[0,-5],[0.5,5],[1,-5]] } ]
            },
            "sway": {
              "duration": 2.2, "easing": "ease-in-out", "repeat": "infinite", "delay": 1.8,
              "tracks": [ { "property": "rotate", "keys": [[0,-3],[0.5,3],[1,-3]] } ]
            },
            "sleepBreathe": {
              "duration": 3.6, "easing": "ease-in-out", "repeat": "infinite",
              "tracks": [ { "property": "scale", "keys": [[0,1,1],[0.45,1.012,1.045],[1,1,1]] } ]
            },
            "snooze": {
              "duration": 4, "easing": "ease-in-out", "repeat": "infinite",
              "tracks": [
                { "property": "rotate", "keys": [[0,-9],[0.5,-9],[1,-9]] },
                { "property": "translate", "keys": [[0,0,-4],[0.5,0,-4],[1,0,-4]] },
                { "property": "scale", "keys": [[0,1,0.97],[0.5,1.02,0.95],[1,1,0.97]] }
              ]
            },
            "shake": {
              "duration": 1.3, "easing": "ease-in-out", "repeat": "infinite",
              "tracks": [
                { "property": "translate", "keys": [[0,0,0],[0.05,-7,0],[0.1,7,0],[0.15,-6,0],[0.2,6,0],[0.25,-4,0],[0.3,3,0],[0.4,0,0],[1,0,0]] },
                { "property": "rotate", "keys": [[0,0],[0.05,-5],[0.1,5],[0.15,-4],[0.2,4],[0.25,-2],[0.3,1],[0.4,0],[1,0]] }
              ]
            },
            "hop": {
              "duration": 0.6, "easing": "ease-out", "repeat": 3,
              "tracks": [
                { "property": "translate", "keys": [[0,0,0],[0.15,0,0],[0.45,0,30],[0.75,0,0],[1,0,0]] },
                { "property": "scale", "keys": [[0,1,1],[0.15,1.08,0.9],[0.45,0.95,1.06],[0.75,1.06,0.92],[1,1,1]] }
              ]
            },
            "pokeHop": {
              "duration": 0.55, "easing": "ease-out", "repeat": 1,
              "tracks": [
                { "property": "translate", "keys": [[0,0,0],[0.15,0,0],[0.45,0,30],[0.75,0,0],[1,0,0]] },
                { "property": "scale", "keys": [[0,1,1],[0.15,1.08,0.9],[0.45,0.95,1.06],[0.75,1.06,0.92],[1,1,1]] }
              ]
            },
            "pulse": {
              "duration": 1.3, "easing": "ease-out", "repeat": "infinite",
              "tracks": [
                { "property": "scale", "keys": [[0,0.75],[1,1.35]] },
                { "property": "opacity", "keys": [[0,0.55],[1,0]] }
              ]
            }
          },
          "effects": {},
          "states": {
            "idle":   { "parts": { "body": "pet.png" }, "play": [ { "part": "body", "animation": "breathe" } ] },
            "busy":   { "parts": { "body": "pet.png" }, "play": [ { "part": "body", "animation": "tilt" } ] },
            "attention": {
              "parts": { "body": "pet.png" },
              "play": [ { "part": "body", "animation": "breathe" }, { "part": "wrap", "animation": "shake" } ],
              "ring": { "show": true, "animation": "pulse" }
            },
            "done":   {
              "parts": { "body": "\(doneAsset)" },
              "play": [ { "part": "wrap", "animation": "hop", "repeat": 3 }, { "part": "body", "animation": "sway" } ]
            },
            "sleep": \(sleepState)
          },
          "interaction": {
            "poke": { "play": "pokeHop", "target": "wrap" }
          }
        }
        """
        guard let data = json.data(using: .utf8),
              var pack = try? JSONDecoder().decode(PetSkinPack.self, from: data) else {
            return nil
        }
        pack.revision = "legacy-\(Int(Date().timeIntervalSince1970))"
        return PetSkin(pack: pack, root: legacyRoot, source: .legacy)
    }

    // MARK: - 校验

    static func validate(_ pack: PetSkinPack, root: URL) throws {
        var errors: [String] = []
        if pack.schema != 1 {
            errors.append("schema 必须为 1（当前 \(pack.schema)）")
        }
        if pack.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("id 不能为空")
        } else if pack.id.rangeOfCharacter(
            from: CharacterSet.alphanumerics
                .union(CharacterSet(charactersIn: "._-"))
                .inverted
        ) != nil {
            errors.append("id 只能包含字母、数字、点、下划线和短横线")
        }
        if pack.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("name 不能为空")
        }
        if pack.parts.isEmpty {
            errors.append("parts 不能为空")
        }
        if pack.stage.size.width <= 0 || pack.stage.size.height <= 0 {
            errors.append("stage.size 必须为正数")
        } else if pack.stage.size.width > 2000 || pack.stage.size.height > 2000 {
            errors.append("stage.size 不能超过 2000×2000")
        }
        if pack.stage.contentBox.width <= 0 || pack.stage.contentBox.height <= 0 {
            errors.append("stage.contentBox 必须为正数")
        }
        if pack.states["idle"] == nil {
            errors.append("缺少 idle 状态")
        }
        if pack.parts.count > 64 { errors.append("parts 超过 64 个") }
        if pack.animations.count > 128 { errors.append("animations 超过 128 个") }

        for (id, part) in pack.parts {
            if let asset = part.asset {
                validate(asset: asset, root: root, context: "parts.\(id)", errors: &errors)
            }
            if let box = part.box, box.width <= 0 || box.height <= 0 {
                errors.append("parts.\(id).box 必须为正数")
            }
            if let parent = part.parent {
                if pack.parts[parent] == nil {
                    errors.append("parts.\(id).parent 引用了不存在的 part \(parent)")
                } else {
                    var seen: Set<String> = [id]
                    var cursor: String? = parent
                    while let current = cursor {
                        if !seen.insert(current).inserted {
                            errors.append("parts.\(id).parent 形成了循环引用")
                            break
                        }
                        cursor = pack.parts[current]?.parent
                    }
                }
            }
        }

        for (id, animation) in pack.animations {
            if animation.duration < 0.05 || animation.duration > 120 {
                errors.append("animations.\(id).duration 必须在 0.05–120 秒之间")
            }
            if animation.tracks.isEmpty {
                errors.append("animations.\(id) 没有 tracks")
            }
            var properties = Set<String>()
            for track in animation.tracks {
                if !Self.animatableProperties.contains(track.property) {
                    errors.append("animations.\(id) 不支持的属性 \(track.property)")
                }
                if !properties.insert(track.property).inserted {
                    errors.append("animations.\(id) 的 \(track.property) 出现重复轨道")
                }
                if track.keys.count > 512 {
                    errors.append("animations.\(id) 关键帧过多")
                }
                var last = -1.0
                for key in track.keys {
                    if key.time < 0 || key.time > 1 || key.time < last {
                        errors.append("animations.\(id).\(track.property) 的关键帧时间必须递增且在 0–1")
                        break
                    }
                    last = key.time
                    if track.property == "contents" {
                        if let file = key.file {
                            validate(relativePath: file, root: root, context: "animations.\(id)", errors: &errors)
                        } else {
                            errors.append("animations.\(id).contents 的关键帧必须是文件名")
                        }
                    }
                }
            }
        }

        for (stateName, state) in pack.states {
            for play in (state.play ?? []) + (state.enter ?? []) {
                if pack.parts[play.part] == nil {
                    errors.append("states.\(stateName) 引用了不存在的 part \(play.part)")
                }
                if let animation = play.animation {
                    if pack.animations[animation] == nil {
                        errors.append("states.\(stateName) 引用了不存在的动画 \(animation)")
                    }
                }
                if let effect = play.effect, pack.effects[effect] == nil {
                    errors.append("states.\(stateName) 引用了不存在的特效 \(effect)")
                }
                if play.animation == nil && play.effect == nil {
                    errors.append("states.\(stateName) 的 play 项必须指定 animation 或 effect")
                }
            }
            for setName in ["play", "enter"] {
                let plays = setName == "play" ? (state.play ?? []) : (state.enter ?? [])
                var propertiesByPart: [String: Set<String>] = [:]
                for play in plays {
                    guard let name = play.animation, let spec = pack.animations[name] else { continue }
                    var properties = propertiesByPart[play.part] ?? []
                    for track in spec.tracks where !properties.insert(track.property).inserted {
                        errors.append("states.\(stateName).\(setName) 中 part \(play.part) 的属性 \(track.property) 被多个动画同时驱动")
                    }
                    propertiesByPart[play.part] = properties
                }
            }
            for (partID, override) in state.parts ?? [:] {
                if pack.parts[partID] == nil {
                    errors.append("states.\(stateName) 覆盖了不存在的 part \(partID)")
                }
                if let asset = override?.asset {
                    validate(asset: asset, root: root, context: "states.\(stateName).parts.\(partID)", errors: &errors)
                }
            }
        }

        for (id, effect) in pack.effects {
            if let sprite = effect.sprite {
                validate(asset: sprite, root: root, context: "effects.\(id)", errors: &errors)
            }
            if effect.instances.isEmpty {
                errors.append("effects.\(id) 没有 instances")
            }
            for instance in effect.instances {
                if let asset = instance.asset {
                    validate(asset: asset, root: root, context: "effects.\(id)", errors: &errors)
                }
            }
            if effect.animation == nil && effect.animationSpec == nil {
                errors.append("effects.\(id) 没有 animation 或 animationSpec")
            }
            if let animation = effect.animation, pack.animations[animation] == nil {
                errors.append("effects.\(id) 引用了不存在的动画 \(animation)")
            }
        }

        if let interaction = pack.interaction {
            let actions: [(String, InteractionAction?)] = [
                ("hoverEnter", interaction.hoverEnter),
                ("hoverExit", interaction.hoverExit),
                ("poke", interaction.poke),
                ("doubleClick", interaction.doubleClick),
                ("dragStart", interaction.dragStart),
                ("dragEnd", interaction.dragEnd),
                ("wake", interaction.wake),
                ("bubbleShow", interaction.bubbleShow),
                ("bubbleHide", interaction.bubbleHide)
            ]
            for (name, action) in actions {
                if let action {
                    if case .name(let animation) = action.play, pack.animations[animation] == nil {
                        errors.append("interaction.\(name) 引用了不存在的动画 \(animation)")
                    }
                    if let target = action.target, target != "bubble", pack.parts[target] == nil {
                        errors.append("interaction.\(name) 的目标 part \(target) 不存在")
                    }
                }
            }
            for (state, action) in interaction.stateEnter ?? [:] {
                if pack.states[state] == nil {
                    errors.append("interaction.stateEnter 引用了不存在的状态 \(state)")
                }
                if case .name(let animation) = action.play, pack.animations[animation] == nil {
                    errors.append("interaction.stateEnter.\(state) 引用了不存在的动画 \(animation)")
                }
            }
        }

        if let bubble = pack.ui?.bubble {
            if let image = bubble.image {
                validate(relativePath: image, root: root, context: "ui.bubble.image", errors: &errors)
            }
            if let tail = bubble.tail?.image {
                validate(relativePath: tail, root: root, context: "ui.bubble.tail", errors: &errors)
            }
        }

        if !errors.isEmpty {
            throw PetSkinError.invalid(errors.prefix(8).joined(separator: "；"))
        }
    }

    private static let animatableProperties: Set<String> = [
        "translate", "scale", "rotate", "opacity", "contents", "contentsRect"
    ]

    private static func validate(asset: AssetSpec, root: URL, context: String, errors: inout [String]) {
        for path in asset.referencedFiles {
            validate(relativePath: path, root: root, context: context, errors: &errors)
        }
        if case .sequence(let sequence) = asset, sequence.files.isEmpty {
            errors.append("\(context) 的 sequence.files 为空")
        }
        if case .sheet(let sheet) = asset, sheet.count <= 0 {
            errors.append("\(context) 的 sheet.count 必须大于 0")
        }
    }

    private static func validate(relativePath: String, root: URL, context: String, errors: inout [String]) {
        if relativePath.hasPrefix("/") || relativePath.contains("..") {
            errors.append("\(context) 的路径必须是包内相对路径：\(relativePath)")
            return
        }
        let url = root.appendingPathComponent(relativePath)
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        guard resolved.path.hasPrefix(base + "/") else {
            errors.append("\(context) 的路径越界：\(relativePath)")
            return
        }
        guard FileManager.default.fileExists(atPath: resolved.path) else {
            errors.append("\(context) 缺少文件：\(relativePath)")
            return
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: resolved.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        if size > 20 * 1024 * 1024 {
            errors.append("\(context) 文件过大：\(relativePath)")
        }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, let context):
            let path = (context.codingPath + [key]).map(\.stringValue).joined(separator: ".")
            return "缺少字段 \(path)"
        case .typeMismatch(let type, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return "\(path) 类型错误，期望 \(type)"
        case .valueNotFound(let type, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return "\(path) 缺少值，期望 \(type)"
        case .dataCorrupted(let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? context.debugDescription : "\(path)：\(context.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }
}

extension PetSkinPack {
    static let empty = PetSkinPack(
        schema: 1,
        id: "empty",
        name: "空皮肤",
        author: nil,
        version: nil,
        minAppVersion: nil,
        stage: StageSpec(
            size: SkinSize(240, 270),
            contentBox: SkinSize(120, 120),
            contentBottom: 10,
            background: nil
        ),
        parts: [:],
        animations: [:],
        effects: [:],
        states: [:],
        interaction: nil,
        ui: nil
    )
}
