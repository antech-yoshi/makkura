import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MakkuraCore

// モニターごとの効き方を調べるためのコマンド。どの実験も、決めた秒数がたつと自分で元に戻す。

setvbuf(stdout, nil, _IOLBF, 0)

let arguments = Array(CommandLine.arguments.dropFirst())
let started = Date()

func log(_ text: String) {
    print(String(format: "[%5.1f秒] ", Date().timeIntervalSince(started)) + text)
}

func fail(_ text: String) -> Never {
    print(text)
    exit(1)
}

/// 番号（1から）か、名前の一部でディスプレイを選ぶ
func pick(_ selector: String, in displays: [DisplayInfo] = DisplayCatalog.current()) -> DisplayInfo {
    if let number = Int(selector), displays.indices.contains(number - 1) { return displays[number - 1] }
    if let found = displays.first(where: { $0.name.localizedCaseInsensitiveContains(selector) }) { return found }
    fail("ディスプレイ「\(selector)」が見つかりません。")
}

func describe(_ result: DDCLink.ReadResult) -> String {
    switch result {
    case let .value(current, maximum): "\(current)（最大\(maximum)）"
    case .unsupported: "対応していない"
    case .noResponse: "返事なし"
    }
}

/// macOS から見たディスプレイの状態
func state(of id: CGDirectDisplayID) -> String {
    var count: UInt32 = 0
    CGGetOnlineDisplayList(0, nil, &count)
    let flags = [
        CGDisplayIsOnline(id) != 0 ? "つながっている" : "外れた",
        CGDisplayIsActive(id) != 0 ? "描画中" : "描画なし",
        CGDisplayIsAsleep(id) != 0 ? "スリープ" : "起きている",
    ]
    return flags.joined(separator: "・") + "（全\(count)台）"
}

/// スクリーンショットを撮り、全体の明るさの平均（0〜255）を返す
func screenshotBrightness(displayNumber: Int, path: String) -> Double? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-x", "-D", String(displayNumber), path]
    guard (try? process.run()) != nil else { return nil }
    process.waitUntilExit()
    guard process.terminationStatus == 0,
          let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    let width = 96, height = 54
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(
        data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    var total = 0
    for index in stride(from: 0, to: pixels.count, by: 4) {
        total += Int(pixels[index]) + Int(pixels[index + 1]) + Int(pixels[index + 2])
    }
    return Double(total) / Double(width * height * 3)
}

func hex(_ text: String) -> UInt8 {
    guard let value = UInt8(text.replacingOccurrences(of: "0x", with: ""), radix: 16) else { fail("16進数で指定してください：\(text)") }
    return value
}

