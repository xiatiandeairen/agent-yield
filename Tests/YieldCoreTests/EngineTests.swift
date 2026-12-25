import Testing
@testable import YieldCore

/// 一张桌子：时间由测试推着走，叫到号和被跳过的都记下来。
final class Desk {
    var now = 1000.0
    let engine: Engine
    private(set) var called: [Int] = []
    private(set) var skipped: [Int] = []

    init() { engine = Engine(now: 1000) }

    func take(_ uses: Resource..., title: String = "活", about: Double = 40, owner: Int32 = 0) -> Int {
        let id = engine.take(uses: uses, about: about, title: title, owner: owner, now: now)
        collect()
        return id
    }
    func collect() {
        for (id, answer) in engine.drain() {
            if answer == .called { called.append(id) } else { skipped.append(id) }
        }
    }
    func pass(_ seconds: Double) {
        let end = now + seconds
        while now < end - 0.001 {
            now += 0.5
            engine.tick(now: now)
            collect()
        }
    }
    func touch() { engine.touch(now: now); collect() }
    /// 一直在用电脑
    func use(_ seconds: Double, quiet: Bool = false) {
        let end = now + seconds
        while now < end - 0.001 {
            touch()
            pass(0.5)
            if quiet { #expect(see() == nil) }
        }
    }
    func go() { touch(); engine.go(now: now); collect() }
    func done(_ id: Int) { _ = engine.done(id, now: now); collect() }
    func state(_ id: Int) -> Ticket.State? { engine.ticket(id)?.state }
    func see() -> Banner? { engine.banner(now: now) }
}

@Suite("U1 挨个做，不重叠")
struct OneAtATime {
    /// 两个会话同时取票：合成一条提示，没放行谁都不叫
    @Test func av_one_at_a_time_asks_once_before_release() {
        let d = Desk()
        _ = d.take(.mouse, about: 40)
        _ = d.take(.keyboard, about: 60)
        #expect(d.see() == .ask(count: 2, seconds: 100, round: .first))
        d.pass(3600)
        #expect(d.called.isEmpty)
    }

    /// 放行后挨个叫，前一张没还不叫下一张
    @Test func av_one_at_a_time_never_overlaps() {
        let d = Desk()
        let a = d.take(.mouse, about: 600), b = d.take(.keyboard)
        d.go()
        d.pass(60)
        #expect(d.called == [a])
        d.done(a)
        d.pass(1)
        #expect(d.called == [a, b])
    }

    /// 做完一件，用户一直没碰，下一件马上接着做
    @Test func av_one_at_a_time_next_starts_at_once() {
        let d = Desk()
        let a = d.take(.mouse), b = d.take(.mouse)
        d.go(); d.pass(40); d.done(a)
        d.pass(0.5)
        #expect(d.called == [a, b])
    }

    /// 放行管到队伍空了为止，之后新取的重新问
    @Test func av_waits_for_user_release_ends_with_queue() {
        let d = Desk()
        let a = d.take(.mouse)
        d.go(); d.pass(40)
        let b = d.take(.mouse)
        d.done(a); d.pass(1)
        #expect(d.called == [a, b])
        d.done(b); d.pass(5)
        let c = d.take(.mouse)
        d.pass(600)
        #expect(!d.called.contains(c))
    }
}

@Suite("U2 用户在用就不开始")
struct WaitsForUser {
    /// 一直在用：不叫号
    @Test func av_waits_for_user_quiet_while_busy() {
        let d = Desk()
        _ = d.take(.mouse)
        d.go()
        for _ in 0..<200 { d.pass(10); d.touch() }
        #expect(d.called.isEmpty)
    }

    /// 停手 30 秒后倒数 6 秒才叫
    @Test func av_waits_for_user_counts_down() {
        let d = Desk()
        let a = d.take(.mouse)
        d.go()
        d.pass(29.5); #expect(d.see() == nil)
        d.pass(1); #expect(d.see() == .counting(uses: "鼠标", left: 6, of: 6))
        d.pass(5); #expect(d.called.isEmpty)
        d.pass(1); #expect(d.called == [a])
    }

