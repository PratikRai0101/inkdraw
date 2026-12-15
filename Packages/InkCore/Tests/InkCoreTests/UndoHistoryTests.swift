import XCTest
@testable import InkCore

final class UndoHistoryTests: XCTestCase {
    private func strokeElement(id: String, offset: Double = 0) -> CanvasElement {
        .stroke(
            StrokeElement(
                id: id,
                points: [
                    StrokePoint(x: offset, y: 0, pressure: 0.5),
                    StrokePoint(x: offset + 100, y: 0, pressure: 0.5),
                ],
                penStyle: .ballpoint,
                strokeWidth: 4
            )
        )
    }

    func testAtomicUndoRedoForMultiElementPrecisionErase() {
        let parent = StrokeElement(
            id: "parent",
            points: (0..<61).map { index in
                StrokePoint(
                    x: Double(index) * 5,
                    y: 0,
                    pressure: 0.5,
                    timestamp: Double(index) * 0.01
                )
            },
            penStyle: .ballpoint,
            strokeWidth: 4
        )
        let elementA: CanvasElement = strokeElement(id: "A", offset: 0)
        let elementB: CanvasElement = strokeElement(id: "B", offset: 500)
        let before: [CanvasElement] = [elementA, .stroke(parent), elementB]

        let pieces = StrokeSplitter.split(stroke: parent, center: Point2D(x: 150, y: 0), radius: 12)
        XCTAssertEqual(pieces.count, 2)
        let after: [CanvasElement] = [elementA, .stroke(pieces[0]), .stroke(pieces[1]), elementB]

        var history = UndoHistory()
        var elements = before
        XCTAssertTrue(history.commit(name: "Precision Erase", before: before, after: after))
        XCTAssertEqual(history.undoCount, 1, "Precision erase must be a single atomic undo entry")
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.nextUndoName, "Precision Erase")
        elements = after

        let undone = history.undo(on: &elements)
        XCTAssertEqual(undone?.name, "Precision Erase")
        XCTAssertEqual(undone?.changes.count, 3, "parent removal + two sub-stroke insertions")
        XCTAssertEqual(elements, before)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)

        let redone = history.redo(on: &elements)
        XCTAssertEqual(redone?.name, "Precision Erase")
        XCTAssertEqual(elements, after)
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)

        // A second undo/redo cycle stays exact.
        XCTAssertNotNil(history.undo(on: &elements))
        XCTAssertEqual(elements, before)
        XCTAssertNotNil(history.redo(on: &elements))
        XCTAssertEqual(elements, after)
    }

    func testRecordClearsRedoBranch() {
        var history = UndoHistory(maxEntries: 20)
        var elements: [CanvasElement] = []

        for index in 0..<3 {
            let before = elements
            elements.append(strokeElement(id: "a\(index)", offset: Double(index) * 10))
            XCTAssertTrue(history.commit(name: "Draw \(index)", before: before, after: elements))
        }
        XCTAssertEqual(history.undoCount, 3)

        XCTAssertNotNil(history.undo(on: &elements))
        XCTAssertNotNil(history.undo(on: &elements))
        XCTAssertEqual(elements.count, 1)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.redoCount, 2)

        let before = elements
        elements.append(strokeElement(id: "b0", offset: 100))
        XCTAssertTrue(history.commit(name: "Draw new", before: before, after: elements))
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.redoCount, 0)
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertNil(history.redo(on: &elements))
        XCTAssertEqual(elements.map(\.id), ["a0", "b0"])
    }

    func testRingBufferEvictsOldestAt200Entries() {
        var history = UndoHistory()
        XCTAssertEqual(history.maxEntries, 200)
        XCTAssertEqual(UndoHistory.defaultMaxEntries, 200)

        var elements: [CanvasElement] = []
        for index in 0..<50 {
            elements.append(strokeElement(id: "seed-\(index)", offset: Double(index) * 10))
        }
        let baselineCount = elements.count

        for index in 0..<250 {
            let before = elements
            elements.append(strokeElement(id: "stroke-\(index)", offset: Double(index) * 10))
            XCTAssertTrue(history.commit(name: "Draw \(index)", before: before, after: elements))
        }
        XCTAssertEqual(history.undoCount, 200)
        XCTAssertEqual(elements.count, 50 + 250)

        var undos = 0
        while history.canUndo {
            XCTAssertNotNil(history.undo(on: &elements))
            undos += 1
            XCTAssertLessThanOrEqual(undos, 200)
        }
        XCTAssertEqual(undos, 200)
        // The oldest 50 commands were evicted, so strokes 0...49 remain.
        XCTAssertEqual(elements.count, baselineCount + 50)
        let expectedRemaining = (0..<50).map { "seed-\($0)" } + (0..<50).map { "stroke-\($0)" }
        XCTAssertEqual(elements.map(\.id), expectedRemaining)
        XCTAssertNil(history.undo(on: &elements))
        XCTAssertEqual(history.redoCount, 200)

        // The evicted 50 oldest commands cannot be redone.
        var redos = 0
        while history.canRedo {
            XCTAssertNotNil(history.redo(on: &elements))
            redos += 1
            XCTAssertLessThanOrEqual(redos, 200)
        }
        XCTAssertEqual(redos, 200)
        XCTAssertEqual(elements.count, 50 + 250)
        XCTAssertNil(history.redo(on: &elements))
    }

    func testCommitWithNoChangesDoesNotRecord() {
        var history = UndoHistory(maxEntries: 5)
        let elements = [strokeElement(id: "only")]
        XCTAssertFalse(history.commit(name: "Noop", before: elements, after: elements))
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
        var scratch: [CanvasElement] = []
        XCTAssertNil(history.undo(on: &scratch))
        XCTAssertNil(history.redo(on: &scratch))
    }

    func testManualMultiElementCommandAndClear() {
        var history = UndoHistory(maxEntries: 5)
        var elements: [CanvasElement] = [strokeElement(id: "A"), strokeElement(id: "B"), strokeElement(id: "C")]
        let newA = strokeElement(id: "A", offset: 25)
        let newD = strokeElement(id: "D", offset: 80)
        let command = UndoCommand(
            name: "Mixed",
            changes: [
                ElementChange(elementId: "A", before: elements[0], after: newA, indexBefore: 0, indexAfter: 0),
                ElementChange(elementId: "B", before: elements[1], after: nil, indexBefore: 1, indexAfter: nil),
                ElementChange(elementId: "D", before: nil, after: newD, indexBefore: nil, indexAfter: 1),
            ]
        )
        UndoHistory.apply(command, direction: .redo, to: &elements)
        XCTAssertEqual(elements.map(\.id), ["A", "D", "C"])
        XCTAssertEqual(elements[0], newA)

        history.record(command)
        XCTAssertTrue(history.canUndo)
        history.clear()
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
        UndoHistory.apply(command, direction: .undo, to: &elements)
        XCTAssertEqual(elements.map(\.id), ["A", "B", "C"])
    }

    func testSmallCapacityEviction() {
        var history = UndoHistory(maxEntries: 3)
        var elements: [CanvasElement] = []
        for index in 0..<10 {
            let before = elements
            elements.append(strokeElement(id: "s\(index)", offset: Double(index) * 10))
            XCTAssertTrue(history.commit(name: "Draw", before: before, after: elements))
        }
        XCTAssertEqual(history.undoCount, 3)
        for _ in 0..<3 {
            XCTAssertNotNil(history.undo(on: &elements))
        }
        XCTAssertEqual(elements.count, 7)
        XCTAssertNil(history.undo(on: &elements))
    }
}
