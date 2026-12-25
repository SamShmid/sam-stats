//
//  Kit.swift
//  Tests
//
//  Created by Serhiy Mytrovtsiy on 04/07/2026.
//  Using Swift 6.0.
//  Running on macOS 26.5.
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import XCTest
import Kit

class KitTests: XCTestCase {
    func testUnitsGetReadableSpeed_byte() throws {
        XCTAssertEqual(Units(bytes: 0).getReadableSpeed(base: .byte), "0 KB/s")
        XCTAssertEqual(Units(bytes: 999).getReadableSpeed(base: .byte), "0 KB/s")
        XCTAssertEqual(Units(bytes: 1_000).getReadableSpeed(base: .byte), "1 KB/s")
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .byte), "500 KB/s")
        XCTAssertEqual(Units(bytes: 2_500_000).getReadableSpeed(base: .byte), "2.5 MB/s")
        XCTAssertEqual(Units(bytes: 150_000_000).getReadableSpeed(base: .byte), "150 MB/s")
        XCTAssertEqual(Units(bytes: 2_000_000_000).getReadableSpeed(base: .byte), "2.0 GB/s")
        XCTAssertEqual(Units(bytes: 2_000_000_000_000).getReadableSpeed(base: .byte), "2.0 TB/s")
        XCTAssertEqual(Units(bytes: -5).getReadableSpeed(base: .byte), "0 KB/s")
    }
    
    func testUnitsGetReadableSpeed_bit() throws {
        XCTAssertEqual(Units(bytes: 100).getReadableSpeed(base: .bit), "0 Kb/s")
        XCTAssertEqual(Units(bytes: 50_000).getReadableSpeed(base: .bit), "400 Kb/s")
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .bit), "4.0 Mb/s")
        XCTAssertEqual(Units(bytes: 200_000_000).getReadableSpeed(base: .bit), "1.6 Gb/s")
        XCTAssertEqual(Units(bytes: 200_000_000_000).getReadableSpeed(base: .bit), "1.6 Tb/s")
    }
    
    func testUnitsGetReadableSpeed_fixedUnit() throws {
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .byte, unit: "KB"), "500.00 KB/s")
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .byte, unit: "MB"), "0.50 MB/s")
        XCTAssertEqual(Units(bytes: 500_000).getReadableSpeed(base: .bit, unit: "MB"), "4.00 Mb/s")
        XCTAssertEqual(Units(bytes: 1_250_000_000).getReadableSpeed(base: .byte, unit: "GB"), "1.25 GB/s")
        XCTAssertEqual(Units(bytes: 1_250_000_000_000).getReadableSpeed(base: .byte, unit: "TB"), "1.25 TB/s")
    }
    
    func testUnitsGetReadableSpeed_fixedUnitZero() throws {
        for unit in ["KB", "MB", "GB", "TB"] {
            for base in [DataSizeBase.byte, .bit] {
                XCTAssertEqual(Units(bytes: 0).getReadableSpeed(base: base, unit: unit, omitUnits: true), "0.00")
                XCTAssertEqual(Units(bytes: 1).getReadableSpeed(base: base, unit: unit, omitUnits: true), base == .bit && unit == "KB" ? "0.01" : "0.00")
            }
        }
    }
    
    func testUnitsGetReadableSpeed_fixedUnitPrecision() throws {
        XCTAssertEqual(Units(bytes: 4_900).getReadableSpeed(unit: "MB"), "0.00 MB/s")
        XCTAssertEqual(Units(bytes: 5_100).getReadableSpeed(unit: "MB"), "0.01 MB/s")
        XCTAssertEqual(Units(bytes: 10_000).getReadableSpeed(unit: "MB"), "0.01 MB/s")
        XCTAssertEqual(Units(bytes: 350_000).getReadableSpeed(unit: "MB"), "0.35 MB/s")
        XCTAssertEqual(Units(bytes: 1_260_000).getReadableSpeed(unit: "MB"), "1.26 MB/s")
        XCTAssertEqual(Units(bytes: 9_999_000).getReadableSpeed(unit: "MB"), "10.00 MB/s")
        XCTAssertEqual(Units(bytes: 12_340_000).getReadableSpeed(unit: "MB"), "12.34 MB/s")
        XCTAssertEqual(Units(bytes: 99_999_000).getReadableSpeed(unit: "MB"), "100.00 MB/s")
        XCTAssertEqual(Units(bytes: 123_450_000).getReadableSpeed(unit: "MB"), "123.45 MB/s")
        XCTAssertEqual(Units(bytes: 1_000_000_000).getReadableSpeed(unit: "KB"), "1000000.00 KB/s")
    }
}

