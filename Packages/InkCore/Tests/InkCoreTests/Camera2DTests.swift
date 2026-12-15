import XCTest
@testable import InkCore

final class Camera2DTests: XCTestCase {
    func testRoundTripWorldScreen() {
        let cameras = [
            Camera2D(),
            Camera2D(offset: Point2D(x: 100, y: 50), zoom: 1.0),
            Camera2D(offset: Point2D(x: -320.5, y: 240.25), zoom: 2.5),
            Camera2D(offset: Point2D(x: 12, y: -900), zoom: 0.1),
            Camera2D(offset: Point2D(x: 0, y: 0), zoom: 20),
        ]
        let points = [
            Point2D(x: 0, y: 0),
            Point2D(x: 123.5, y: -456.25),
            Point2D(x: -10_000, y: 8_000),
        ]
        for camera in cameras {
            for world in points {
                let screen = camera.worldToScreen(world)
                let back = camera.screenToWorld(screen)
                XCTAssertEqual(back.x, world.x, accuracy: 1e-9)
                XCTAssertEqual(back.y, world.y, accuracy: 1e-9)
            }
        }
    }

    func testVisibleWorldRect() {
        let camera = Camera2D(offset: Point2D(x: 50, y: 30), zoom: 2)
        let rect = camera.visibleWorldRect(screenSize: Point2D(x: 1000, y: 800))
        XCTAssertEqual(rect.minX, -25, accuracy: 1e-9)
        XCTAssertEqual(rect.minY, -15, accuracy: 1e-9)
        XCTAssertEqual(rect.width, 500, accuracy: 1e-9)
        XCTAssertEqual(rect.height, 400, accuracy: 1e-9)
    }

    func testPinchZoomKeepsFocalPointFixed() {
        var camera = Camera2D(offset: Point2D(x: 100, y: 50), zoom: 1.5)
        let focal = Point2D(x: 400, y: 300)
        let worldBefore = camera.screenToWorld(focal)

        camera.zoom(by: 2, about: focal)

        XCTAssertEqual(camera.zoom, 3, accuracy: 1e-12)
        let worldAfter = camera.screenToWorld(focal)
        XCTAssertEqual(worldAfter.x, worldBefore.x, accuracy: 1e-9)
        XCTAssertEqual(worldAfter.y, worldBefore.y, accuracy: 1e-9)
        let screenAfter = camera.worldToScreen(worldBefore)
        XCTAssertEqual(screenAfter.x, focal.x, accuracy: 1e-9)
        XCTAssertEqual(screenAfter.y, focal.y, accuracy: 1e-9)
    }

    func testZoomClamping() {
        var camera = Camera2D(offset: Point2D(x: 10, y: 20), zoom: 1)
        let focal = Point2D(x: 300, y: 200)
        let worldFocal = camera.screenToWorld(focal)

        camera.zoom(by: 1000, about: focal)
        XCTAssertEqual(camera.zoom, Camera2D.maxZoom, accuracy: 1e-12)
        let afterMax = camera.screenToWorld(focal)
        XCTAssertEqual(afterMax.x, worldFocal.x, accuracy: 1e-7)
        XCTAssertEqual(afterMax.y, worldFocal.y, accuracy: 1e-7)

        camera.zoom(by: 0.000001, about: focal)
        XCTAssertEqual(camera.zoom, Camera2D.minZoom, accuracy: 1e-12)
        let afterMin = camera.screenToWorld(focal)
        XCTAssertEqual(afterMin.x, worldFocal.x, accuracy: 1e-6)
        XCTAssertEqual(afterMin.y, worldFocal.y, accuracy: 1e-6)

        XCTAssertEqual(Camera2D(zoom: 100_000).zoom, Camera2D.maxZoom)
        XCTAssertEqual(Camera2D(zoom: -5).zoom, Camera2D.minZoom)
        XCTAssertEqual(Camera2D(zoom: .nan).zoom, 1.0)
    }

    func testPanAddsScreenDelta() {
        var camera = Camera2D(offset: Point2D(x: 10, y: 20), zoom: 2)
        camera.pan(by: Point2D(x: 30, y: -15))
        XCTAssertEqual(camera.offset.x, 40, accuracy: 1e-12)
        XCTAssertEqual(camera.offset.y, 5, accuracy: 1e-12)
        XCTAssertEqual(camera.zoom, 2)
    }

    func testFitCentersRect() {
        var camera = Camera2D()
        let rect = Rect2D(x: 100, y: 200, width: 400, height: 300)
        camera.fit(rect, in: Point2D(x: 1000, y: 800), padding: 0)
        let centerScreen = camera.worldToScreen(rect.center)
        XCTAssertEqual(centerScreen.x, 500, accuracy: 1e-9)
        XCTAssertEqual(centerScreen.y, 400, accuracy: 1e-9)
        XCTAssertEqual(camera.zoom, 2.5, accuracy: 1e-9)
    }

    func testCodableRoundTrip() throws {
        let camera = Camera2D(offset: Point2D(x: -42, y: 17), zoom: 3.25)
        let data = try JSONEncoder().encode(camera)
        let decoded = try JSONDecoder().decode(Camera2D.self, from: data)
        XCTAssertEqual(decoded, camera)
    }
}