    /// 取消后间隔拉长到 1 分钟、3 分钟封顶，做完一件回到 30 秒
    @Test func av_waits_for_user_backs_off() {
        let d = Desk()
        let a = d.take(.mouse)
        d.go()
        for wait in [30.0, 60, 180, 180] {
            d.pass(wait - 1); #expect(!isCounting(d.see()))
            d.pass(2); #expect(isCounting(d.see()))
            d.touch(); #expect(!isCounting(d.see()))
        }
        d.pass(190); #expect(d.called == [a])
        d.done(a); d.touch()
        let b = d.take(.mouse)
        d.go(); d.pass(37)
        #expect(d.called == [a, b])
    }

    @Test("点放行和点完挪开鼠标，都不算用户回来")
    func releasingIsNotReturning() {
        let d = Desk()
        let a = d.take(.mouse)
        d.go()
        d.pass(1); d.touch()
        let b = d.take(.mouse)
        d.pass(37); d.done(a); d.pass(1)
        #expect(d.called == [a, b])
    }

    /// 用户回来过：在排队的仍有效，新来的重新问
    @Test func av_waits_for_user_return_reasks_new() {
        let d = Desk()
        let a = d.take(.mouse), b = d.take(.mouse)
        d.go(); d.pass(40); d.touch()
        let c = d.take(.mouse)
        #expect(d.engine.ticket(b)?.released == true)
        #expect(d.engine.ticket(c)?.released == false)
        #expect(d.called == [a])
    }

    func isCounting(_ b: Banner?) -> Bool { if case .counting = b { true } else { false } }
}

@Suite("U3 认真人")
struct KnowsHuman {
    /// 来源进程号是 0 才是真人，程序发的不算
    @Test func av_yields_on_touch_only_hardware_counts() {
        #expect(isHuman(sourcePID: 0))
        #expect(!isHuman(sourcePID: 98611))
    }
}

@Suite("U4 一碰就收回")
struct YieldsOnTouch {
    /// 碰一下：票立刻收回；agent 没停手之前不叫下一张
    @Test func av_yields_on_touch_reclaims_at_once() {
        let d = Desk()
        let a = d.take(.mouse), b = d.take(.mouse)
        d.go(); d.pass(40)
        d.touch()
        #expect(d.state(a) == .reclaiming)
        #expect(d.see() == .yielded(left: 2))
        d.pass(100)
        #expect(d.called == [a])
        d.done(a); d.pass(70)
        #expect(d.called == [a, b])
    }

    /// 用原票号重排，回到队头
    @Test func av_yields_on_touch_keeps_place() {
        let d = Desk()
        let a = d.take(.mouse), b = d.take(.mouse)
        d.go(); d.pass(40); d.touch(); d.pass(5)
        #expect(d.engine.retake(a, now: d.now))
        d.pass(70)
        #expect(d.called == [a, a])
        d.done(a); d.pass(1)
        #expect(d.called == [a, a, b])
    }

    /// agent 收回后 2 分钟没回话：叫下一张，号保留
    @Test func av_survives_death_silent_agent() {
        let d = Desk()
        let a = d.take(.mouse), b = d.take(.mouse)
        d.go(); d.pass(40); d.touch(); d.pass(130)
        #expect(d.state(a) == .parked)
        #expect(d.called == [a, b])
    }

    /// 超过预估又 2 分钟没看票才收回；一直在看就不收
    @Test func av_survives_death_stuck_agent() {
        let d = Desk()
        let a = d.take(.mouse, about: 300)
        d.go(); d.pass(37)
        let b = d.take(.mouse)
        d.pass(290); #expect(d.state(a) == .held)
        for _ in 0..<5 { d.engine.look(a, now: d.now); d.pass(100) }
        #expect(d.state(a) == .held)
        d.pass(30); #expect(d.state(a) == .reclaiming)
        #expect(d.called == [a])
        for _ in 0..<13 { d.engine.look(a, now: d.now); d.pass(10) }
        #expect(d.state(a) == .parked)
        #expect(d.called == [a, b])
    }
}

@Suite("U5 有人死了，队伍接着走")
struct SurvivesDeath {
    /// 等号的命令没了：票作废
    @Test func av_survives_death_waiting() {
        let d = Desk()
        let a = d.take(.mouse), b = d.take(.mouse)
        d.engine.disconnected(a, now: d.now)
        d.go(); d.pass(40)
        #expect(d.state(a) == nil)
        #expect(d.called == [b])
    }

