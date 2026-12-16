import AppCommon
import AppKit
import Carbon.HIToolbox
import MakkuraCore
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Keys {
        static let restoreOnMouse = "restoreOnMouse"
    }

    private let controller = BlackoutController()
    private let mouse = PhysicalMouseWatcher()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var hotKey: HotKey?
    private var trialTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var mouseAvailable = false
    /// まっくらにした時点までに届いていたマウス入力の数（その場の人のもの／アプリが作ったもの）
    private var inputsAtActivation = (physical: 0, generated: 0)
    private var sync: SettingsSync?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Keys.restoreOnMouse: true])
        Log.write("起動しました（\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "開発版")、版 \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")）")
        AppCommon.configure(
            AppIdentity(
                displayName: "まっくら", appBundleName: "Makkura.app", assetName: "Makkura.zip",
                supportFolderName: "Makkura", settingsName: "Makkura"
            ),
            log: Log.write
        )

        controller.log = Log.write
        controller.onChange = { [weak self] in self?.refreshIcon() }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshIcon()

        controller.recoverIfNeeded()
        controller.prepare()

        hotKey = HotKey(keyCode: kVK_ANSI_B, modifiers: controlKey | optionKey | cmdKey) { [weak self] in
            self?.toggle(reason: "ショートカット")
        }
        if hotKey == nil { Log.write("ショートカット（⌃⌥⌘B）を登録できませんでした") }

        mouse.onActivity = { [weak self] in self?.physicalMouseMoved() }
        mouseAvailable = mouse.start()
        Log.write("マウスの見張り：\(mouseAvailable ? "できる" : "macOS に断られた")")

        // kill やログアウトで終わるときも、モニターを点けてから終わる
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }

        startSync()
        Updater.shared.start()
    }

    /// 「マウスを動かしたら元に戻す」を、iCloud Drive でほかの Mac と同じにする
    private func startSync() {
        let sync = SettingsSync(
            snapshot: {
                try? JSONEncoder().encode(SyncedSettings(restoreOnMouse: UserDefaults.standard.bool(forKey: Keys.restoreOnMouse)))
            },
            apply: { data in
                let settings = try JSONDecoder().decode(SyncedSettings.self, from: data)
                UserDefaults.standard.set(settings.restoreOnMouse, forKey: Keys.restoreOnMouse)
                Log.write("「マウスを動かしたら元に戻す」を\(settings.restoreOnMouse ? "オン" : "オフ")にしました（設定の同期・読み込み）")
            },
            // 初期値（オン）のままなら、初めて同期するときに聞かずに iCloud の設定を使う
            isPristine: { UserDefaults.standard.bool(forKey: Keys.restoreOnMouse) }
        )
        sync.start()
        self.sync = sync
    }

    /// iCloud Drive の「Mac アプリの設定/Makkura.json」に置く設定（どの Mac でも同じにしてよいもの。「ログイン時に開く」は Mac ごと）
    private struct SyncedSettings: Codable {
        var restoreOnMouse: Bool
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.shutdown()
        Log.write("終了しました")
        Log.flush()
    }

    /// もう一度開かれたら（Spotlight など）、メニューを開いて見せる
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem.button?.performClick(nil)
        return false
    }

    /// makkura://on・off・toggle・trial?seconds=30 で外から切り替える
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "makkura" {
            switch url.host {
            case "on": if !controller.isActive { toggle(reason: "URL") }
            case "off": if controller.isActive { toggle(reason: "URL") }
            case "toggle": toggle(reason: "URL")
            case "trial":
                let seconds = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first { $0.name == "seconds" }?.value.flatMap(TimeInterval.init)
                trial(seconds: min(max(seconds ?? 30, 5), 3600))
            default: Log.write("分からない URL です：\(url.absoluteString)")
            }
        }
    }

    // MARK: - メニュー

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let toggle = item(controller.isActive ? "元に戻す" : "まっくらにする", #selector(toggleFromMenu), key: "b")
        toggle.keyEquivalentModifierMask = [.control, .option, .command]
        menu.addItem(toggle)
        if !controller.isActive { menu.addItem(item("30秒だけ試す", #selector(trialFromMenu))) }

        menu.addItem(.separator())
        for row in controller.rows {
            let line = NSMenuItem(title: "\(row.name)：\(BlackoutController.describe(row.status))", action: nil, keyEquivalent: "")
            line.isEnabled = false
            menu.addItem(line)
        }

        menu.addItem(.separator())
        let restore = item("マウスを動かしたら元に戻す", #selector(toggleRestoreOnMouse))
        restore.state = mouseAvailable && UserDefaults.standard.bool(forKey: Keys.restoreOnMouse) ? .on : .off
        if !mouseAvailable { restore.action = nil }
        menu.addItem(restore)
        let login = item("ログイン時に開く", #selector(toggleLoginItem))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item("記録を見る", #selector(openLog)))

        menu.addItem(.separator())
        if let syncItem = AppCommonMenu.syncItem() { menu.addItem(syncItem) }
        menu.addItem(AppCommonMenu.updateItem())

        menu.addItem(.separator())
        menu.addItem(item("まっくらを終了", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func refreshIcon() {
        let image = NSImage(systemSymbolName: controller.isActive ? "moon.fill" : "moon",
                            accessibilityDescription: controller.isActive ? "まっくら（モニターを消しています）" : "まっくら")
        image?.isTemplate = true
        statusItem.button?.image = image
        // アイコンにはヒント（toolTip）を付けない。macOS 27.2 では、メニューバーのアイコンのヒントが画面に残り、付け直すとポインターの位置へ移って、画面の途中に出たままになることがあるため
        // ⌃⌥⌘B は、メニューの「まっくらにする」に出ている
    }

    // MARK: - 操作

    @objc private func toggleFromMenu() {
        toggle(reason: "メニュー")
    }

    @objc private func trialFromMenu() {
        trial(seconds: 30)
    }

    @objc private func toggleRestoreOnMouse() {
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: Keys.restoreOnMouse), forKey: Keys.restoreOnMouse)
        sync?.localDidChange()
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            Log.write("「ログイン時に開く」を切り替えられませんでした：\(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = "「ログイン時に開く」を切り替えられませんでした"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(Log.url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func toggle(reason: String) {
        trialTimer?.invalidate()
        trialTimer = nil
        if controller.isActive {
            deactivate(reason: reason)
        } else {
            activate()
        }
    }

    private func activate() {
        controller.activate()
        // 切り替えた直後は、まだ手がマウスを動かしていることがあるので、いったん止まってから見張る
        mouse.waitForStillness()
        inputsAtActivation = (mouse.physicalEvents, mouse.generatedEvents)
    }

    /// 元に戻す。あとで原因を確かめられるように、まっくらの間に届いたマウス入力の数も記録に残す
    private func deactivate(reason: String) {
        let physical = mouse.physicalEvents - inputsAtActivation.physical
        let generated = mouse.generatedEvents - inputsAtActivation.generated
        controller.deactivate(reason: "\(reason)。まっくらの間のマウス入力：その場のもの\(physical)件、アプリが作ったもの\(generated)件")
    }

    /// 決めた秒数だけまっくらにして、自動で元に戻す（はじめて試すとき用）
    private func trial(seconds: TimeInterval) {
        guard !controller.isActive else { return }
        activate()
        Log.write("\(Int(seconds))秒たったら自動で元に戻します")
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            // RunLoop.main に入れたタイマーなので、メインスレッドで呼ばれる
            MainActor.assumeIsolated {
                self?.trialTimer = nil
                self?.deactivate(reason: "お試しの時間切れ")
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trialTimer = timer
    }

    private func physicalMouseMoved() {
        guard controller.isActive, UserDefaults.standard.bool(forKey: Keys.restoreOnMouse) else { return }
        trialTimer?.invalidate()
        trialTimer = nil
        deactivate(reason: "マウスが動いた")
    }
}
