import XCTest
@testable import InkCore

final class SpatialIndexTests: XCTestCase {
    private struct LCG {
        var state: UInt64

        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let value = (state >> 11) & 0x1F_FFFF_FFFF_FFFF
            return Double(value) / Double(0x1F_FFFF_FFFF_FFFF)
        }

        mutating func range(_ low: Double, _ high: Double) -> Double {
            low + next() * (high - low)
        }
    }

    func testInsertQueryUpdateRemoveWith1500Items() {
        let tree = RTree<Int>(maxEntries: 8)
        var reference: [Int: Rect2D] = [:]
        var generator = LCG(state: 0xDEAD_BEEF)

        for id in 0..<1500 {
            let width = generator.range(5, 60)
            let height = generator.range(5, 60)
            let rect = Rect2D(
                x: generator.range(-500, 1500),
                y: generator.range(-500, 1500),
                width: width,
                height: height
            )
            reference[id] = rect
            tree.insert(id: id, rect: rect)
        }

        XCTAssertEqual(tree.count, 1500)
        XCTAssertFalse(tree.isEmpty)

        // Rectangle queries match brute force.
        for _ in 0..<60 {
            let width = generator.range(20, 500)
            let height = generator.range(20, 500)
            let queryRect = Rect2D(
                x: generator.range(-600, 1600),
                y: generator.range(-600, 1600),
                width: width,
                height: height
            )
            let expected = Set(reference.filter { $0.value.intersects(queryRect) }.keys)
            let actual = tree.query(rect: queryRect)
            XCTAssertEqual(actual.count, Set(actual).count, "query must not return duplicates")
            XCTAssertEqual(Set(actual), expected)
        }

        // Point queries with tolerance match brute force.
        for _ in 0..<40 {
            let point = Point2D(x: generator.range(-600, 1600), y: generator.range(-600, 1600))
            let tolerance = generator.range(0, 40)
            let expanded = Rect2D(
                x: point.x - tolerance,
                y: point.y - tolerance,
                width: tolerance * 2,
                height: tolerance * 2
            )
            let expected = Set(reference.filter { $0.value.intersects(expanded) }.keys)
            let actual = tree.query(point: point, tolerance: tolerance)
            XCTAssertEqual(Set(actual), expected)
        }

        // Remove 300 items.
        for id in stride(from: 0, to: 600, by: 2) {
            XCTAssertTrue(tree.remove(id: id))
            reference.removeValue(forKey: id)
            XCTAssertFalse(tree.remove(id: id))
        }
        XCTAssertEqual(tree.count, reference.count)

        // Update 200 remaining items to new locations.
        for id in 600..<800 {
            let rect = Rect2D(
                x: generator.range(-1000, 2000),
                y: generator.range(-1000, 2000),
                width: generator.range(5, 50),
                height: generator.range(5, 50)
            )
            XCTAssertTrue(tree.update(id: id, rect: rect))
            reference[id] = rect
        }
        XCTAssertEqual(tree.count, reference.count)
        XCTAssertFalse(tree.update(id: 99_999, rect: .zero))

        // Full-scan query returns every surviving item exactly once.
        let all = tree.query(rect: Rect2D(x: -10_000, y: -10_000, width: 30_000, height: 30_000))
        XCTAssertEqual(all.count, reference.count)
        XCTAssertEqual(Set(all), Set(reference.keys))

        // Verify random queries after mutations.
        for _ in 0..<40 {
            let queryRect = Rect2D(
                x: generator.range(-1100, 2100),
                y: generator.range(-1100, 2100),
                width: generator.range(10, 400),
                height: generator.range(10, 400)
            )
            let expected = Set(reference.filter { $0.value.intersects(queryRect) }.keys)
            let actual = tree.query(rect: queryRect)
            XCTAssertEqual(Set(actual), expected)
        }

        // Remove everything.
        let ids = Array(reference.keys)
        for id in ids {
            XCTAssertTrue(tree.remove(id: id))
        }
        XCTAssertEqual(tree.count, 0)
        XCTAssertTrue(tree.isEmpty)
        XCTAssertTrue(tree.query(rect: Rect2D(x: -10_000, y: -10_000, width: 30_000, height: 30_000)).isEmpty)
        XCTAssertTrue(tree.query(point: .zero, tolerance: 10_000).isEmpty)
    }

    func testSmallFanoutSplitsDeepTree() {
        let tree = RTree<String>(maxEntries: 4)
        var reference: [String: Rect2D] = [:]
        var generator = LCG(state: 12345)
        for index in 0..<1000 {
            let id = "item-\(index)"
            let rect = Rect2D(
                x: generator.range(0, 1000),
                y: generator.range(0, 1000),
                width: 12,
                height: 12
            )
            reference[id] = rect
            tree.insert(id: id, rect: rect)
        }
        XCTAssertEqual(tree.count, 1000)

        for _ in 0..<50 {
            let queryRect = Rect2D(
                x: generator.range(0, 900),
                y: generator.range(0, 900),
                width: generator.range(10, 250),
                height: generator.range(10, 250)
            )
            let expected = Set(reference.filter { $0.value.intersects(queryRect) }.keys)
            XCTAssertEqual(Set(tree.query(rect: queryRect)), expected)
        }

        // Re-inserting an existing id replaces its rectangle.
        XCTAssertTrue(tree.remove(id: "item-0"))
        let moved = Rect2D(x: 5000, y: 5000, width: 20, height: 20)
        tree.insert(id: "item-0", rect: moved)
        XCTAssertEqual(tree.count, 1000)
        XCTAssertEqual(tree.query(rect: Rect2D(x: 4990, y: 4990, width: 40, height: 40)), ["item-0"])
        XCTAssertTrue(tree.query(rect: Rect2D(x: 0, y: 0, width: 1, height: 1)).allSatisfy { $0 != "item-0" })
    }
}