    /// 占着的会话没了：票作废，叫下一张；队伍空了不再保持亮屏
    @Test func av_survives_death_holder() {
        let d = Desk()
        let a = d.take(.mouse, owner: 77), b = d.take(.mouse)
        d.go(); d.pass(40)
        d.engine.ownerGone(77, now: d.now)
        d.pass(1)
        #expect(d.called == [a, b])
        d.done(b)
        #expect(!d.engine.keepsAwake)
        #expect(d.engine.isEmpty)
    }

    /// 后台进程重启：带着原票号重新报到，次序不变，要重新放行
    @Test func av_survives_death_rejoins() {
        let d = Desk()
        let b = d.engine.take(uses: [.mouse], about: 40, title: "后", owner: 0, id: 8, now: d.now)
        let a = d.engine.take(uses: [.mouse], about: 40, title: "先", owner: 0, id: 5, now: d.now)
        #expect((a, b) == (5, 8))
        d.pass(100); #expect(d.called.isEmpty)
        d.go(); d.pass(40)
        #expect(d.called == [5])
        #expect(d.take(.mouse) == 9)
    }
}

@Suite("U6 能照常用的，不打扰")
struct SharesQuietly {
    /// 占画面：不等停手，用户打字也不收回
    @Test func av_shares_quietly_typing() {
        let d = Desk()
        let a = d.take(.screen, .clipboard)
        d.pass(5); #expect(d.called.isEmpty)
        d.go(); d.pass(0.5)
        #expect(d.called == [a])
        for _ in 0..<50 { d.touch(); d.pass(0.5) }
        #expect(d.state(a) == .held)
    }

    /// 用户早就停手了，占画面的也直接开始，不倒数
    @Test func av_shares_quietly_no_countdown() {
        let d = Desk()
        let a = d.take(.screen, about: 600), b = d.take(.screen)
        d.go(); d.pass(100); d.done(a); d.pass(0.5)
        #expect(d.called == [a, b])
    }

    /// 队头在等用户停手时，后面能照常用的先做
    @Test func av_shares_quietly_passes_blocked_head() {
        let d = Desk()
        let a = d.take(.mouse), b = d.take(.screen)
        d.go()
        for _ in 0..<10 { d.pass(1); d.touch() }
        #expect(d.called == [b])
        d.done(b); d.pass(40)
        #expect(d.called == [b, a])
    }
}

@Suite("审查发现的漏洞")
struct Holes {
    /// 放行后用户一直在用：新来的票要重新问
    @Test func av_waits_for_user_busy_user_reasks_new() {
        let d = Desk()
        _ = d.take(.screen)
        d.go()
        for _ in 0..<60 { d.pass(10); d.touch() }
        let b = d.take(.mouse)
        #expect(d.engine.ticket(b)?.released == false)
        d.pass(100); #expect(!d.called.contains(b))
    }

    /// 锁屏后回来，和离开后回来一样补弹；锁着的时候不弹
    @Test func asksAfterUnlock() {
        let d = Desk()
        _ = d.take(.mouse)
        d.pass(120); d.engine.setLocked(true, now: d.now)
        d.pass(3600); d.touch(); #expect(d.see() == nil)
        d.engine.setLocked(false, now: d.now)
        #expect(d.see() == .ask(count: 1, seconds: 40, round: .again))
    }

    @Test("锁着时来的票，解锁就问；睡眠时间算离开")
    func asksForLockedArrivalsAndSleep() {
        let d = Desk()
        d.engine.setLocked(true, now: d.now)
        _ = d.take(.mouse); d.pass(10)
        d.engine.setLocked(false, now: d.now); d.pass(0.5)
        #expect(d.see() == .ask(count: 1, seconds: 40, round: .first))
        d.pass(10); d.engine.sleptFor(600); d.touch()
        #expect(d.see() == .ask(count: 1, seconds: 40, round: .again))
    }

