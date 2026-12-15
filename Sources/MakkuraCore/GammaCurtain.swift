import CoreGraphics
import Foundation

/// 色の補正（ガンマ）を書き換えて、モニターに出る絵だけを真っ黒にする。
/// 画面の取り込み（スクリーンショットやリモート操作の映像）は、補正の前の絵なので黒くならない。
/// 書き換えはこのアプリが動いている間だけ有効で、終了すると macOS が元に戻す。
public final class GammaCurtain {
    private struct Table {
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]
    }

    private var saved: [CGDirectDisplayID: Table] = [:]

    public init() {}

    @discardableResult
    public func blackOut(_ id: CGDirectDisplayID) -> Bool {
        if saved[id] == nil, let table = table(of: id) { saved[id] = table }
        return CGSetDisplayTransferByFormula(id, 0, 0, 1, 0, 0, 1, 0, 0, 1) == .success
    }

    /// 補正が黒のままか（ほかのアプリや macOS に戻されていないか）
    public func isBlack(_ id: CGDirectDisplayID) -> Bool {
        guard let table = table(of: id) else { return false }
        return (table.red + table.green + table.blue).allSatisfy { $0 == 0 }
    }

    public func restore(_ id: CGDirectDisplayID) {
        guard let table = saved.removeValue(forKey: id) else { return }
        let applied = CGSetDisplayTransferByTable(id, UInt32(table.red.count), table.red, table.green, table.blue) == .success
        if !applied || saved.isEmpty { CGDisplayRestoreColorSyncSettings() }
    }

    public func restoreAll() {
        saved.removeAll()
        CGDisplayRestoreColorSyncSettings()
    }

    private func table(of id: CGDirectDisplayID) -> Table? {
        let capacity = CGDisplayGammaTableCapacity(id)
        guard capacity > 0 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red
        var blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, capacity, &red, &green, &blue, &count) == .success, count > 0 else { return nil }
        return Table(red: Array(red.prefix(Int(count))), green: Array(green.prefix(Int(count))), blue: Array(blue.prefix(Int(count))))
    }
}
