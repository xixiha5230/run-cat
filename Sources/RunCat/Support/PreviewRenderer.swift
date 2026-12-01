import AppKit
import SwiftUI

/// 供开发期离屏渲染界面 / 猫猫帧，方便在没有截图权限时做视觉校验。
@MainActor
enum PreviewRenderer {
    static func runFromCommandLine() -> Int32? {
        let arguments = CommandLine.arguments

        if let index = arguments.firstIndex(of: "--render-popover"), index + 1 < arguments.count {
            return renderPopover(to: arguments[index + 1], scheme: .dark) ? 0 : 1
        }
        if let index = arguments.firstIndex(of: "--render-popover-light"), index + 1 < arguments.count {
            return renderPopover(to: arguments[index + 1], scheme: .light) ? 0 : 1
        }
        if let index = arguments.firstIndex(of: "--render-cat"), index + 1 < arguments.count {
            let styleName = arguments.count > index + 2 ? arguments[index + 2] : "classic"
            let style = CatStyle(storedValue: styleName) ?? .classic
            return renderCatSheet(to: arguments[index + 1], style: style) ? 0 : 1
        }
        if let index = arguments.firstIndex(of: "--render-icon"), index + 1 < arguments.count {
            return renderIcon(to: arguments[index + 1]) ? 0 : 1
        }
        if arguments.contains("--stats") {
            dumpStats()
            return 0
        }
        if let index = arguments.firstIndex(of: "--render-menu"), index + 1 < arguments.count {
            return renderMenuSheet(to: arguments[index + 1]) ? 0 : 1
        }
        return nil
    }

    // MARK: - Popover

    static func renderPopover(to path: String, scheme: ColorScheme) -> Bool {
        let view = PopoverPreview(snapshot: .preview, scheme: scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage else {
            FileHandle.standardError.write(Data("ImageRenderer failed\n".utf8))
            return false
        }
        return writePNG(image, to: path)
    }

    // MARK: - Cat frames

    static func renderCatSheet(to path: String, style: CatStyle) -> Bool {
        let cell = CGSize(width: 180, height: 145)
        let columns = 8
        let size = CGSize(width: cell.width * CGFloat(columns), height: cell.height * 2)

        guard let rep = bitmap(size: size, scale: 2, draw: { context, pixelSize in
            let full = CGRect(origin: .zero, size: pixelSize)
            NSColor.white.setFill()
            full.fill()

            let darkBand = CGRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height / 2)
            NSColor(calibratedRed: 0.11, green: 0.115, blue: 0.15, alpha: 1).setFill()
            darkBand.fill()

            let frames = CatRenderer.images(
                style: style,
                height: 100,
                frames: columns,
                color: .black,
                template: false
            )
            let whiteFrames = CatRenderer.images(
                style: style,
                height: 100,
                frames: columns,
                color: .white,
                template: false
            )

            for (index, image) in frames.enumerated() {
                let x = CGFloat(index) * cell.width + (cell.width - image.size.width) / 2
                // 上排：白底黑猫
                image.draw(in: NSRect(x: x, y: cell.height + 18, width: image.size.width, height: image.size.height))
            }
            for (index, image) in whiteFrames.enumerated() {
                let x = CGFloat(index) * cell.width + (cell.width - image.size.width) / 2
                // 下排：深底白猫
                image.draw(in: NSRect(x: x, y: 18, width: image.size.width, height: image.size.height))
            }

            let label = "\(style.rawValue) · \(columns) frames · 18pt preview"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            label.draw(at: NSPoint(x: 12, y: pixelSize.height - 22), withAttributes: attributes)
            _ = context
        }) else { return false }

        return writePNG(rep, to: path)
    }

    // MARK: - App icon

    /// 18pt 菜单栏尺寸的逐帧放大图，用来判断小尺寸下动作是否明显。
    static func renderMenuSheet(to path: String) -> Bool {
        let frames = CatRenderer.images(style: .classic, height: 18, frames: 8)
        let scale: CGFloat = 6
        let cell = CGSize(width: 24 * scale + 16, height: 20 * scale + 24)
        let size = CGSize(width: cell.width * 4, height: cell.height * 2)

        guard let rep = bitmap(size: size, scale: 2, draw: { _, pixelSize in
            NSColor.white.setFill()
            CGRect(origin: .zero, size: pixelSize).fill()
            let dark = CGRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height / 2)
            NSColor(calibratedRed: 0.106, green: 0.11, blue: 0.145, alpha: 1).setFill()
            dark.fill()

            for (index, image) in frames.enumerated() {
                let column = index % 4
                let row = index / 4
                let x = CGFloat(column) * cell.width + 8
                let y = CGFloat(1 - row) * cell.height + 12
                NSGraphicsContext.current?.imageInterpolation = .none
                image.draw(
                    in: NSRect(
                        x: x,
                        y: y,
                        width: image.size.width * scale,
                        height: image.size.height * scale
                    ),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1
                )
            }
        }) else { return false }