switch arguments.first {
case "list":
    // つながっているディスプレイと、モニター本体のいまの設定
    for (index, display) in DisplayCatalog.current().enumerated() {
        print("\(index + 1). \(display.name)\(display.isMain ? "（メイン）" : "")  id=\(display.id)  \(state(of: display.id))")
        guard let ddc = display.ddc else {
            print("   モニター本体への命令：使えない")
            continue
        }
        print("   明るさ：\(describe(ddc.read(VCP.brightness)))")
        print("   コントラスト：\(describe(ddc.read(VCP.contrast)))")
        print("   電源の状態：\(describe(ddc.read(VCP.powerMode)))")
        print("   入力：\(describe(ddc.read(VCP.inputSource)))")
        if arguments.contains("--caps") {
            print("   対応している項目：\(ddc.capabilities() ?? "読めない")")
        }
    }

case "get":
    guard arguments.count >= 3 else { fail("使い方：get <ディスプレイ> <項目(16進)>") }
    guard let ddc = pick(arguments[1]).ddc else { fail("このディスプレイには命令を送れません。") }
    print(describe(ddc.read(hex(arguments[2]))))

case "set":
    guard arguments.count >= 4, let value = Int(arguments[3]) else { fail("使い方：set <ディスプレイ> <項目(16進)> <値>") }
    guard let ddc = pick(arguments[1]).ddc else { fail("このディスプレイには命令を送れません。") }
    print(ddc.write(hex(arguments[2]), value) ? "送りました" : "送れませんでした")

case "gamma":
    // 絵だけを黒くして、その間もスクリーンショットが普通に撮れるかを見る
    guard arguments.count >= 3, let seconds = Double(arguments[2]) else { fail("使い方：gamma <ディスプレイ> <秒> [スクリーンショットの置き場所]") }
    let displays = DisplayCatalog.current()
    let target = pick(arguments[1], in: displays)
    let number = (displays.firstIndex { $0.id == target.id } ?? 0) + 1
    let folder = arguments.count >= 4 ? arguments[3] : nil
    let curtain = GammaCurtain()
    if let folder {
        log("黒くする前のスクリーンショットの明るさ：\(screenshotBrightness(displayNumber: number, path: folder + "/before.png").map { String(format: "%.1f", $0) } ?? "撮れない")")
    }
    log("\(target.name) の絵を黒くします：\(curtain.blackOut(target.id) ? "成功" : "失敗")")
    var shot = false
    while Date().timeIntervalSince(started) < seconds {
        usleep(500_000)
        log("黒のまま：\(curtain.isBlack(target.id) ? "はい" : "いいえ（戻された）")  \(state(of: target.id))")
        if let folder, !shot {
            shot = true
            log("黒い間のスクリーンショットの明るさ：\(screenshotBrightness(displayNumber: number, path: folder + "/during.png").map { String(format: "%.1f", $0) } ?? "撮れない")")
        }
    }
    curtain.restore(target.id)
    log("元に戻しました")

case "power-test":
    // モニターを電源の命令で消し、その間も Mac から「つながったまま」に見えるかを調べる
    guard arguments.count >= 4, let value = Int(arguments[2]), let seconds = Double(arguments[3]) else {
        fail("使い方：power-test <ディスプレイ> <電源の状態(2〜5)> <秒> [スクリーンショットの置き場所]")
    }
    let displays = DisplayCatalog.current()
    let target = pick(arguments[1], in: displays)
    guard let ddc = target.ddc else { fail("このディスプレイには命令を送れません。") }
    let number = (displays.firstIndex { $0.id == target.id } ?? 0) + 1
    let folder = arguments.count >= 5 ? arguments[4] : nil
    if let folder {
        log("消す前のスクリーンショットの明るさ：\(screenshotBrightness(displayNumber: number, path: folder + "/power-before.png").map { String(format: "%.1f", $0) } ?? "撮れない")")
    }
    log("\(target.name)：はじめの電源の状態 = \(describe(ddc.read(VCP.powerMode)))、\(state(of: target.id))")
    log("電源の状態を \(value) にします：\(ddc.write(VCP.powerMode, value) ? "送った" : "送れなかった")")
    let testStarted = Date()
    var shot = false
    while Date().timeIntervalSince(testStarted) < seconds {
        usleep(600_000)
        log("\(state(of: target.id))  電源の状態 = \(describe(ddc.read(VCP.powerMode)))")
        if let folder, !shot, Date().timeIntervalSince(testStarted) > 3 {
            shot = true
            log("消えている間のスクリーンショットの明るさ：\(screenshotBrightness(displayNumber: number, path: folder + "/power-during.png").map { String(format: "%.1f", $0) } ?? "撮れない")")
        }
    }
    log("元に戻します（電源の状態 = 1）")
    var recovered = false
    for attempt in 1...12 {
        // つなぎ直しが起きると前の口は使えなくなるので、毎回探し直す
        let link = DisplayCatalog.current().first { $0.key == target.key }?.ddc ?? ddc
        link.write(VCP.powerMode, PowerMode.on)
        usleep(900_000)
        let reading = link.read(VCP.powerMode)
        log("  \(attempt)回目：\(state(of: target.id))  電源の状態 = \(describe(reading))")
        if case .value(current: PowerMode.on, maximum: _) = reading {
            recovered = true
            break
        }
    }
    log(recovered ? "戻りました" : "命令では戻せませんでした（モニターの電源ボタンを押してください）")

case "mouse-test":
    // 「その場の人がマウスを動かした」ことだけを拾えるかを調べる。途中で、このコマンドが作ったマウス移動を30回送る
    guard arguments.count >= 2, let seconds = Double(arguments[1]) else { fail("使い方：mouse-test <秒>") }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let watcher = PhysicalMouseWatcher()
    var fired = 0
    watcher.onActivity = {
        fired += 1
        log("人がいると判定しました（\(fired)回目。その場の入力 \(watcher.physicalEvents)件、作られた入力 \(watcher.generatedEvents)件）")
    }
    log("見張りの開始：\(watcher.start() ? "できた" : "できなかった")")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        guard let origin = CGEvent(source: nil)?.location else { return }
        for step in 0..<30 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.03) {
                let point = CGPoint(x: origin.x + (step == 29 ? 0 : CGFloat(step % 2) * 2), y: origin.y)
                CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
            }
        }
        log("作ったマウス移動を30回（約1秒かけて）送ります")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        log("判定した回数：\(fired)回（その場の入力 \(watcher.physicalEvents)件、作られた入力 \(watcher.generatedEvents)件）")
        exit(0)
    }
    application.run()

