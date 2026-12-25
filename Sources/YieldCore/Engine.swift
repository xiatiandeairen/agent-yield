/// 键鼠事件的来源进程号是 0 才来自硬件；程序模拟的带着发送者的进程号。
public func isHuman(sourcePID: Int64) -> Bool { sourcePID == 0 }

public struct Rules: Sendable {
    /// 停手多久才开始；被取消或打断一次就换下一个，最后一个封顶
    public var waits = [30.0, 60, 180]
    public var countdown = 6.0
    /// 多久没来看票就当 agent 不在了
    public var silence = 120.0
    /// 点完放行后多久之内的动静不算用户回来（挪开鼠标）
    public var grace = 3.0
    public var asking = 5.0
    /// 放行提示错过后，隔多久各补一次；都没理就当现在不想放行
    public var reasks = [30.0, 60, 180]
    /// 多久之内碰过键鼠算人在
    public var present = 10.0
    /// 离开多久算走开过，回来时补弹放行提示
    public var away = 300.0
    /// 让出去的票多久没人来接着排就忘掉
    public var forget = 3600.0

    public init() {}
}

/// 排队、放行和让出的全部规则。时间都由外面传入，自己不看钟、不碰系统。
public final class Engine {
    public enum Answer: Equatable, Sendable { case called, skipped, refused(String) }
    public enum Done: Sendable { case returned, stopped, skipped, unknown }

    public let rules: Rules
    public private(set) var tickets: [Ticket] = []
    public private(set) var lastID: Int

    /// 放行还开着：新来的票直接算放行，直到队伍空了或用户回来过
    private var open = false
    private var locked = false
    private var lastTouch: Double
    /// 到这一刻为止听不到打字，停手从这里算起
    private var deafUntil = -Double.infinity
    /// 刚收回放行：原来的票重排时不追着问
    private var hushed = false
    /// 上次碰键鼠之后机器睡了多久
    private var slept = 0.0
    private var releasedAt = -Double.infinity
    private var lastCall = -Double.infinity
    private var setbacks = 0
    private var countingSince: Double?
    private var asksLater = false
    /// 已经补问了几次，下次什么时候补
    private var reasked = 0
    private var nextAsk: Double?
    /// 有时限的提示；until 为空表示等用户回来
    private var notice: (banner: Banner, until: Double?)?
    private var answers: [(Int, Answer)] = []

    /// idle：启动时用户已经多久没碰键鼠
    public init(rules: Rules = Rules(), lastID: Int = 0, idle: Double = 0, now: Double) {
        self.rules = rules
        self.lastID = lastID
        lastTouch = now - idle
    }

    // MARK: 看

    public var isEmpty: Bool { tickets.isEmpty }
    public func ticket(_ id: Int) -> Ticket? { tickets.first { $0.id == id } }
    /// 正在占的，或收回了但 agent 还没确认停手的
    public var active: Ticket? { tickets.first { $0.state == .held || $0.state == .reclaiming } }
    public var keepsAwake: Bool {
        if case .ask = notice?.banner, !locked { return true }
        return !locked && tickets.contains { $0.released && $0.state != .parked }
    }
    private var unreleased: [Ticket] { tickets.filter { $0.state == .waiting && !$0.released } }
    private var wait: Double { rules.waits[min(setbacks, rules.waits.count - 1)] }

    public func drain() -> [(Int, Answer)] {
        defer { answers = [] }
        return answers
    }

    // MARK: agent

    /// 取票。id 只在后台进程重启后重新报到时带上。
    public func take(uses: [Resource], about: Double, title: String, owner: Int32, id: Int? = nil, now: Double) -> Int {
        let id = id ?? lastID + 1
        lastID = max(lastID, id)
        var ticket = Ticket(id: id, uses: uses, about: about, title: title, owner: owner)
        ticket.released = open
        tickets.removeAll { $0.id == id }
        tickets.append(ticket)
        tickets.sort { $0.id < $1.id }
        hushed = false
        if !open { ask(now, fresh: true) }
        return id
    }

    /// 被收回后用原号接着排，位置不变。
    public func retake(_ id: Int, now: Double) -> Bool {
        guard let i = index(id), tickets[i].state != .held else { return false }
        tickets[i].state = .waiting
        if !tickets[i].released { ask(now, fresh: true) }
        return true
    }

