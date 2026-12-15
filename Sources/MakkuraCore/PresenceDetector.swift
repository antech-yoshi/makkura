import Foundation

/// マウスの動きから「その場に人がいる」と言えるかを判定する（時刻を渡して使うので、単体で試せる）
struct PresenceDetector {
    enum Input {
        case move
        case click
    }

    /// この時刻より後に、いったん2秒止まるまでは「人がいる」としない
    private var stillnessFrom: TimeInterval?
    private var last = -TimeInterval.infinity
    private var recent: [TimeInterval] = []

    /// まっくらにした直後は、まだ手がマウスを動かしていることがある。いったん止まるのを待ってから数え始める
    mutating func waitForStillness(at time: TimeInterval) {
        stillnessFrom = time
        recent.removeAll()
    }

    /// 入力を1つ受け取り、「人がいる」と判定したら true
    mutating func register(_ input: Input, at time: TimeInterval) -> Bool {
        let previous = max(last, stillnessFrom ?? -.infinity)
        last = time
        if stillnessFrom != nil {
            guard time - previous >= 2 else { return false }
            stillnessFrom = nil
        }
        switch input {
        case .click:
            recent.removeAll()
            return true
        case .move:
            // 机の振動などで一瞬だけ動くことがあるので、0.4秒以上続けて動いたときだけ「人がいる」とみなす
            recent = recent.filter { time - $0 < 1 } + [time]
            guard recent.count >= 15, time - recent[0] >= 0.4 else { return false }
            recent.removeAll()
            return true
        }
    }
}
