@testable import MakkuraCore
import XCTest

final class PresenceDetectorTests: XCTestCase {
    /// 決めた間隔でマウスを動かし続け、最初に「人がいる」と判定された時刻を返す
    private func firstDetection(_ detector: inout PresenceDetector, from start: TimeInterval, for duration: TimeInterval, every step: TimeInterval = 0.01) -> TimeInterval? {
        var time = start
        while time <= start + duration {
            if detector.register(.move, at: time) { return time }
            time += step
        }
        return nil
    }

    func testSustainedMovementIsDetectedAfterAboutHalfASecond() throws {
        var detector = PresenceDetector()
        let detected = try XCTUnwrap(firstDetection(&detector, from: 100, for: 2))
        XCTAssertEqual(detected, 100.4, accuracy: 0.02)
    }

    /// 机の振動のような、一瞬だけの動きでは判定しない
    func testShortBurstIsIgnored() {
        var detector = PresenceDetector()
        XCTAssertNil(firstDetection(&detector, from: 100, for: 0.2, every: 0.005))
    }

    /// 動きが続いていても、数が少なければ判定しない
    func testSparseMovementIsIgnored() {
        var detector = PresenceDetector()
        XCTAssertNil(firstDetection(&detector, from: 100, for: 5, every: 0.1))
    }

    func testClickIsDetectedAtOnce() {
        var detector = PresenceDetector()
        XCTAssertTrue(detector.register(.click, at: 100))
    }

    /// まっくらにした直後から動かし続けている間は、判定しない
    func testMovementContinuingAfterBlackoutIsIgnored() {
        var detector = PresenceDetector()
        _ = detector.register(.move, at: 99.9)
        detector.waitForStillness(at: 100)
        XCTAssertNil(firstDetection(&detector, from: 100.5, for: 10))
        XCTAssertFalse(detector.register(.click, at: 111))
    }

    /// いったん2秒止まれば、そのあとの動きで判定する
    func testMovementAfterStillnessIsDetected() throws {
        var detector = PresenceDetector()
        detector.waitForStillness(at: 100)
        XCTAssertNil(firstDetection(&detector, from: 100.5, for: 1))
        let detected = try XCTUnwrap(firstDetection(&detector, from: 104, for: 2))
        XCTAssertEqual(detected, 104.4, accuracy: 0.02)
    }

    /// 何時間も触らずに戻ってきたときは、最初のクリックで判定する
    func testClickAfterLongAbsenceIsDetected() {
        var detector = PresenceDetector()
        detector.waitForStillness(at: 100)
        XCTAssertTrue(detector.register(.click, at: 3700))
    }

    /// 止まっていた時間が2秒に足りなければ、まだ判定しない
    func testPauseShorterThanTwoSecondsDoesNotCount() {
        var detector = PresenceDetector()
        detector.waitForStillness(at: 100)
        XCTAssertFalse(detector.register(.click, at: 101.5))
        XCTAssertFalse(detector.register(.click, at: 103))
        XCTAssertTrue(detector.register(.click, at: 105.1))
    }
}
