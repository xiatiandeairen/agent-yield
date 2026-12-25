import AppKit
import SwiftUI
import Testing
import YieldCore
@testable import YieldUI

/// 把每种提示画成图片，供人判断样子；设了 AY_SHOTS 才写文件。
@MainActor @Test("U9 每种提示都画得出来")
func draws() throws {
    let all: [(String, Banner)] = [
        ("1-等你放行", .ask(count: 2, seconds: 180, round: .first)),
        ("1b-最后一次补弹", .ask(count: 2, seconds: 180, round: .last)),
        ("2-点了放行", .released(wait: 30)),
        ("3-马上要占", .counting(uses: "鼠标", left: 4, of: 6)),
        ("4-占用要让开", .busy(uses: "鼠标", title: "访达 拖文件", about: 40)),
        ("5-缩成小条", .mini(uses: [.mouse], left: 37)),
        ("6-超过预估", .late(uses: [.keyboard])),
        ("7-你照常用", .sharing(uses: "画面", title: "访达 截图")),
        ("8-让给你了", .yielded(left: 1)),
        ("9-全部做完", .finished),
        ("10-标题很长", .busy(uses: "键盘、鼠标", title: String(repeating: "很长的标题", count: 20), about: 400)),
    ]
    for (name, banner) in all {
        let renderer = ImageRenderer(content: Capsule(banner))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width > 100 && image.width < 1512)
        if let dir = ProcessInfo.processInfo.environment["AY_SHOTS"] {
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
