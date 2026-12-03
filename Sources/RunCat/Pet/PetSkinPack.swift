import AppKit
import Foundation

/// 桌宠皮肤包的数据模型。所有字段都是纯声明式数据，运行时不认识任何具体角色。
struct PetSkin: Identifiable, Equatable {
    enum Source: String {
        case builtin
        case user
        case legacy
    }

    let pack: PetSkinPack
    let root: URL
    let source: Source

    var id: String { pack.id }
    var name: String { pack.name }
    var author: String? { pack.author }
    var version: String? { pack.version }

    static func == (lhs: PetSkin, rhs: PetSkin) -> Bool {
        lhs.pack.id == rhs.pack.id
            && lhs.root.path == rhs.root.path
            && lhs.pack.revision == rhs.pack.revision
    }
}

struct PetSkinPack: Decodable {
    let schema: Int
    let id: String
    let name: String
    let author: String?
    let version: String?
    let minAppVersion: String?
    let stage: StageSpec
    let parts: [String: PartSpec]
    let animations: [String: AnimationSpec]
    let effects: [String: EffectSpec]
    let states: [String: StateSpec]
    let interaction: InteractionSpec?
    let ui: UISpec?

    /// 由加载器填写，不参与 JSON 解码；用于热重载时判断内容是否变化。
    var revision: String = ""

    enum CodingKeys: String, CodingKey {
        case schema, id, name, author, version, minAppVersion
        case stage, parts, animations, effects, states, interaction, ui
    }
}

// MARK: - 基础类型

struct SkinPoint: Decodable {
    var x: CGFloat
    var y: CGFloat

    init(_ x: CGFloat, _ y: CGFloat) {
        self.x = x
        self.y = y
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        x = CGFloat(try container.decode(Double.self))
        y = CGFloat(try container.decode(Double.self))
    }

    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

struct SkinSize: Decodable {
    var width: CGFloat
    var height: CGFloat

    init(_ width: CGFloat, _ height: CGFloat) {
        self.width = width
        self.height = height
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        width = CGFloat(try container.decode(Double.self))
        height = CGFloat(try container.decode(Double.self))
    }

    var cgSize: CGSize { CGSize(width: width, height: height) }
}

struct SkinColor: Decodable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat

    static let clear = SkinColor(red: 0, green: 0, blue: 0, alpha: 0)

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value == "transparent" {
            self = .clear
            return
        }
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6 || value.count == 8,
              let number = UInt64(value, radix: 16) else {
            return nil
        }
        if value.count == 6 {
            red = CGFloat((number >> 16) & 0xFF) / 255
            green = CGFloat((number >> 8) & 0xFF) / 255
            blue = CGFloat(number & 0xFF) / 255
            alpha = 1
        } else {
            red = CGFloat((number >> 24) & 0xFF) / 255
            green = CGFloat((number >> 16) & 0xFF) / 255
            blue = CGFloat((number >> 8) & 0xFF) / 255
            alpha = CGFloat(number & 0xFF) / 255
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let color = SkinColor(hex: raw) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "无效颜色：\(raw)"
            ))
        }
        self = color
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

// MARK: - stage

struct StageSpec: Decodable {
    var size: SkinSize
    var contentBox: SkinSize
    var contentBottom: CGFloat
    var background: SkinColor?

    init(size: SkinSize, contentBox: SkinSize, contentBottom: CGFloat, background: SkinColor? = nil) {
        self.size = size
        self.contentBox = contentBox
        self.contentBottom = contentBottom
        self.background = background
    }

    enum CodingKeys: String, CodingKey {
        case size, contentBox, contentBottom, background
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        size = try container.decodeIfPresent(SkinSize.self, forKey: .size) ?? SkinSize(240, 270)
        contentBox = try container.decodeIfPresent(SkinSize.self, forKey: .contentBox) ?? SkinSize(120, 120)
        contentBottom = try container.decodeIfPresent(CGFloat.self, forKey: .contentBottom) ?? 10
        background = try container.decodeIfPresent(SkinColor.self, forKey: .background)
    }
}

// MARK: - 素材

struct SequenceSpec: Decodable {
    var files: [String]
    var fps: Double?
    var loop: Bool?
}

struct SheetSpec: Decodable {
    var file: String
    var frameSize: SkinSize
    var count: Int
    var direction: String?
    var fps: Double?
    var loop: Bool?
}

enum AssetSpec: Decodable {
    case image(String)
    case sequence(SequenceSpec)
    case sheet(SheetSpec)

