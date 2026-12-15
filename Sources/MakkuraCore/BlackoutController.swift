import AppKit
import CoreGraphics
import Foundation

/// つながっているモニターをまとめて「まっくら」にし、元に戻す。
/// モニターは消すが、Mac からは「つながって描画中」のままにするので、画面の取り込み（リモート操作）は続けられる。
public final class BlackoutController {
    /// ディスプレイ1台の状態
    public enum Status: Equatable {
        /// 点いている
        case lit
        /// 切り替えの途中
        case working
        /// 電源の命令で消した（光は出ない）
        case poweredOff
        /// 絵を黒くして、モニター本体の明るさを最低にした（バックライトがわずかに残る）
        case dimmed
        /// 絵を黒くしただけ（モニター本体に命令を送れない）
        case pictureOnly
        /// 命令で点けられなかった
        case stuck
    }

    public struct Row {
        public let key: String
        public let name: String
        public let status: Status
    }

    private enum Keys {
        static let active = "active"
        static let offCandidates = "offCandidates."
        static let brightness = "savedBrightness."
    }

    public private(set) var isActive = false
    /// 状態が変わったときに、メインスレッドで呼ばれる
    public var onChange: (() -> Void)?
    /// 記録の書き先（どのスレッドからも呼ばれる）
    public var log: (String) -> Void = { _ in }

