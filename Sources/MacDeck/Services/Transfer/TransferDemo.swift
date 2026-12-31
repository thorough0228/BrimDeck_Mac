import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum TransferDemo {
    static func clips(now: Date) -> [ClipRecord] {
        var values: [ClipPayload] = [
            .text("周五 14:30 · 和设计组核对新版交互"),
            .text("let accent = Color.mint"),
            .text("#61E6BD"),
            .text("https://example.com/design/notes"),
            .text("设计交付清单\n对齐图标尺寸\n复核按钮文案\n导出深色和浅色预览"),
            .text("上海 · 徐汇滨江 · 5 号入口")
        ]
        if let image = thumbnail() { values.insert(.png(image), at: 1) }
        return values.enumerated().map { index, value in
            ClipRecord(id: UUID(), payload: value, createdAt: now.addingTimeInterval(-Double(30 + 90 * index)),
                       favorite: index == 0 || index == 2, preview: TransferPolicy.preview(value) ?? "")
        }
    }

    static func files() -> [ShelfEntry] {
        let examples = [("设计预览.png", false, true), ("设计素材", true, true),
                        ("会议纪要.pdf", false, true), ("旧版草图.sketch", false, false),
                        ("产品说明.md", false, true)]
        return examples.map { name, folder, valid in
            ShelfEntry(id: UUID(), url: URL(fileURLWithPath: "/MacDeck-Demo/" + name, isDirectory: folder),
                       isDirectory: folder, available: valid)
        }
    }

    // A small geometric sample, created in memory. No assets or file lookups.
    static func thumbnail() -> Data? {
        guard let context = CGContext(data: nil, width: 160, height: 100, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(red: 0.20, green: 0.27, blue: 0.54, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
        context.setFillColor(red: 1, green: 0.77, blue: 0.48, alpha: 1)
        context.fillEllipse(in: CGRect(x: 91, y: 43, width: 42, height: 42))
        context.setFillColor(red: 0.34, green: 0.83, blue: 0.75, alpha: 1)
        context.fillEllipse(in: CGRect(x: -48, y: -58, width: 172, height: 122))
        context.setFillColor(red: 0.10, green: 0.56, blue: 0.55, alpha: 1)
        context.fillEllipse(in: CGRect(x: 36, y: -71, width: 200, height: 115))
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(output, image, nil)
        return CGImageDestinationFinalize(output) ? data as Data : nil
    }
}
