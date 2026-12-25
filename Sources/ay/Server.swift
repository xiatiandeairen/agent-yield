import AppKit
import YieldCore
import YieldUI

/// 后台进程：有票才有，全机一个。所有状态只在主线程上改。
@MainActor final class Server {
    private let engine: Engine
    private lazy var ear = Ear { [unowned self] in MainActor.assumeIsolated { self.heard() } }
    private lazy var panel = BannerPanel(release: { [unowned self] in self.engine.go(now: self.now); self.settle() })
    private let awake = Awake()
    private var lines: [Int: Line] = [:]
    private var sessions: [Int32: DispatchSourceProcess] = [:]
    /// 每张票外面还有哪些层进程，和叫到的时间
    private var outer: [Int: [Int32]] = [:]
    private var before: (id: Int, state: Before)?
    private var restored: Before?
    private var ends: [Int: String] = [:]
    private var slept = sleepTotal()
    private var seen: [Int: Ticket.State] = [:]
    private var last: Banner?
    private var lastHeard = 0.0
    private var idleSince: Double?
    private let journal = Journal()

    /// 睡眠时不走的钟
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init() { 
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
        engine = Engine(lastID: journal.lastID, idle: idle, now: ProcessInfo.processInfo.systemUptime)
    }

    static func run() -> Never {
        Place.prepare()
        let lock = open(Place.lock, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { exit(0) }
        unlink(Place.socket)
        let door = socket(AF_UNIX, SOCK_STREAM, 0)
        guard Line.address({ bind(door, $0, $1) }) == 0, chmod(Place.socket, 0o600) == 0, listen(door, 32) == 0 else { exit(1) }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let server = Server()
        Thread.detachNewThread {
            while true {
                let fd = accept(door, nil, nil)
                if fd >= 0 { Thread.detachNewThread { serve(Line(fd), server) } } else { usleep(10_000) }
            }
        }
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { server.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        app.run()
        exit(0)
    }

    private nonisolated static func serve(_ line: Line, _ server: Server) {
        guard let request = line.receive(Request.self) else { close(line.fd); return }
        let ticket = DispatchQueue.main.sync { MainActor.assumeIsolated { server.handle(request, line) } }
        // 等对方说收到；没说就断了，这张票没人用
        let received = line.receive(Reply.self) != nil
        DispatchQueue.main.sync { MainActor.assumeIsolated { server.gone(ticket, line, received: received) } }
        close(line.fd)
    }

    // MARK: 命令

    private func handle(_ request: Request, _ line: Line) -> Int? {
        defer { settle() }
        switch request.verb {
        case "take": return take(request, line)
        case "done": line.send(done(request.id ?? 0, by: request.owners ?? []))
        case "list": line.send(list(request.id))
        case "go":
            engine.go(now: now)
            line.send(Reply(code: 0, text: engine.isEmpty ? "没有要放行的" : "已放行，管到队伍空了为止"))
        case "stop":
            engine.stop(now: now)
            line.send(Reply(code: 0, text: "已收回放行，正在占的会让出来"))
        default: line.send(Reply(code: 2, text: "不认识的命令"))
        }
        return nil
    }

    private func take(_ request: Request, _ line: Line) -> Int? {
        guard ear.works else {
            line.send(Reply(code: 4, text: Server.deaf))
            return nil
        }
        let owners = request.owners ?? []
        let id: Int
        if let old = request.id, request.uses == nil {
            if let ticket = engine.ticket(old), !owns(ticket, owners) {
                line.send(Reply(code: 4, text: "\(old) 号是别的会话的，自己重新取票"))
                return nil
            }
            if engine.ticket(old)?.state == .held {
                engine.look(old, now: now)
                line.send(Reply(code: 0, text: "\(old)\n还在你手上，接着做"))
                return nil
            }
            guard engine.retake(old, now: now) else {
                line.send(Reply(code: 4, text: "没有 \(old) 号，重新取票"))
                return nil
            }
            id = old
        } else {
            let uses = (request.uses ?? []).compactMap(Resource.init)
            id = engine.take(uses: uses, about: request.about ?? 60, title: request.title ?? "", owner: owners.first ?? 0, id: request.id, now: now)
        }
        journal.write(id, "取票", engine.ticket(id))
        lines.removeValue(forKey: id)?.send(Reply(code: 4, text: "\(id) 号换了另一条命令在等"))
        lines[id] = line
        if let ticket = engine.ticket(id) {
            line.send(Reply(code: Client.numbered, text: "\(id)", ticket: Request(
                verb: "take", id: id, uses: ticket.uses.map(\.rawValue), about: ticket.about, title: ticket.title, owners: owners)))
        }
        if let owner = owners.first {
            engine.handOver(id, to: owner)
            outer[id] = Array(owners.dropFirst())
            follow(owner)
        }
        return id
    }

    private func owns(_ ticket: Ticket, _ owners: [Int32]) -> Bool { ticket.owner == 0 || owners.contains(ticket.owner) }

    private func done(_ id: Int, by owners: [Int32]) -> Reply {
        if let ticket = engine.ticket(id), ticket.state != .waiting, !owns(ticket, owners) {
            return Reply(code: 4, text: "\(id) 号是别的会话在用；人要它让出来，用 ay stop")
        }
        let mine = before?.id == id ? before?.state : nil
        switch engine.done(id, now: now) {
        case .returned:
            ends[id] = "还票"
            mine?.watch(userJustActed: now - lastHeard < 1.5)
            let result = mine?.restore()
            restored = mine
            before = nil
            var text = "\(id) 号已还"
            if let done = result?.done, !done.isEmpty { text += "，\(done.joined(separator: "、"))已恢复" }
            if result?.missed == true { text += "；剪贴板变过，分不清是谁改的，没恢复" }
            return Reply(code: 0, text: text)
        case .stopped:
            ends[id] = "停手"
            return Reply(code: 0, text: "\(id) 号已还")
        case .skipped:
            ends[id] = "跳过"
            return Reply(code: 0, text: "\(id) 号已跳过")
        case .unknown: return Reply(code: 3, text: "没有 \(id) 号")
        }
    }

    private func list(_ id: Int?) -> Reply {
        guard let id else {
            return Reply(code: 0, text: engine.isEmpty ? "没有人在排队" : (engine.tickets.map(describe) + (typingIsHidden() ? ["有程序开着安全键盘输入，听不到打字，先不叫要人让开的号"] : [])).joined(separator: "\n"))
        }
        guard let ticket = engine.ticket(id) else { return Reply(code: 3, text: "没有 \(id) 号，别再占用；要接着做就重新取票") }
        engine.look(id, now: now)
        return Reply(code: ticket.state == .held ? 0 : 3, text: describe(ticket))
    }

    private func describe(_ ticket: Ticket) -> String {
        let state = switch ticket.state {
        case .waiting: ticket.released ? "排队中" : "等人放行"
        case .held: "占用中"
        case .reclaiming: "收回中（\(ticket.why ?? "")），停手；号保留，接着做用 ay take \(ticket.id)，不做了用 ay done \(ticket.id)"
        case .parked: "已让出；号保留，接着做用 ay take \(ticket.id)"
        }
        return "\(ticket.id) \(state) · 占\(ticket.usesName) · \(ticket.title)"
    }

    private static let deaf = "听不到键鼠，没法知道人什么时候回来，所以不叫号。请人到 系统设置 › 隐私与安全性 › 输入监听，打开运行这个会话的 App，再重新取票"

    // MARK: 变化

    private func heard() {
        lastHeard = now
        engine.touch(now: now)
        settle()
    }

    private func gone(_ id: Int?, _ line: Line, received: Bool) {
        guard let id, lines[id] === line || (!received && lines[id] == nil && seen[id] == .held) else { return }
        lines[id] = nil
        if !received {
            ends[id] = "命令没了"
            engine.disconnected(id, now: now)
        }
        settle()
    }

    /// 会话进程一退出就作废它的票。
    private func follow(_ owner: Int32) {
        guard sessions[owner] == nil else { return }
        let source = DispatchSource.makeProcessSource(identifier: owner, eventMask: .exit, queue: .main)
        source.setEventHandler { [unowned self] in
            MainActor.assumeIsolated {
                self.ended(owner)
                self.settle()
            }
        }
        sessions[owner] = source
        source.resume()
        if kill(owner, 0) != 0, errno == ESRCH { ended(owner) }
    }

    private func ended(_ owner: Int32) {
        sessions.removeValue(forKey: owner)?.cancel()
        for ticket in engine.tickets where ticket.owner == owner {
            // 刚叫到就退出的多半是包在取票命令外面的一层，会话还在更外面
            if ticket.state == .held, now - ticket.calledAt < 3, let next = outer[ticket.id]?.first {
                outer[ticket.id]?.removeFirst()
                engine.handOver(ticket.id, to: next)
                follow(next)
                continue
            }
            ends[ticket.id] = "会话没了"
            lines.removeValue(forKey: ticket.id)?.send(Reply(code: 4, text: "会话已关闭，\(ticket.id) 号作废"))
        }
        engine.ownerGone(owner, now: now)
    }

    private func tick() {
        let total = sleepTotal()
        if total - slept > 1 { engine.sleptFor(total - slept) }
        slept = total
        engine.setLocked(screenIsLocked(), now: now)
        if typingIsHidden() { engine.holdOff(now: now) }
        if panel.hovered { engine.hover(now: now) }
        if !engine.isEmpty, !ear.works { engine.refuseAll(Server.deaf, now: now) }
        before?.state.watch(userJustActed: now - lastHeard < 1.5)
        engine.tick(now: now)
        settle()

        guard engine.isEmpty, last == nil, lines.isEmpty else { idleSince = nil; return }
        if idleSince == nil { idleSince = now }
        if now - idleSince! > 2 {
            unlink(Place.socket)
            exit(0)
        }
    }

    /// 规则动过之后，把结果送出去：回答、记录、亮屏、提示。
    private func settle() {
        for (id, answer) in engine.drain() {
            let line = lines[id]
            switch answer {
            case .called:
                if let ticket = engine.ticket(id) { before = (id, Before(ticket, previous: restored)); restored = nil }
                line?.send(Reply(code: 0, text: "\(id)\n叫到了。每一步之前看 ay list \(id)，做完马上 ay done \(id)"))
            case .skipped: line?.send(Reply(code: 3, text: "\(id) 号被跳过，这件先别做"))
            case let .refused(why):
                ends[id] = "听不到键鼠"
                line?.send(Reply(code: 4, text: why))
            }
            if line != nil, answer != .called { lines[id] = nil }
        }
        record()
        awake.set(engine.keepsAwake)
        let banner = engine.banner(now: now)
        if banner != last {
            if case .ask(_, _, .first) = banner, !isAsking(last) { NSSound(named: "Pop")?.play() }
            if case .counting = banner, !isCounting(last) { NSSound(named: "Tink")?.play() }
            if banner == .finished { NSSound(named: "Glass")?.play() }
            last = banner
            panel.show(banner)
        }
    }

    private func isAsking(_ banner: Banner?) -> Bool { if case .ask = banner { true } else { false } }
    private func isCounting(_ banner: Banner?) -> Bool { if case .counting = banner { true } else { false } }

    private func record() {
        let states = Dictionary(uniqueKeysWithValues: engine.tickets.map { ($0.id, $0.state) })
        for (id, state) in states where seen[id] != nil && seen[id] != state {
            let name = switch state { case .waiting: "重排"; case .held: "叫到"; case .reclaiming: "收回"; case .parked: "让出" }
            journal.write(id, name, engine.ticket(id), why: state == .reclaiming ? engine.ticket(id)?.why : nil)
        }
        for id in seen.keys where states[id] == nil {
            journal.write(id, "结束", nil, why: ends.removeValue(forKey: id) ?? "没人再来用")
            outer[id] = nil
        }
        if let id = before?.id, states[id] != .held { before = nil }
        seen = states
    }
}

/// 占用记录：什么时候、哪张票、占什么、怎么结束的。不记在做什么。
final class Journal {
    private struct Entry: Codable {
        var at: Date, id: Int, event: String, uses: [Resource]?, about: Double?, why: String?
    }

    /// 票号一直往上加，隔天的旧号不会撞上别人的新号
    let lastID: Int

    init() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var tail = Data()
        if let file = try? FileHandle(forReadingFrom: Place.log) {
            let size = (try? file.seekToEnd()) ?? 0
            try? file.seek(toOffset: size > 65536 ? size - 65536 : 0)
            tail = (try? file.readToEnd()) ?? Data()
            try? file.close()
        }
        lastID = tail.split(separator: 10).compactMap { try? decoder.decode(Entry.self, from: Data($0)).id }.max() ?? 0
    }

    func write(_ id: Int, _ event: String, _ ticket: Ticket?, why: String? = nil) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        guard var data = try? encoder.encode(Entry(at: Date(), id: id, event: event, uses: ticket?.uses, about: ticket?.about, why: why)) else { return }
        data.append(10)
        let fd = open(Place.log.path, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        data.withUnsafeBytes { _ = Darwin.write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }
}