    private let gamma = GammaCurtain()
    /// モニターとのやり取りは待ち時間が長いので、専用の列で順番に行う
    private let queue = DispatchQueue(label: "technology.ansung.Makkura.ddc")
    private let defaults: UserDefaults
    private var displays: [DisplayInfo]
    private var statuses: [String: Status] = [:]
    private var watchdog: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var pendingRefresh: DispatchWorkItem?
    private let flagLock = NSLock()
    private var activeFlag = false

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        displays = DisplayCatalog.current()
        // ディスプレイの構成が変わったときと、スリープから戻ったときに、暗いままかを確かめ直す
        let sources: [(NotificationCenter, Notification.Name)] = [
            (.default, NSApplication.didChangeScreenParametersNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidWakeNotification),
        ]
        for (center, name) in sources {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.screensChanged()
            }
            observers.append((center, observer))
        }
    }

    deinit {
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    public var rows: [Row] {
        displays.map { Row(key: $0.key, name: $0.name, status: statuses[$0.key] ?? .lit) }
    }

    public static func describe(_ status: Status) -> String {
        switch status {
        case .lit: "点灯中"
        case .working: "切り替え中…"
        case .poweredOff: "消灯中"
        case .dimmed: "最低の明るさ（バックライトは残る）"
        case .pictureOnly: "絵だけ黒（モニター本体は操作できない）"
        case .stuck: "点けられなかった（モニターの電源ボタンを押してください）"
        }
    }

    // MARK: - 切り替え

    public func activate() {
        guard !isActive else { return }
        isActive = true
        setActiveFlag(true)
        defaults.set(true, forKey: Keys.active)
        displays = DisplayCatalog.current()
        log("まっくらにします（\(displays.map(\.name).joined(separator: "、"))）")
        // まず絵を黒くする（一瞬で効く）。そのあとモニター本体を消す
        for display in displays {
            gamma.blackOut(display.id)
            statuses[display.key] = .working
        }
        let targets = displays
        queue.async { [weak self] in
            for display in targets { self?.darken(display, known: nil) }
        }
        startWatchdog()
        onChange?()
    }

    public func deactivate(reason: String) {
        guard isActive else { return }
        isActive = false
        setActiveFlag(false)
        watchdog?.invalidate()
        watchdog = nil
        log("元に戻します（\(reason)）")
        gamma.restoreAll()
        displays = DisplayCatalog.current()
        let targets = displays.map { ($0, statuses[$0.key] ?? .lit) }
        for (display, known) in targets where known != .lit { statuses[display.key] = .working }
        queue.async { [weak self] in
            guard let self else { return }
            for (display, known) in targets { self.lightUp(display, known: known) }
            if !self.activeFlagValue { self.defaults.set(false, forKey: Keys.active) }
        }
        onChange?()
    }

    /// 終了の前に、モニターを点け終わるまで待つ
    public func shutdown() {
        guard isActive else { return }
        deactivate(reason: "アプリの終了")
        queue.sync {}
    }

    /// 前回、まっくらのまま終わっていたら（アプリが落ちたなど）、モニターを点け直す
    public func recoverIfNeeded() {
        guard defaults.bool(forKey: Keys.active), !isActive else { return }
        log("前回はまっくらのまま終わっていたので、モニターを点け直します")
        let targets = displays
        for display in targets { statuses[display.key] = .working }
        queue.async { [weak self] in
            guard let self else { return }
            for display in targets { self.lightUp(display, known: .poweredOff) }
            if !self.activeFlagValue { self.defaults.set(false, forKey: Keys.active) }
        }
        onChange?()
    }

    /// 消し方の候補を先に調べておく（数秒かかるので、切り替えのときに待たせない）
    public func prepare() {
        let targets = displays
        queue.async { [weak self] in
            for display in targets {
                guard let self, let link = display.ddc else { continue }
                _ = self.offCandidates(link, display)
            }
        }
    }

    // MARK: - モニターとのやり取り（専用の列の上で動く）

    private func darken(_ display: DisplayInfo, known: Status?) {
        guard activeFlagValue else { return }
        guard let link = display.ddc else { return publish(.pictureOnly, for: display) }
        switch link.read(VCP.powerMode) {
        case .value(current: PowerMode.on, maximum: _):
            if known == .poweredOff { log("\(display.name) が自分で点いたので、消し直します") }
            if turnOff(link, display) {
                publish(.poweredOff, for: display)
            } else {
                publish(dim(link, display) ? .dimmed : .pictureOnly, for: display)
            }
        case .value:
            publish(.poweredOff, for: display)
        case .unsupported:
            publish(dim(link, display) ? .dimmed : .pictureOnly, for: display)
        case .noResponse:
            // 消えている間は返事をしないモニターがある。前に消したものなら、そのままでよい
            if known == .poweredOff { return }
            publish(dim(link, display) ? .dimmed : .pictureOnly, for: display)
        }
    }

    private func turnOff(_ link: DDCLink, _ display: DisplayInfo) -> Bool {
        for value in offCandidates(link, display) {
            link.write(VCP.powerMode, value)
            usleep(1_500_000)
            if case .value(current: PowerMode.on, maximum: _) = link.read(VCP.powerMode) { continue }
            defaults.set([value], forKey: Keys.offCandidates + display.key)
            return true
        }
        return false
    }

    /// 消すときに書く値の候補（4＝オフ、5＝電源ボタンと同じオフ）。モニターが対応を名乗っているものを使う
    private func offCandidates(_ link: DDCLink, _ display: DisplayInfo) -> [Int] {
        if let cached = defaults.array(forKey: Keys.offCandidates + display.key) as? [Int], !cached.isEmpty { return cached }
        guard let listed = Self.offValues(inCapabilities: link.capabilities()) else { return [PowerMode.off, PowerMode.hardOff] }
        defaults.set(listed, forKey: Keys.offCandidates + display.key)
        return listed
    }

    /// 機能の文字列から、電源の状態に書ける「消す」値を取り出す（例：「D6(01 04 05)」→ 4, 5）
    static func offValues(inCapabilities text: String?) -> [Int]? {
        guard let text, let range = text.range(of: #"D6\(([0-9A-Fa-f ]+)\)"#, options: .regularExpression) else { return nil }
        let listed = text[range].dropFirst(3).dropLast().split(separator: " ").compactMap { Int($0, radix: 16) }
        let usable = [PowerMode.off, PowerMode.hardOff, PowerMode.standby, PowerMode.suspend].filter(listed.contains)
        return usable.isEmpty ? nil : usable
    }

    private func dim(_ link: DDCLink, _ display: DisplayInfo) -> Bool {
        guard case let .value(current, _) = link.read(VCP.brightness) else { return false }
        // 戻すときのために元の明るさを覚えておく（アプリが落ちても残るように保存する）
        if defaults.object(forKey: Keys.brightness + display.key) == nil {
            defaults.set(current, forKey: Keys.brightness + display.key)
        }
        link.write(VCP.brightness, 0)
        return true
    }

    private func lightUp(_ display: DisplayInfo, known: Status) {
        guard let link = display.ddc else { return publish(.lit, for: display) }
        var awake = ![.poweredOff, .working, .stuck].contains(known)
        for _ in 0..<15 where !awake {
            // 点け終わる前にもう一度「まっくら」にされたら、点けるのをやめる
            if activeFlagValue { return }
            switch link.read(VCP.powerMode) {
            case .value(current: PowerMode.on, maximum: _), .unsupported:
                awake = true
            case .value, .noResponse:
                link.write(VCP.powerMode, PowerMode.on)
                usleep(900_000)
            }
        }
        if let saved = defaults.object(forKey: Keys.brightness + display.key) as? Int {
            link.write(VCP.brightness, saved)
            defaults.removeObject(forKey: Keys.brightness + display.key)
        }
        publish(awake ? .lit : .stuck, for: display)
    }

    private func publish(_ status: Status, for display: DisplayInfo) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // 元に戻したあとに届いた「暗くした」という結果は、古いので捨てる
            if !self.isActive, [.poweredOff, .dimmed, .pictureOnly].contains(status) { return }
            if self.statuses[display.key] != status { self.log("\(display.name)：\(Self.describe(status))") }
            self.statuses[display.key] = status
            self.onChange?()
        }
    }

    // MARK: - 見張り

    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    /// まっくらの間、ほかのアプリや macOS に戻されていないか、モニターが自分で点いていないかを確かめる
    private func tick() {
        guard isActive else { return }
        for display in displays where !gamma.isBlack(display.id) {
            log("\(display.name) の絵が元に戻されていたので、黒くし直しました")
            gamma.blackOut(display.id)
        }
        let targets = displays.map { ($0, statuses[$0.key]) }
        queue.async { [weak self] in
            for (display, known) in targets where known == .poweredOff { self?.darken(display, known: known) }
        }
    }

    private func screensChanged() {
        // 解像度が変わると絵の黒が外れることがあるので、絵はすぐ黒くし直す
        if isActive {
            for display in displays where !gamma.isBlack(display.id) { gamma.blackOut(display.id) }
        }
        // モニター本体は、つなぎ直しの途中で何度も通知が届くので、落ち着いてから1回だけ調べる
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshDisplays() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func refreshDisplays() {
        let before = Set(displays.map(\.key))
        displays = DisplayCatalog.current()
        defer { onChange?() }
        guard isActive else { return }
        if Set(displays.map(\.key)) != before {
            log("ディスプレイの構成が変わりました（\(displays.map(\.name).joined(separator: "、"))）")
        }
        // 新しくつながったモニターや、つなぎ直されたモニターも暗くする
        for display in displays where !gamma.isBlack(display.id) { gamma.blackOut(display.id) }
        let targets = displays.map { ($0, statuses[$0.key]) }
        queue.async { [weak self] in
            for (display, known) in targets { self?.darken(display, known: known) }
        }
    }

    private var activeFlagValue: Bool {
        flagLock.lock()
        defer { flagLock.unlock() }
        return activeFlag
    }

    private func setActiveFlag(_ value: Bool) {
        flagLock.lock()
        activeFlag = value
        flagLock.unlock()
    }
}
