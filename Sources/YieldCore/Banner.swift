/// 屏幕上此刻该显示什么。画面只照它画，不自己判断。
public enum Banner: Equatable, Sendable {
    /// 第一次问、补问、最后一次补问
    public enum Round: Sendable { case first, again, last }

    case ask(count: Int, seconds: Double, round: Round)
    case released(wait: Double)
    case counting(uses: String, left: Int, of: Int)
    case busy(uses: String, title: String, about: Double)
    case mini(uses: [Resource], left: Double)
    case late(uses: [Resource])
    case sharing(uses: String, title: String)
    case yielded(left: Int)
    case finished
}
