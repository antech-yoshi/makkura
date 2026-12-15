import AppKit
import CPrivate
import CoreGraphics
import Foundation
import IOKit

/// Mac につながっているディスプレイ1台ぶんの情報
public struct DisplayInfo {
    public let id: CGDirectDisplayID
    public let name: String
    public let vendor: UInt32
    public let model: UInt32
    public let serial: UInt32
    public let isBuiltin: Bool
    public let isMain: Bool
    /// モニター本体に命令を送る口（内蔵ディスプレイや、命令が通らないつなぎ方では nil）
    public let ddc: DDCLink?

    /// 設定を覚えておくための名前（同じモニターなら、つなぎ直しても変わらない）
    public var key: String { "\(vendor)-\(model)-\(serial)" }
}

public enum DisplayCatalog {
    /// いま Mac につながっているディスプレイ（メインが先頭）
    public static func current() -> [DisplayInfo] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        var monitors = ExternalMonitor.all()
        return ids.prefix(Int(count)).map { id in
            let vendor = CGDisplayVendorNumber(id)
            let model = CGDisplayModelNumber(id)
            let serial = CGDisplaySerialNumber(id)
            let builtin = CGDisplayIsBuiltin(id) != 0
            // 同じ機種が2台あるときのために、製造番号まで合うものを優先する
            let index = monitors.firstIndex { $0.vendor == vendor && $0.model == model && $0.serial == serial }
                ?? monitors.firstIndex { $0.vendor == vendor && $0.model == model }
            let monitor = builtin ? nil : index.map { monitors.remove(at: $0) }
            return DisplayInfo(
                id: id,
                name: screenName(id) ?? monitor?.name ?? (builtin ? "内蔵ディスプレイ" : "ディスプレイ \(id)"),
                vendor: vendor,
                model: model,
                serial: serial,
                isBuiltin: builtin,
                isMain: CGDisplayIsMain(id) != 0,
                ddc: monitor.map { DDCLink(service: $0.service) }
            )
        }
    }

    private static func screenName(_ id: CGDirectDisplayID) -> String? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }?.localizedName
    }
}

/// 外付けモニターと話す口と、そのモニターがどれかを見分ける情報
struct ExternalMonitor {
    let service: CFTypeRef
    let vendor: UInt32
    let model: UInt32
    let serial: UInt32
    let name: String?

    static func all() -> [ExternalMonitor] {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [ExternalMonitor] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard property(entry, "Location") as? String == "External",
                  let service = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)
            else { continue }
            let attributes = productAttributes(near: entry)
            let name = attributes?["ProductName"] as? String
            if let edid = edid(of: service) {
                result.append(ExternalMonitor(service: service, vendor: edid.vendor, model: edid.model, serial: edid.serial, name: name))
            } else if let attributes,
                      let vendor = attributes["LegacyManufacturerID"] as? Int,
                      let model = attributes["ProductID"] as? Int {
                let serial = attributes["SerialNumber"] as? Int ?? 0
                result.append(ExternalMonitor(service: service, vendor: UInt32(vendor), model: UInt32(model), serial: UInt32(truncatingIfNeeded: serial), name: name))
            }
        }
        return result
    }

    /// モニターが名乗る情報（EDID）から、メーカー・機種・製造番号を取り出す
    private static func edid(of service: CFTypeRef) -> (vendor: UInt32, model: UInt32, serial: UInt32)? {
        var unmanaged: Unmanaged<CFData>?
        guard IOAVServiceCopyEDID(service, &unmanaged) == KERN_SUCCESS,
              let data = unmanaged?.takeRetainedValue() as Data?, data.count >= 16
        else { return nil }
        let bytes = [UInt8](data.prefix(16)).map(UInt32.init)
        return (bytes[8] << 8 | bytes[9], bytes[11] << 8 | bytes[10], bytes[12] | bytes[13] << 8 | bytes[14] << 16 | bytes[15] << 24)
    }

    /// 同じ出力系統（dispext0 など）に登録されている、モニターの製品情報
    private static func productAttributes(near entry: io_registry_entry_t) -> [String: Any]? {
        // 親の名前は「dispext0:dcpav-service-epic:0」のような形で、先頭が出力系統の名前になっている
        var parent = io_registry_entry_t()
        guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(parent) }
        var nameBuffer = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetName(parent, &nameBuffer)
        guard let pipe = String(cString: nameBuffer).split(separator: ":").first, pipe.hasPrefix("dispext") else { return nil }
        let device = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching(String(pipe)))
        guard device != 0 else { return nil }
        defer { IOObjectRelease(device) }
        let attributes = IORegistryEntrySearchCFProperty(
            device, kIOServicePlane, "DisplayAttributes" as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively)
        ) as? [String: Any]
        return attributes?["ProductAttributes"] as? [String: Any]
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