    @Test("后台进程在用户离开后才启动，回来照样弹")
    func asksWhenStartedWhileAway() {
        let engine = Engine(idle: 200, now: 1000)
        _ = engine.take(uses: [.mouse], about: 40, title: "活", owner: 0, now: 1000)
        for t in stride(from: 1000.5, to: 1150, by: 0.5) { engine.tick(now: t) }
        #expect(engine.banner(now: 1150) == nil)
        engine.touch(now: 1150)
        #expect(engine.banner(now: 1150) == .ask(count: 1, seconds: 40, round: .again))
    }

    @Test("鼠标停在提示上不消失，移上去也不会提前消失")
    func hoverKeeps() {
        let d = Desk()
        _ = d.take(.mouse)
        d.pass(0.5); d.engine.hover(now: d.now); d.pass(4); #expect(d.see() != nil)
        for _ in 0..<10 { d.touch(); d.engine.hover(now: d.now); d.pass(0.5) }
        #expect(d.see() != nil)
        d.pass(1.5); #expect(d.see() == nil)
    }

    /// 放行已经结束，让出去的票再来排要重新问
    @Test func av_waits_for_user_parked_reasks() {
        let d = Desk()
        let a = d.take(.mouse)
        d.go(); d.pass(40); d.touch(); d.pass(200)
        #expect(d.state(a) == .parked)
        d.pass(600); #expect(d.engine.retake(a, now: d.now))
        #expect(d.engine.ticket(a)?.released == false)
        d.pass(100); #expect(d.called == [a])
    }

