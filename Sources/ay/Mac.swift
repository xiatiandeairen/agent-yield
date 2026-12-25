import AppKit
import Carbon.HIToolbox
import IOKit.pwr_mgt
import YieldCore

/// 听键鼠，只看来自硬件还是程序，不看按了什么。
final class Ear {
    private var tap: CFMachPort?
    private let heard: () -> Void

    init(heard: @escaping () -> Void) { self.heard = heard }

    var works: Bool {
        // 没权限时系统照样给鼠标、只扣下键盘，得单独查
        guard CGPreflightListenEventAccess() || AXIsProcessTrusted() else { return false }
        if let tap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return CGEvent.tapIsEnabled(tap: tap)
        }
        return start()
    }

    private func start() -> Bool {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged,
                                    .rightMouseDragged, .otherMouseDragged, .scrollWheel, .keyDown, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        let made = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, me in
            let ear = Unmanaged<Ear>.fromOpaque(me!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = ear.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else if isHuman(sourcePID: event.getIntegerValueField(.eventSourceUnixProcessID)) {
                ear.heard()
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let made else { return false }
        tap = made
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, made, 0), .commonModes)
        CGEvent.tapEnable(tap: made, enable: true)
        return CGEvent.tapIsEnabled(tap: made)
    }
}

/// 保持亮屏。随进程退出自动失效，不改系统设置。
final class Awake {
    private var id: IOPMAssertionID?

    func set(_ on: Bool) {
        if on, id == nil {
            var new = IOPMAssertionID(0)
            let made = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                   "agent-yield: released work in progress" as CFString, &new)
            if made == kIOReturnSuccess { id = new }
        } else if !on, let old = id {
            IOPMAssertionRelease(old)
            id = nil
        }
    }
}

/// 有程序开着安全输入（密码框、终端的安全键盘），这时听不到打字。
func typingIsHidden() -> Bool { IsSecureEventInputEnabled() }

/// 睡眠时也走的钟减去不走的钟，差值变大就是睡过。
func sleepTotal() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
}

func screenIsLocked() -> Bool {
    (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
}

/// 占用前的样子，还票时照着恢复。
final class Before {
    private let app: NSRunningApplication?
    private let mouse: CGPoint?
    private let usesClipboard: Bool
    private var restoredAt: Date?
    private var clips: [[NSPasteboard.PasteboardType: Data]]?
    private var count = NSPasteboard.general.changeCount
    private let firstCount = NSPasteboard.general.changeCount

    /// previous：上一张刚还的票。切回前台要一会儿才生效，紧接着叫的沿用它记下的。
    init(_ ticket: Ticket, previous: Before?) {
        let just = previous.flatMap { $0.restoredAt.map { -$0.timeIntervalSinceNow < 2 } ?? false ? $0 : nil }
        app = ticket.needsUserAway ? just?.app ?? NSWorkspace.shared.frontmostApplication : nil
        mouse = ticket.needsUserAway ? just?.mouse ?? CGEvent(source: nil)?.location : nil
        usesClipboard = !Set(ticket.uses).isDisjoint(with: [.clipboard, .keyboard, .all])
        // 读剪贴板会弹系统询问时不读；用不到剪贴板的也不读
        let board = NSPasteboard.general
        var allowed = true
        if #available(macOS 15.4, *) { allowed = board.accessBehavior == .alwaysAllow }
        if allowed, usesClipboard, !Before.has("org.nspasteboard.ConcealedType") {
            clips = (board.pasteboardItems ?? []).map { item in
                Dictionary(item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }) { a, _ in a }
            }
        }
    }

    private static func has(_ type: String) -> Bool {
        NSPasteboard.general.types?.contains(.init(type)) == true
    }

    /// 剪贴板变了而用户刚碰过键鼠：当作用户自己复制的，之后不恢复。
    func watch(userJustActed: Bool) {
        let now = NSPasteboard.general.changeCount
        if now != count, userJustActed || Before.has("com.apple.is-remote-clipboard") { clips = nil }
        count = now
    }

    /// 返回恢复了哪些，没变过的不算。
    func restore() -> (done: [String], missed: Bool) {
        restoredAt = Date()
        var done: [String] = []
        let board = NSPasteboard.general
        if let clips, board.changeCount != firstCount {
            board.clearContents()
            board.writeObjects(clips.map { data in
                let item = NSPasteboardItem()
                for (type, value) in data { item.setData(value, forType: type) }
                return item
            })
            done.append("剪贴板")
        }
        if let app, !app.isTerminated, NSWorkspace.shared.frontmostApplication != app {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 1)
            if AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue) != .success { app.activate() }
            done.append("前台")
        }
        if let mouse, let here = CGEvent(source: nil)?.location, here != mouse {
            CGWarpMouseCursorPosition(mouse)
            if let now = CGEvent(source: nil)?.location, hypot(now.x - mouse.x, now.y - mouse.y) < 2 { done.append("鼠标") }
        }
        return (done, clips == nil && usesClipboard && board.changeCount != firstCount)
    }
}
