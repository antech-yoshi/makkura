import CPrivate
import Foundation
import IOKit

/// モニター本体の設定項目（VCP コード）のうち、このアプリで使うもの
public enum VCP {
    public static let brightness: UInt8 = 0x10
    public static let contrast: UInt8 = 0x12
    public static let inputSource: UInt8 = 0x60
    public static let powerMode: UInt8 = 0xD6
}

/// 電源の状態（VCP 0xD6）に書く値
public enum PowerMode {
    public static let on = 1
    public static let standby = 2
    public static let suspend = 3
    public static let off = 4
    public static let hardOff = 5
}

/// モニター本体に DDC/CI の命令を送る口（Apple シリコンの Mac の外付けモニター向け）
public final class DDCLink {
    public enum ReadResult: Equatable {
        case value(current: Int, maximum: Int)
        /// モニターは答えたが、その項目には対応していない
        case unsupported
        /// モニターから答えが返ってこない
        case noResponse
    }

    private let service: CFTypeRef
    private let lock = NSLock()
    /// 読み取りの要求に付けるチェックサムの数え方。機種によって通る形が違うので、通った方を覚えておく
    private var requestSeed: UInt8?

    init(service: CFTypeRef) {
        self.service = service
    }

    /// 項目に値を書く。モニターは書き込みに返事をしないので、true は「送れた」ことしか表さない
    @discardableResult
    public func write(_ code: UInt8, _ value: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var packet: [UInt8] = [0x84, 0x03, code, UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        packet.append(packet.reduce(0x6E ^ 0x51, ^))
        var sent = false
        // 1回では取りこぼすモニターがあるので、2回送る
        for _ in 0..<2 {
            usleep(10_000)
            if IOAVServiceWriteI2C(service, 0x37, 0x51, &packet, UInt32(packet.count)) == KERN_SUCCESS { sent = true }
        }
        // 次の命令まで間を空ける（DDC/CI の決まり）
        usleep(50_000)
        return sent
    }

    public func read(_ code: UInt8) -> ReadResult {
        lock.lock()
        defer { lock.unlock() }
        for seed in seeds {
            for _ in 0..<3 {
                guard let reply = exchange([0x82, 0x01, code], seed: seed, replyLength: 11, wait: 50_000),
                      reply[0..<10].reduce(0x50, ^) == reply[10], reply[2] == 0x02, reply[4] == code
                else {
                    usleep(30_000)
                    continue
                }
                requestSeed = seed
                guard reply[3] == 0 else { return .unsupported }
                return .value(current: Int(reply[8]) << 8 | Int(reply[9]), maximum: Int(reply[6]) << 8 | Int(reply[7]))
            }
        }
        return .noResponse
    }

    /// モニターが対応している項目の一覧（機能の文字列）。長いので数秒かかる
    public func capabilities() -> String? {
        lock.lock()
        defer { lock.unlock() }
        var bytes: [UInt8] = []
        var offset = 0
        for _ in 0..<64 {
            guard let fragment = capabilitiesFragment(at: offset) else {
                return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self) + "…（途中まで）"
            }
            if fragment.isEmpty { break }
            bytes += fragment
            offset += fragment.count
        }
        return String(decoding: bytes.filter { $0 != 0 }, as: UTF8.self)
    }

    private var seeds: [UInt8] {
        // 規格どおり（送り先と送り元の両方を含める）を先に試し、だめなら送り先だけの形を試す
        requestSeed.map { [$0] } ?? [0x6E ^ 0x51, 0x6E]
    }

    private func capabilitiesFragment(at offset: Int) -> [UInt8]? {
        for seed in seeds {
            for _ in 0..<4 {
                guard let reply = exchange([0x83, 0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)], seed: seed, replyLength: 38, wait: 70_000) else {
                    usleep(40_000)
                    continue
                }
                let length = Int(reply[1] & 0x7F)
                guard reply[1] & 0x80 != 0, (3...35).contains(length), reply[2] == 0xE3,
                      reply[0..<(2 + length)].reduce(0x50, ^) == reply[2 + length],
                      Int(reply[3]) << 8 | Int(reply[4]) == offset
                else {
                    usleep(40_000)
                    continue
                }
                requestSeed = seed
                return Array(reply[5..<(2 + length)])
            }
        }
        return nil
    }

    /// 要求を送り、少し待ってから返事を読む
    private func exchange(_ body: [UInt8], seed: UInt8, replyLength: Int, wait: useconds_t) -> [UInt8]? {
        var request = body
        request.append(request.reduce(seed, ^))
        usleep(10_000)
        guard IOAVServiceWriteI2C(service, 0x37, 0x51, &request, UInt32(request.count)) == KERN_SUCCESS else { return nil }
        usleep(wait)
        var reply = [UInt8](repeating: 0, count: replyLength)
        guard IOAVServiceReadI2C(service, 0x37, 0x51, &reply, UInt32(reply.count)) == KERN_SUCCESS else { return nil }
        return reply
    }
}
