/// 占用的是什么。要用户让开的，用户一碰就收回；其余用户能照常用。
public enum Resource: String, Codable, CaseIterable, Sendable {
    case keyboard, mouse, all, screen, clipboard

    public var needsUserAway: Bool { self == .keyboard || self == .mouse || self == .all }

    public var name: String {
        switch self {
        case .keyboard: "键盘"
        case .mouse: "鼠标"
        case .all: "整台电脑"
        case .screen: "画面"
        case .clipboard: "剪贴板"
        }
    }
}

public struct Ticket: Sendable {
    public enum State: Sendable, Equatable {
        /// 有一条 take 命令在等
        case waiting
        /// 叫到号，归它用
        case held
        /// 已收回，等 agent 还票或重排；这时不叫下一张
        case reclaiming
        /// agent 没来排，号保留
        case parked
    }

    public let id: Int
    public let uses: [Resource]
    public let about: Double
    public let title: String
    /// 所在会话的进程号，0 表示认不出
    public internal(set) var owner: Int32
    public internal(set) var state = State.waiting
    public internal(set) var released = false
    public internal(set) var calledAt = 0.0
    public internal(set) var lookedAt = 0.0
    public internal(set) var reclaimedAt = 0.0
    /// 为什么被收回
    public internal(set) var why: String?

    public var needsUserAway: Bool { uses.contains(where: \.needsUserAway) }
    public var usesName: String { uses.map(\.name).joined(separator: "、") }
}