        return writePNG(rep, to: path)
    }

    static func dumpStats() {
        let cpuSampler = CPUSampler()
        _ = cpuSampler.sample()
        Thread.sleep(forTimeInterval: 1.0)

        let cpu = cpuSampler.sample() ?? CPUUsage()
        let memory = MemoryReader.read()
        let storage = StorageReader.read()
        let battery = BatteryReader.read()
        let networkSampler = NetworkSampler()
        _ = networkSampler.sample()
        Thread.sleep(forTimeInterval: 0.8)
        let network = networkSampler.sample()

        print("CPU      \(PercentFormat.string(cpu.total))  系统 \(PercentFormat.string(cpu.system)) / 用户 \(PercentFormat.string(cpu.user)) / 空闲 \(PercentFormat.string(cpu.idle))")
        print("内存     \(PercentFormat.string(memory.usedFraction * 100))  App \(ByteFormat.gb(memory.app)) / 联动 \(ByteFormat.gb(memory.wired)) / 压缩 \(ByteFormat.gb(memory.compressed)) / 压力 \(PercentFormat.string(memory.pressureFraction * 100))")
        print("储存     \(PercentFormat.string(storage.usedFraction * 100))  \(ByteFormat.gb(storage.used)) / \(ByteFormat.gb(storage.total))")
        if battery.isPresent {
            print("电池     \(PercentFormat.string(battery.percentage))  电源 \(battery.powerSource) / 最大容量 \(battery.health.map { PercentFormat.string($0) } ?? "—") / 循环 \(battery.cycleCount.map(String.init) ?? "—") / 温度 \(battery.temperatureC.map { String(format: "%.1f°C", $0) } ?? "—")")
        } else {
            print("电池     未检测到")
        }
        print("网络     \(network.displayName)  \(network.interfaceName)  \(network.localIP)  上传 \(ByteFormat.rate(network.uploadPerSecond)) / 下载 \(ByteFormat.rate(network.downloadPerSecond))")
    }

    static func renderIcon(to path: String) -> Bool {
        let side: CGFloat = 1024
        guard let rep = bitmap(size: CGSize(width: side, height: side), scale: 1, draw: { _, pixelSize in
            let rect = NSRect(x: 44, y: 44, width: pixelSize.width - 88, height: pixelSize.height - 88)
            let path = NSBezierPath(roundedRect: rect, xRadius: 226, yRadius: 226)
            let gradient = NSGradient(colors: [
                NSColor(calibratedRed: 0.30, green: 0.62, blue: 1.0, alpha: 1),
                NSColor(calibratedRed: 0.02, green: 0.29, blue: 0.86, alpha: 1)
            ])
            gradient?.draw(in: path, angle: -90)

            let cat = CatRenderer.image(
                style: .classic,
                frame: 3,
                frameCount: 8,
                height: 520,
                color: .white,
                template: false
            )
            let target = NSRect(
                x: (pixelSize.width - cat.size.width) / 2,
                y: 250,
                width: cat.size.width,
                height: cat.size.height
            )
            cat.draw(in: target)
        }) else { return false }

        return writePNG(rep, to: path)
    }

    // MARK: - Helpers

    private static func bitmap(
        size: CGSize,
        scale: CGFloat,
        draw: (CGContext, CGSize) -> Void
    ) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            // NSGraphicsContext(bitmapImageRep:) 已根据 rep.size 完成缩放
            draw(context.cgContext, size)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private static func writePNG(_ image: NSImage, to path: String) -> Bool {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else {
            return false
        }
        return writePNG(rep, to: path)
    }

    private static func writePNG(_ rep: NSBitmapImageRep, to path: String) -> Bool {
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            return true
        } catch {
            FileHandle.standardError.write(Data("write failed: \(error)\n".utf8))
            return false
        }
    }
}
