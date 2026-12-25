import SwiftUI
import YieldCore

/// 一条提示的样子：图标、主文、副文，等放行时多一个按钮。
public struct Capsule: View {
    let banner: Banner
    let release: () -> Void

    public init(_ banner: Banner, release: @escaping () -> Void = {}) {
        self.banner = banner
        self.release = release
    }

    public var body: some View {
        let look = Look(banner)
        HStack(spacing: look.small ? 6 : 9) {
            mark(look)
            Text(look.main).fontWeight(.semibold).foregroundStyle(.white)
            if let more = look.more {
                Text(more).foregroundStyle(Color(hex: 0xb6bac3)).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: 260).fixedSize(horizontal: true, vertical: false)
            }
            if let tail = look.tail { Text(tail).foregroundStyle(Color(hex: 0xb6bac3)) }
            if case .ask = banner {
                Button(action: release) {
                    Text("放行").fontWeight(.semibold).foregroundStyle(Color(hex: 0x2a1400))
                        .padding(.horizontal, 12).frame(height: 24)
                        .background(Color(hex: 0xe8791a), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: look.small ? 12 : 13))
        .monospacedDigit()
        .lineLimit(1)
        .padding(.leading, look.small ? 8 : 11)
        .padding(.trailing, look.asks ? 6 : look.small ? 10 : 15)
        .frame(height: look.small ? 26 : 36)
        .background(Color(hex: 0x16171a).opacity(0.95), in: .capsule)
        .overlay(SwiftUI.Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 9, y: 6)
        .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 30)
        .fixedSize()
    }

    @ViewBuilder private func mark(_ look: Look) -> some View {
        if case let .counting(_, left, of) = banner {
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
                Circle().trim(from: 0, to: Double(left) / Double(of))
                    .stroke(look.color, style: .init(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(left)").fontWeight(.bold).foregroundStyle(.white)
            }
            .frame(width: 24, height: 24)
        } else {
            Image(systemName: look.icon)
                .font(.system(size: look.small ? 9 : 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: look.small ? 16 : 22, height: look.small ? 16 : 22)
                .background(look.color, in: .circle)
        }
    }
}

struct Look {
    var icon = "", main = "", more: String?, tail: String?, color = Color(hex: 0x3b6ef5), small = false, asks = false

    init(_ banner: Banner) {
        switch banner {
        case let .ask(count, seconds, round):
            (icon, main, more) = ("ticket.fill", "\(count) 件要占电脑，约 \(span(seconds))", round == .last ? "先不弹了，想让它做就说“放行”" : "期间不自动锁屏")
            (color, asks) = (Color(hex: 0xe8791a), true)
        case let .released(wait):
            (icon, main, color) = ("checkmark", "好，停手 \(span(wait))后开始", Color(hex: 0x8a8f98))
        case let .counting(uses, _, _):
            (main, more) = ("即将占\(uses)", "动一下就取消")
        case let .busy(uses, title, about):
            let ask = uses == "鼠标" ? "别点" : uses == "键盘" ? "别打字" : "先别用"
            (main, more, tail) = ("占\(uses)，\(ask)", title, "约 \(span(about))")
        case let .mini(uses, left):
            (icon, main, small) = (Look.icon(uses), left < 60 ? "\(Int(left.rounded(.up))) 秒" : span(left), true)
        case let .late(uses):
            (icon, main, small) = (Look.icon(uses), "比预计久", true)
        case let .sharing(uses, title):
            (icon, main, more) = ("display", "你照常用", "占\(uses) · \(title)")
        case let .yielded(left):
            (icon, main, color) = ("arrow.uturn.backward", "已让给你", Color(hex: 0x8a8f98))
            more = left > 0 ? "还剩 \(left) 件" : nil
        case .finished:
            (icon, main, color) = ("checkmark", "做完了，放心用", Color(hex: 0x2f9e5b))
        }
        if case let .busy(uses, _, _) = banner { icon = uses == "键盘" ? "keyboard.fill" : uses == "鼠标" ? "cursorarrow" : "desktopcomputer" }
    }

    static func icon(_ uses: [Resource]) -> String {
        uses == [.keyboard] ? "keyboard.fill" : uses == [.mouse] ? "cursorarrow" : "desktopcomputer"
    }
}

/// 不到一分钟说秒，否则按分钟往上取。
func span(_ seconds: Double) -> String {
    seconds < 60 ? "\(Int(seconds.rounded(.up))) 秒" : "\(Int((seconds / 60).rounded(.up))) 分钟"
}

extension Color {
    init(hex: Int) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