    /// 持有的是正常还票，收回中的是确认停手，等待中的是跳过。
    public func done(_ id: Int, now: Double) -> Done {
        guard let i = index(id) else { return .unknown }
        let ticket = tickets.remove(at: i)
        switch ticket.state {
        case .held:
            setbacks = 0
            finish(now)
            closeIfEmpty()
            return .returned
        case .waiting:
            answers.append((id, .skipped))
            closeIfEmpty()
            return .skipped
        case .reclaiming, .parked:
            closeIfEmpty()
            return .stopped
        }
    }

    /// agent 来看自己的票：说明它还在干活。
    public func look(_ id: Int, now: Double) {
        if let i = index(id) { tickets[i].lookedAt = now }
    }

    /// 等号的命令没了，或叫到号时它已经不在：没人会来用这张票。
    public func disconnected(_ id: Int, now: Double) {
        tickets.removeAll { $0.id == id }
        closeIfEmpty()
    }

    /// 取票的那层包装退出了，真正的会话在它外面。
    public func handOver(_ id: Int, to owner: Int32) {
        if let i = index(id) { tickets[i].owner = owner }
    }

    public func ownerGone(_ owner: Int32, now: Double) {
        tickets.removeAll { $0.owner == owner }
        closeIfEmpty()
    }

    // MARK: 用户

    public func go(now: Double) {
        guard !tickets.isEmpty else { return }
        for i in tickets.indices { tickets[i].released = true }
        open = true
        hushed = false
        releasedAt = now
        setbacks = 0
        asksLater = false
        nextAsk = nil
        notice = tickets.first { $0.state == .waiting }?.needsUserAway == true ? (.released(wait: wait), now + 1) : nil
    }

    public func stop(now: Double) {
        open = false
        hushed = true
        for i in tickets.indices { tickets[i].released = false }
        reclaim("收回放行", now)
        countingSince = nil
        setbacks = 0
        asksLater = false
        nextAsk = nil
        if notice?.banner != .yielded(left: remaining) { notice = nil }
    }

    /// 用户碰了键鼠。
    public func touch(now: Double) {
        // 锁着的时候碰的是登录界面，等解锁再算
        guard !locked else { return }
        let gap = now - lastTouch + slept
        lastTouch = now
        slept = 0
        if now - releasedAt > rules.grace { open = false }
        if countingSince != nil {
            countingSince = nil
            setbacks += 1
        }
        if let held = active, held.state == .held, held.needsUserAway {
            reclaim("人回来了", now)
            setbacks += 1
        }
        welcomeBack(after: gap, now)
    }

    public func sleptFor(_ seconds: Double) { slept += seconds }

    /// 有程序开着安全输入，打字听不到：先不开始，已经在占的不受影响。
    public func holdOff(now: Double) {
        deafUntil = now
        countingSince = nil
    }

    public func setLocked(_ value: Bool, now: Double) {
        guard value != locked else { return }
        locked = value
        open = false
        if value {
            reclaim("锁屏", now)
            countingSince = nil
        } else {
            let gap = now - lastTouch + slept
            lastTouch = now
            slept = 0
            welcomeBack(after: gap, now)
        }
    }

    /// 听不到键鼠就没法知道用户回来，所以谁也不叫。
    public func refuseAll(_ reason: String, now: Double) {
        reclaim("听不到键鼠", now)
        for ticket in tickets where ticket.state == .waiting { answers.append((ticket.id, .refused(reason))) }
        tickets.removeAll { $0.state == .waiting }
        countingSince = nil
        closeIfEmpty()
    }

    /// 鼠标停在放行提示上，先别收。
    public func hover(now: Double) {
        guard now - lastTouch < rules.present else { return }
        if case .ask = notice?.banner, let until = notice?.until { notice?.until = max(until, now + 1) }
    }

    // MARK: 时间往前走

    public func tick(now: Double) {
        expire(now)
        if let until = notice?.until, now >= until { notice = nil }
        if let due = nextAsk, now >= due, now - lastTouch < rules.present, notice == nil { ask(now) }
        if asksLater, !locked, notice == nil, active?.needsUserAway != true, countingSince == nil { ask(now) }

        let ready = tickets.filter { $0.state == .waiting && $0.released }
        guard active == nil, !locked, let head = ready.first else {
            countingSince = nil
            return
        }
        if !head.needsUserAway { return call(head.id, now) }
        if let since = countingSince {
            if now - since >= rules.countdown { call(head.id, now) }
        } else if lastCall > max(lastTouch, deafUntil) {
            call(head.id, now)
        } else if now - max(lastTouch, deafUntil) >= wait {
            countingSince = now
            notice = nil
        } else if let other = ready.first(where: { !$0.needsUserAway }) {
            call(other.id, now)
        }
    }

