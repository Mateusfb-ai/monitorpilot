import XCTest
@testable import MonitorPilot

final class BrightnessKeyPolicyTests: XCTestCase {
    private func display(_ id: UInt32, builtin: Bool = false, main: Bool = false) -> DisplayInfo {
        DisplayInfo(id: id, name: "d\(id)", isBuiltin: builtin, isMain: main,
                    vendor: 1, model: 1, serial: 1, sizePixels: .zero)
    }
    private func target(_ d: [DisplayInfo], virtual: Set<UInt32> = [], native: Set<UInt32> = []) -> UInt32? {
        BrightnessKeyPolicy.target(d, isVirtual: virtual.contains, isNative: native.contains)?.id
    }

    func testDecodesMediaKeyDownOnly() {
        XCTAssertEqual(BrightnessKeyPolicy.direction(systemData1: 2 << 16 | 0x0A00), 1)
        XCTAssertEqual(BrightnessKeyPolicy.direction(systemData1: 3 << 16 | 0x0A01), -1)
        XCTAssertNil(BrightnessKeyPolicy.direction(systemData1: 2 << 16 | 0x0B00))
        XCTAssertNil(BrightnessKeyPolicy.direction(systemData1: 0 << 16 | 0x0A00))
        XCTAssertFalse(BrightnessKeyPolicy.isBrightnessKey(systemData1: 1 << 16 | 0x0A00))
    }
    func testDecodesKeyCodes() {
        XCTAssertEqual(BrightnessKeyPolicy.direction(keyCode: 144), 1)
        XCTAssertEqual(BrightnessKeyPolicy.direction(keyCode: 145), -1)
        XCTAssertNil(BrightnessKeyPolicy.direction(keyCode: 126))
    }
    func testOnlyExternalIsTarget() {
        XCTAssertEqual(target([display(2, main: true)]), 2)
    }
    func testLidOpenOrNativeDisplayStaysWithMacOS() {
        XCTAssertNil(target([display(1, builtin: true), display(2, main: true)]))
        XCTAssertNil(target([display(2, main: true)], native: [2]))
    }
    func testVirtualMainFallsBackToPhysical() {
        XCTAssertEqual(target([display(9, main: true), display(2)], virtual: [9]), 2)
    }
    func testStepsStayInRangeAndNeverGoBlack() {
        XCTAssertEqual(BrightnessKeyPolicy.next(1, delta: 0.0625), 1)
        XCTAssertEqual(BrightnessKeyPolicy.next(0.5, delta: 0.0625), 0.5625)
        XCTAssertEqual(BrightnessKeyPolicy.next(0.0625, delta: -0.0625), 0.0625)
    }
}
