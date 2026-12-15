@testable import MakkuraCore
import XCTest

final class CapabilitiesTests: XCTestCase {
    /// 実機（DELL S2725QC）が返した文字列：オフ（4）と電源ボタンのオフ（5）の両方に対応
    func testDellOffersOffThenHardOff() {
        let text = "(prot(monitor)type(LCD)model(S2725QC)cmds(01 02 03 07 0C E3 F3)vcp(02 04 05 08 10 12 14(01 05 08 0B 0C) 16 18 1A 52 60(1B 11 12 ) 62(FF FE) CC(02 0A 03 04 0E 09 0D 06 ) D6(01 04 05) DC(00 03 05 ) DF)mccs_ver(2.1))"
        XCTAssertEqual(BlackoutController.offValues(inCapabilities: text), [4, 5])
    }

    /// 実機（BenQ GC2870）が返した文字列：電源ボタンのオフ（5）だけに対応
    func testBenQOffersHardOffOnly() {
        let text = "(prot(monitor)type(LCD)model(GC2870H)cmds(01 02 03 07 0C F3)vcp(02 04 05 08 0B 0C 10 12 60(01 11 12)62 8D(01 02)AC CC(01 02 03 04 05 06 09 0A 0B 0D 0E 12 14 1A 1E 1F 20)D6(01 05) DF)mswhql(1)mccs_ver(2.1))"
        XCTAssertEqual(BlackoutController.offValues(inCapabilities: text), [5])
    }

    func testNothingWhenPowerModeIsNotListed() {
        XCTAssertNil(BlackoutController.offValues(inCapabilities: "(prot(monitor)vcp(10 12 60(01 11)))"))
        XCTAssertNil(BlackoutController.offValues(inCapabilities: "(prot(monitor)vcp(10 12 D6(01)))"))
        XCTAssertNil(BlackoutController.offValues(inCapabilities: nil))
    }
}