case "shot":
    // スクリーンショットを撮って、全体の明るさ（0〜255）を出す
    guard arguments.count >= 3, let number = Int(arguments[1]) else { fail("使い方：shot <ディスプレイの番号> <保存先>") }
    print(screenshotBrightness(displayNumber: number, path: arguments[2]).map { String(format: "明るさ %.1f", $0) } ?? "撮れない")

case "key-test":
    // アプリのショートカット（⌃⌥⌘B）を、リモート操作のアプリと同じやり方で作って送る
    let source = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: source, virtualKey: 0x0B, keyDown: down)
        event?.flags = [.maskControl, .maskAlternate, .maskCommand]
        event?.post(tap: .cghidEventTap)
        usleep(50_000)
    }
    print("⌃⌥⌘B を送りました")

case "esc":
    // 開いたままのメニューを閉じる（Esc を作って送る）
    for down in [true, false] {
        CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 0x35, keyDown: down)?.post(tap: .cghidEventTap)
        usleep(50_000)
    }

case "event-test":
    // マウスの入力が「その場の人」か「アプリが作ったもの」かを見分けられるかを調べる。
    // 途中で1回、このコマンド自身が「動かさないマウス移動」を作って送る。
    guard arguments.count >= 2, let seconds = Double(arguments[1]) else { fail("使い方：event-test <秒>") }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    var counts: [Int64: Int] = [:]
    let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .leftMouseDragged]) { event in
        guard let source = event.cgEvent else { return }
        counts[source.getIntegerValueField(.eventSourceUnixProcessID), default: 0] += 1
    }
    log("見張りの開始：\(monitor != nil ? "できた" : "できなかった")（このコマンドの番号 = \(ProcessInfo.processInfo.processIdentifier)）")
    func post(_ point: CGPoint) {
        CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        guard let origin = CGEvent(source: nil)?.location else { return }
        // 2ドットだけ右へ動かして、すぐ戻す
        post(CGPoint(x: origin.x + 2, y: origin.y))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let moved = CGEvent(source: nil)?.location
            post(origin)
            log("作ったマウス移動を送りました：ポインターは\(moved == origin ? "動かなかった（送る許可がない）" : "動いた")")
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        if counts.isEmpty { log("何も届きませんでした") }
        for (pid, count) in counts.sorted(by: { $0.key < $1.key }) {
            log("作ったアプリの番号 \(pid)：\(count)件\(pid == 0 ? "（その場の人の入力）" : "")")
        }
        exit(0)
    }
    application.run()

default:
    print("""
    使い方：
      list [--caps]                                つながっているディスプレイと、いまの設定
      get <ディスプレイ> <項目(16進)>               モニター本体の設定を読む
      set <ディスプレイ> <項目(16進)> <値>          モニター本体の設定を書く
      gamma <ディスプレイ> <秒> [置き場所]          絵だけを黒くする実験
      power-test <ディスプレイ> <状態(2〜5)> <秒>   電源の命令で消す実験
      mouse-test <秒>                              直接つながったマウスの見張りの実験
      event-test <秒>                              入力が人のものか、アプリが作ったものかを見分ける実験
      shot <番号> <保存先>                          スクリーンショットの明るさ
      key-test                                     アプリのショートカット（⌃⌥⌘B）を作って送る
    ディスプレイは、list の番号か名前の一部で選ぶ。
    """)
}
