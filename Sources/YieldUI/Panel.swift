import AppKit
import SwiftUI
import YieldCore

/// 屏幕顶部正中的提示窗。不抢焦点；只有等放行时接收点击，其余时候点击穿过去。
@MainActor public final class BannerPanel {
    private let panel: NSPanel
    private var shown: Banner?
    private let release: () -> Void

    /// 鼠标正停在提示上
    public var hovered: Bool { shown != nil && panel.frame.contains(NSEvent.mouseLocation) }

    public init(release: @escaping () -> Void) {
        self.release = release
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
    }

    public func show(_ banner: Banner?) {
        guard banner != shown else { return }
        let entering = shown == nil
        shown = banner
        guard let banner else {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; panel.animator().alphaValue = 0 }) { [weak self] in
                MainActor.assumeIsolated { if self?.shown == nil { self?.panel.orderOut(nil) } }
            }
            return
        }
        let view = FirstClickView(rootView: Capsule(banner, release: release))
        let size = view.fittingSize
        panel.contentView = view
        if case .ask = banner { panel.ignoresMouseEvents = false } else { panel.ignoresMouseEvents = true }

        // 跟着用户在用的那块屏幕，贴在菜单栏或刘海下面
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let bar = max(screen.frame.maxY - screen.visibleFrame.maxY, screen.safeAreaInsets.top)
        let place = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - bar - size.height, width: size.width, height: size.height)
        if entering, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(place.offsetBy(dx: 0, dy: 10), display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.22
                panel.animator().alphaValue = 1
                panel.animator().setFrame(place, display: true)
            }
        } else {
            panel.setFrame(place, display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }
}

/// 窗口不是当前窗口时，第一下点击也要算数。
private final class FirstClickView: NSHostingView<Capsule> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