    enum CodingKeys: String, CodingKey {
        case sequence, sheet
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let path = try? single.decode(String.self) {
            self = .image(path)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let sequence = try container.decodeIfPresent(SequenceSpec.self, forKey: .sequence) {
            self = .sequence(sequence)
        } else if let sheet = try container.decodeIfPresent(SheetSpec.self, forKey: .sheet) {
            self = .sheet(sheet)
        } else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "asset 必须是文件路径、sequence 或 sheet"
            ))
        }
    }

    var referencedFiles: [String] {
        switch self {
        case .image(let path): return [path]
        case .sequence(let spec): return spec.files
        case .sheet(let spec): return [spec.file]
        }
    }
}

struct ShadowSpec: Decodable {
    var dy: CGFloat?
    var blur: CGFloat?
    var alpha: CGFloat?
}

struct HoverSpec: Decodable {
    var brightness: CGFloat?
    var shadow: ShadowSpec?
    var scale: CGFloat?
}

// MARK: - parts

struct PartSpec: Decodable {
    /// 父 part：子图层挂在父图层里，父图层的变换会叠加到子图层上（等价 CSS 嵌套元素）。
    var parent: String?
    var asset: AssetSpec?
    var box: SkinSize?
    var anchor: SkinPoint?
    var position: SkinPoint?
    var z: Double?
    var opacity: Double?
    var hidden: Bool?
    var shadow: ShadowSpec?
    var blend: String?
    var hover: HoverSpec?
    var rasterize: Bool?
}

// MARK: - 动画

enum RepeatSpec: Decodable {
    case infinite
    case count(Int)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let raw = try? container.decode(String.self), raw == "infinite" {
            self = .infinite
        } else {
            self = .count(max(try container.decode(Int.self), 0))
        }
    }

    var caValue: Float {
        switch self {
        case .infinite: return .infinity
        case .count(let value): return Float(value)
        }
    }
}

struct TrackKey: Decodable {
    var time: Double
    var numbers: [Double]
    var file: String?

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        time = try container.decode(Double.self)
        if let path = try? container.decode(String.self) {
            numbers = []
            file = path
        } else {
            var values: [Double] = []
            while !container.isAtEnd {
                values.append(try container.decode(Double.self))
            }
            numbers = values
            file = nil
        }
    }
}

struct TrackSpec: Decodable {
    var property: String
    var unit: String?
    var keys: [TrackKey]
}

struct AnimationSpec: Decodable {
    var duration: Double
    var easing: String?
    var delay: Double?
    var repeatCount: RepeatSpec?
    var autoreverse: Bool?
    var fillMode: String?
    var tracks: [TrackSpec]
    var keyframeEasing: [String]?

    enum CodingKeys: String, CodingKey {
        case duration, easing, delay, autoreverse, fillMode, tracks, keyframeEasing
        case repeatCount = "repeat"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        duration = try container.decodeIfPresent(Double.self, forKey: .duration) ?? 1
        easing = try container.decodeIfPresent(String.self, forKey: .easing)
        delay = try container.decodeIfPresent(Double.self, forKey: .delay)
        repeatCount = try container.decodeIfPresent(RepeatSpec.self, forKey: .repeatCount)
        autoreverse = try container.decodeIfPresent(Bool.self, forKey: .autoreverse)
        fillMode = try container.decodeIfPresent(String.self, forKey: .fillMode)
        tracks = try container.decodeIfPresent([TrackSpec].self, forKey: .tracks) ?? []
        keyframeEasing = try container.decodeIfPresent([String].self, forKey: .keyframeEasing)
    }
}

// MARK: - 状态

struct StatePartOverride: Decodable {
    var asset: AssetSpec?
    var hidden: Bool?
    var scale: SkinPoint?
    var opacity: Double?
    var position: SkinPoint?
    var box: SkinSize?
    var anchor: SkinPoint?

    init(from decoder: Decoder) throws {
        if let container = try? decoder.singleValueContainer(),
           let path = try? container.decode(String.self) {
            asset = .image(path)
            return
        }
        // 允许直接写 `{ "sequence": ... }` / `{ "sheet": ... }`
        if let assetSpec = try? AssetSpec(from: decoder) {
            asset = assetSpec
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        asset = try container.decodeIfPresent(AssetSpec.self, forKey: .asset)
        hidden = try container.decodeIfPresent(Bool.self, forKey: .hidden)
        scale = try container.decodeIfPresent(SkinPoint.self, forKey: .scale)
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity)
        position = try container.decodeIfPresent(SkinPoint.self, forKey: .position)
        box = try container.decodeIfPresent(SkinSize.self, forKey: .box)
        anchor = try container.decodeIfPresent(SkinPoint.self, forKey: .anchor)
    }

    enum CodingKeys: String, CodingKey {
        case asset, hidden, scale, opacity, position, box, anchor
    }
}

struct PlaySpec: Decodable {
    var part: String
    var animation: String?
    var effect: String?
    var delay: Double?
    var repeatCount: RepeatSpec?
    var speed: Double?

