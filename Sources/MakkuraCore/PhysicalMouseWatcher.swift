import AppKit

/// その場にいる人がマウスやトラックパッドを動かしたことを知らせる。
/// リモート操作のアプリなどが作った入力には「作ったアプリの番号」が付くので、付いていないものだけを数える。
/// 許可は要らない（キーボードの入力は、許可がないと見られないので数えない）。
public final class PhysicalMouseWatcher {
    public var onActivity: (() -> Void)?
    /// 届いた入力の数（調査用）：その場の人のもの／アプリが作ったもの
    public private(set) var physicalEvents = 0
    public private(set) var generatedEvents = 0

    private var monitor: Any?
    private var detector = PresenceDetector()

    public init() {}

    /// 次に知らせるのは、マウスがいったん2秒止まってからにする（まっくらにした直後に呼ぶ）
    public func waitForStillness() {
        detector.waitForStillness(at: ProcessInfo.processInfo.systemUptime)
    }

    /// 見張りを始める。始められなかったら false
    @discardableResult
    public func start() -> Bool {
        guard monitor == nil else { return true }
        let events: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown,
        ]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            self?.handle(event)
        }
        return monitor != nil
    }

    private func handle(_ event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == 0 else {
            generatedEvents += 1
            return
        }
        physicalEvents += 1
        let input: PresenceDetector.Input = [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) ? .click : .move
        if detector.register(input, at: ProcessInfo.processInfo.systemUptime) { onActivity?() }
    }
}