    @Test("听不到打字时不开始")
    func holdsOffWhenTypingHidden() {
        let d = Desk()
        let a = d.take(.mouse)
        d.go()
        for _ in 0..<200 { d.pass(0.5); d.engine.holdOff(now: d.now) }
        #expect(d.called.isEmpty)
        d.pass(40); #expect(d.called == [a])
    }
}

@Suite("第二次审查发现的漏洞")
struct MoreHoles {
    /// 人走了，有程序一直开着安全输入：补弹不会在他离开时耗光
    @Test func av_asks_gently_hidden_typing_is_not_presence() {
        let d = Desk()
        d.touch(); _ = d.take(.mouse); d.pass(5)
        for _ in 0..<7200 { d.engine.holdOff(now: d.now); d.pass(0.5); if d.now > 1015 { #expect(d.see() == nil) } }
        d.touch(); d.pass(0.5)
        #expect(d.see() == .ask(count: 1, seconds: 40, round: .again))
    }

    /// 鼠标停在提示上人走了：提示会收，屏幕照常熄
    @Test func av_asks_gently_hover_without_user_ends() {
        let d = Desk()
        d.touch(); _ = d.take(.mouse)
        for _ in 0..<60 { d.engine.hover(now: d.now); d.pass(0.5) }
        #expect(d.see() == nil)
        #expect(!d.engine.keepsAwake)
    }

    @Test("票没了，提示马上收")
    func promptLeavesWithTicket() {
        let d = Desk()
        let a = d.take(.mouse, owner: 9)
        d.done(a); #expect(d.see() == nil)
        _ = d.take(.mouse, owner: 9)
        d.engine.ownerGone(9, now: d.now); #expect(d.see() == nil)
        d.use(100, quiet: true)
    }

    /// 刚收回放行，原来的票重排不再追着问；来了新票才问
    @Test func av_asks_gently_silent_after_stop() {
        let d = Desk()
        let a = d.take(.mouse)
        d.go(); d.pass(40); d.engine.stop(now: d.now); d.pass(2)
        #expect(d.engine.retake(a, now: d.now))
        d.use(600, quiet: true)
        _ = d.take(.mouse)
        #expect(d.see() == .ask(count: 2, seconds: 80, round: .first))
    }
}

@Suite("锁屏、跳过、收回放行、听不到")
struct Rest {
    @Test("放行后保持亮屏，做完就放手")
    func awakeWhileReleased() {
        let d = Desk()
        let a = d.take(.mouse)
        d.pass(6); #expect(!d.engine.keepsAwake)
        d.go(); #expect(d.engine.keepsAwake)
        d.pass(40); d.done(a)
        #expect(!d.engine.keepsAwake)
    }

    @Test("手动锁屏：收回并暂停，解锁停手后再来")
    func lockPauses() {
        let d = Desk()
        let a = d.take(.mouse)
        d.go(); d.pass(40)
        d.engine.setLocked(true, now: d.now)
        #expect(d.state(a) == .reclaiming)
        #expect(!d.engine.keepsAwake)
        _ = d.engine.retake(a, now: d.now)
        d.pass(600); #expect(d.called == [a])
        d.engine.setLocked(false, now: d.now)
        d.pass(70); #expect(d.called == [a, a])
    }

    @Test("跳过等待中的票；收回放行会让正在占的让出来")
    func skipAndStop() {
        let d = Desk()
        let a = d.take(.mouse), b = d.take(.mouse)
        d.done(b); #expect(d.skipped == [b])
        d.go(); d.pass(40)
        d.engine.stop(now: d.now)
        #expect(d.state(a) == .reclaiming)
        _ = d.engine.retake(a, now: d.now)
        d.pass(600); #expect(d.called == [a])
    }

    /// 错过放行提示：在用时隔 30 秒、1 分钟、3 分钟各补一次，之后不再弹
    @Test func av_asks_gently_three_more_times() {
        let d = Desk()
        d.touch()
        _ = d.take(.mouse)
        #expect(d.see() == .ask(count: 1, seconds: 40, round: .first))
        #expect(d.engine.keepsAwake)
        d.pass(4.5); #expect(d.see() != nil)
        d.pass(0.5); #expect(d.see() == nil)
        #expect(!d.engine.keepsAwake)
        for (wait, round) in [(30.0, Banner.Round.again), (60, .again), (180, .last)] {
            d.use(wait - 1); #expect(d.see() == nil)
            d.use(1.5); #expect(d.see() == .ask(count: 1, seconds: 40, round: round))
            d.use(4.5); #expect(d.see() == nil)
        }
        d.use(1200, quiet: true)
        _ = d.take(.mouse)
        #expect(d.see() == .ask(count: 2, seconds: 80, round: .first))
    }

    /// 该补弹时人不在：等他回来一动就弹
    @Test func av_asks_gently_waits_for_presence() {
        let d = Desk()
        d.touch()
        _ = d.take(.mouse)
        d.pass(200); #expect(d.see() == nil)
        d.touch(); d.pass(0.5)
        #expect(d.see() == .ask(count: 1, seconds: 40, round: .again))
    }

    @Test("补弹都弹完了：离开 5 分钟以上再回来才再弹")
    func asksAgainOnReturn() {
        let d = Desk()
        _ = d.take(.mouse)
        d.use(600)
        #expect(d.see() == nil)
        d.pass(290); d.touch(); d.pass(0.5); #expect(d.see() == nil)
        d.pass(301); d.touch()
        #expect(d.see() == .ask(count: 1, seconds: 40, round: .last))
    }

    @Test("提示的先后：占用 3 秒后缩小，超时说比预计久，做完等人回来再收")
    func banners() {
        let d = Desk()
        let a = d.take(.mouse, title: "拖文件", about: 40)
        d.go(); #expect(d.see() == .released(wait: 30))
        d.pass(36.5)
        #expect(d.see() == .busy(uses: "鼠标", title: "拖文件", about: 40))
        d.pass(4); if case .mini(_, let left) = d.see() { #expect(left > 30) } else { Issue.record("没缩小") }
        d.pass(40); #expect(d.see() == .late(uses: [.mouse]))
        d.done(a); d.pass(60); #expect(d.see() == .finished)
        d.touch(); d.pass(2.5); #expect(d.see() == nil)
    }
}