extension KitTests {
    func testMenuBarFit() {
        let widths: [CGFloat] = [30, 35, 35, 35, 35, 59]
        func fit(_ budget: CGFloat) -> MenuBarFit {
            MenuBarFit(widths: widths, gap: 0, budget: budget)
        }
        XCTAssertEqual(fit(229).count, 6)
        XCTAssertEqual(fit(228).count, 5)
        XCTAssertEqual(fit(85).count, 2)
        XCTAssertEqual(fit(85).width, 65)
        XCTAssertEqual(fit(30).count, 1)
        XCTAssertEqual(fit(29).count, 1)
        XCTAssertEqual(fit(0).width, 30)
        XCTAssertEqual(fit(.infinity).count, 6)
        XCTAssertEqual(MenuBarFit(widths: [], gap: 4, budget: 0).width, 0)
        XCTAssertEqual(MenuBarFit(widths: [90, 10], gap: 0, budget: 50).count, 1)
        XCTAssertEqual(MenuBarFit(widths: [30, 35], gap: 7, budget: 71).count, 1)
        XCTAssertEqual(MenuBarFit(widths: [30, 35], gap: 7, budget: 72).count, 2)
    }

    func testCrowdedMenuBarKeepsFirstWidgetAndRecovers() {
        let widths: [CGFloat] = [30, 35, 35, 40, 49, 40]
        let area = CGRect(x: 850, y: 0, width: 662, height: 33)
        func fit(leftEdge: CGFloat) -> MenuBarFit {
            let row = CGRect(x: leftEdge, y: 0, width: 1514 - leftEdge, height: 33)
            let room = MenuBarFit.budget(area: area, items: [row], ownFrame: nil, padding: 16)
            return MenuBarFit(widths: widths, gap: 0, budget: room)
        }
        XCTAssertEqual(fit(leftEdge: 853).width, 30)
        XCTAssertEqual(fit(leftEdge: 919).count, 1)
        XCTAssertEqual(fit(leftEdge: 966).count, 3)
        XCTAssertEqual(fit(leftEdge: 1098).count, 6)
        XCTAssertEqual(fit(leftEdge: 919).count, 1)
    }

    func testMenuBarFitPriorityRespectsTheNotch() {
        let widths: [CGFloat] = [30, 35, 35, 35, 35, 59]
        func fit(_ end: CGFloat, _ priority: Bool, gap: CGFloat = 4) -> MenuBarFit {
            let room = MenuBarFit.availableWidth(slot: end - 850 - 16, free: 47, prioritize: priority)
            return MenuBarFit(widths: widths, gap: gap, budget: room)
        }
        XCTAssertEqual(fit(1132, false).count, 1)
        XCTAssertEqual(fit(1132, true).count, 6)
        XCTAssertEqual(fit(1132, true, gap: 9).count, 5)
        let rejected = MenuBarFit.Rejection(room: 266, failedWidth: 249)
        XCTAssertEqual(MenuBarFit(widths: widths, gap: 4, budget: rejected.budget(for: 266)!).count, 5)
        XCTAssertEqual(fit(1000, true).count, 3)
        XCTAssertEqual(fit(1208, true).count, 6)
    }

    func testMenuBarFitPrioritySlotSwap() {
        // A 259pt hidden item shrinks to 196pt. Two neighbors swap sides.
        let rejected = MenuBarFit.Rejection(room: 1024 - (259 + 116 + 31 + 42 + 154) + 259, failedWidth: 243)
        let unchanged: CGFloat = 1024 - (116 + 31 + 196 + 42 + 154) + 196
        XCTAssertEqual(rejected.budget(for: 828 - 16, recoveryRoom: unchanged), 242)
        XCTAssertNil(rejected.budget(for: 828 - 16, recoveryRoom: unchanged + 116))
    }

    func testMenuBarFitRecovery() {
        let rejection = MenuBarFit.Rejection(room: 100, failedWidth: 100)
        XCTAssertEqual(rejection.budget(for: 100), 99)
        XCTAssertEqual(rejection.budget(for: 0), 0)
        XCTAssertEqual(rejection.budget(for: 95), 95)
        XCTAssertNil(rejection.budget(for: 103))
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertFalse(MenuBarFit.isBarItem(screen, top: 0, height: 33, screen: screen))
        XCTAssertFalse(MenuBarFit.isBarItem(CGRect(x: 0, y: 0, width: 500, height: 240), top: 0, height: 33, screen: screen))
        XCTAssertTrue(MenuBarFit.isBarItem(CGRect(x: 900, y: 0, width: 51, height: 33), top: 0, height: 33, screen: screen))
    }

    func testMenuBarFitLeavesNeighborsInPlace() {
        func rect(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: 0, width: width, height: 33) }
        let area = rect(850, 662)
        let own = rect(963, 245)
        let right = rect(1208, 306)
        let left = rect(912, 51)
        func budget(_ items: [CGRect], _ frame: CGRect?) -> CGFloat {
            MenuBarFit.budget(area: area, items: items, ownFrame: frame, padding: 16)
        }
        XCTAssertEqual(budget([left, right, own, rect(1258, 254)], own), 291)
        XCTAssertEqual(budget([right, own, left, rect(706, 206)], own), 85)
        XCTAssertEqual(budget([right, rect(951, 257)], nil), 85)
        XCTAssertEqual(budget([right, rect(840, 368)], nil), 0)
    }
}