    public func banner(now: Double) -> Banner? {
        if let notice, notice.until.map({ now < $0 }) ?? true { return notice.banner }
        if let since = countingSince, let head = tickets.first(where: { $0.state == .waiting && $0.released }) {
            let left = max(1, Int((rules.countdown - (now - since)).rounded(.up)))
            return .counting(uses: head.usesName, left: left, of: Int(rules.countdown))
        }
        guard let held = active, held.state == .held else { return nil }
        let used = now - held.calledAt
        if !held.needsUserAway {
            return used < 2 ? .sharing(uses: held.usesName, title: held.title) : nil
        }
        if used < 3 { return .busy(uses: held.usesName, title: held.title, about: held.about) }
        return used < held.about ? .mini(uses: held.uses, left: held.about - used) : .late(uses: held.uses)
    }

    // MARK: 内部

    private var remaining: Int { tickets.filter { $0.state != .held }.count }

    private func index(_ id: Int) -> Int? { tickets.firstIndex { $0.id == id } }

    private func call(_ id: Int, _ now: Double) {
        guard let i = index(id) else { return }
        tickets[i].state = .held
        tickets[i].calledAt = now
        tickets[i].lookedAt = now
        if tickets[i].needsUserAway { lastCall = now }
        countingSince = nil
        notice = nil
        answers.append((id, .called))
    }

    private func welcomeBack(after gap: Double, _ now: Double) {
        if let waiting = notice, waiting.until == nil { notice = (waiting.banner, now + 2) }
        if gap >= rules.away { ask(now) }
    }

    private func reclaim(_ why: String, _ now: Double) {
        guard let i = tickets.firstIndex(where: { $0.state == .held }) else { return }
        tickets[i].state = .reclaiming
        tickets[i].reclaimedAt = now
        tickets[i].why = why
        notice = (.yielded(left: remaining), now + 1)
    }

    private func expire(_ now: Double) {
        for i in tickets.indices {
            switch tickets[i].state {
            // 可能只是卡在一个长步骤里，先收回，给它时间停手
            case .held where now - tickets[i].lookedAt >= rules.silence && now - tickets[i].calledAt >= tickets[i].about:
                tickets[i].state = .reclaiming
                tickets[i].reclaimedAt = now
                tickets[i].why = "超时没看票"
            case .reclaiming where now - tickets[i].reclaimedAt >= rules.silence:
                tickets[i].state = .parked
            default: break
            }
        }
        tickets.removeAll { $0.state == .parked && now - $0.reclaimedAt >= rules.forget }
        closeIfEmpty()
    }

    /// fresh：有新的要问，补问次数重新算
    private func ask(_ now: Double, fresh: Bool = false) {
        if fresh { reasked = -1 }
        guard !unreleased.isEmpty, !hushed else { return }
        let finishing = notice?.banner == .finished
        guard !locked, !finishing, active?.needsUserAway != true, countingSince == nil else {
            asksLater = true
            return
        }
        asksLater = false
        reasked = min(reasked + 1, rules.reasks.count)
        let round: Banner.Round = reasked == 0 ? .first : reasked < rules.reasks.count ? .again : .last
        nextAsk = round == .last ? nil : now + rules.asking + rules.reasks[reasked]
        notice = (.ask(count: unreleased.count, seconds: unreleased.reduce(0) { $0 + $1.about }, round: round), now + rules.asking)
    }

    private func finish(_ now: Double) {
        guard !tickets.contains(where: { $0.released && $0.state != .parked }) else { return }
        notice = (.finished, locked || now - lastTouch >= rules.waits[0] ? nil : now + 2)
    }

    private func closeIfEmpty() {
        if unreleased.isEmpty {
            nextAsk = nil
            asksLater = false
            if case .ask = notice?.banner { notice = nil }
        }
        guard !tickets.contains(where: { $0.released && $0.state != .parked }) else { return }
        open = false
        for i in tickets.indices { tickets[i].released = false }
    }
}