    enum CodingKeys: String, CodingKey {
        case part, animation, effect, delay, speed
        case repeatCount = "repeat"
    }
}

struct BubbleStateSpec: Decodable {
    var show: Bool?
}

struct BadgeStateSpec: Decodable {
    var show: Bool?
    var kind: String?
    var animation: String?
}

struct RingStateSpec: Decodable {
    var show: Bool?
    var animation: String?
}

struct TransitionSpec: Decodable {
    var duration: Double?
    var style: String?
}

struct StateSpec: Decodable {
    var parts: [String: StatePartOverride?]?
    var hide: [String]?
    var play: [PlaySpec]?
    var enter: [PlaySpec]?
    var bubble: BubbleStateSpec?
    var badge: BadgeStateSpec?
    var ring: RingStateSpec?
    var transition: TransitionSpec?
}

// MARK: - 特效

struct EffectInstanceSpec: Decodable {
    var asset: AssetSpec?
    var box: SkinSize?
    var position: SkinPoint?
    var anchor: SkinPoint?
    var delay: Double?
    var scale: Double?
    var opacity: Double?
}

struct EffectSpec: Decodable {
    var sprite: AssetSpec?
    var box: SkinSize?
    var instances: [EffectInstanceSpec]
    var animation: String?
    var animationSpec: AnimationSpec?
    var loop: Bool?
    var z: Double?
    var anchor: SkinPoint?

    enum CodingKeys: String, CodingKey {
        case sprite, box, instances, animation, loop, z, anchor
        case animationSpec = "animationSpec"
    }
}

// MARK: - 交互

enum AnimationRef: Decodable {
    case name(String)
    case inline(AnimationSpec)

    init(from decoder: Decoder) throws {
        if let container = try? decoder.singleValueContainer(),
           let name = try? container.decode(String.self) {
            self = .name(name)
            return
        }
        self = .inline(try AnimationSpec(from: decoder))
    }
}

struct InteractionAction: Decodable {
    var play: AnimationRef
    var target: String?
    var cooldown: Double?
    var interrupt: String?
    var then: String?
    var duration: Double?
}

struct InteractionSpec: Decodable {
    var hoverEnter: InteractionAction?
    var hoverExit: InteractionAction?
    var poke: InteractionAction?
    var doubleClick: InteractionAction?
    var dragStart: InteractionAction?
    var dragEnd: InteractionAction?
    var wake: InteractionAction?
    var bubbleShow: InteractionAction?
    var bubbleHide: InteractionAction?
    var stateEnter: [String: InteractionAction]?
}

// MARK: - UI

struct BubbleTextSpec: Decodable {
    var size: CGFloat?
    var weight: String?
    var color: SkinColor?
}

struct BubbleDotsSpec: Decodable {
    var interval: Double?
    var count: Int?
}

struct BubblePerStateSpec: Decodable {
    var fill: SkinColor?
    var border: SkinColor?
    var radius: CGFloat?
    var textColor: SkinColor?
    var textSize: CGFloat?
    var weight: String?
    var padding: [CGFloat]?
}

struct BubbleTailSpec: Decodable {
    var enabled: Bool?
    var image: String?
    var size: CGFloat?
}

struct BubbleUISpec: Decodable {
    var enabled: Bool?
    var anchor: SkinPoint?
    var gap: CGFloat?
    var maxWidth: CGFloat?
    var fill: SkinColor?
    var border: SkinColor?
    var radius: CGFloat?
    var image: String?
    var slice: [CGFloat]?
    var tail: BubbleTailSpec?
    var shadow: ShadowSpec?
    var padding: [CGFloat]?
    var text: BubbleTextSpec?
    var sub: BubbleTextSpec?
    var dots: BubbleDotsSpec?
    var enter: String?
    var exit: String?
    var perState: [String: BubblePerStateSpec]?
}

struct BadgeUISpec: Decodable {
    var enabled: Bool?
    var size: CGFloat?
    var image: String?
    var fill: [String: SkinColor]?
    var symbol: [String: String]?
    var textColor: SkinColor?
    var enter: String?
    var exit: String?
    var inset: SkinPoint?
}

struct RingUISpec: Decodable {
    var enabled: Bool?
    var image: String?
    var box: SkinSize?
    var color: SkinColor?
    var lineWidth: CGFloat?
    var animation: String?
}

struct ShadowUISpec: Decodable {
    var enabled: Bool?
    var widthFactor: CGFloat?
    var sleepWidthFactor: CGFloat?
    var height: CGFloat?
    var bottom: CGFloat?
    var opacity: CGFloat?
}

struct UISpec: Decodable {
    var bubble: BubbleUISpec?
    var badge: BadgeUISpec?
    var ring: RingUISpec?
    var shadow: ShadowUISpec?
}
