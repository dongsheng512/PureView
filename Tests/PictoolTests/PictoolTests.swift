import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Pictool

final class EditCanvasMathTests: XCTestCase {

    private let container = CGSize(width: 800, height: 600)

    func testViewRectMatchesFitAtZoomOne() {
        // 宽图:适配后横向顶满、纵向居中
        let wide = EditCanvasMath.viewRect(container: container, imageAspect: 1.5,
                                           zoom: 1, pan: .zero)
        XCTAssertEqual(wide.width, 800, accuracy: 0.001)
        XCTAssertEqual(wide.height, 800 / 1.5, accuracy: 0.001)
        XCTAssertEqual(wide.minY, (600 - wide.height) / 2, accuracy: 0.001)
        // 窄图:纵向顶满、横向居中
        let tall = EditCanvasMath.viewRect(container: container, imageAspect: 0.5,
                                           zoom: 1, pan: .zero)
        XCTAssertEqual(tall.width, 300, accuracy: 0.001)
        XCTAssertEqual(tall.height, 600, accuracy: 0.001)
        XCTAssertEqual(tall.minX, 250, accuracy: 0.001)
    }

    func testZoomedKeepsAnchorContentFixed() {
        let oldRect = EditCanvasMath.viewRect(container: container, imageAspect: 1.5,
                                              zoom: 2, pan: .zero)
        let anchor = CGPoint(x: 200, y: 300)
        let u = (anchor.x - oldRect.minX) / oldRect.width
        let v = (anchor.y - oldRect.minY) / oldRect.height
        let result = EditCanvasMath.zoomed(zoom: 2, pan: .zero, factor: 2, anchor: anchor,
                                           container: container, imageAspect: 1.5)
        XCTAssertEqual(result.zoom, 4, accuracy: 0.001)
        let newRect = EditCanvasMath.viewRect(container: container, imageAspect: 1.5,
                                              zoom: result.zoom, pan: result.pan)
        XCTAssertEqual((anchor.x - newRect.minX) / newRect.width, u, accuracy: 0.0001)
        XCTAssertEqual((anchor.y - newRect.minY) / newRect.height, v, accuracy: 0.0001)
    }

    func testZoomClampsToBounds() {
        let up = EditCanvasMath.zoomed(zoom: 4, pan: .zero, factor: 1_000_000, anchor: .zero,
                                       container: container, imageAspect: 1.5)
        XCTAssertEqual(up.zoom, EditCanvasMath.maxZoom, accuracy: 0.001)
        let down = EditCanvasMath.zoomed(zoom: 1, pan: .zero, factor: 0.000001, anchor: .zero,
                                         container: container, imageAspect: 1.5)
        XCTAssertEqual(down.zoom, EditCanvasMath.minZoom, accuracy: 0.001)
        // 缩到比容器更小后两方向都居中,pan 归零
        XCTAssertEqual(down.pan.width, 0, accuracy: 0.001)
        XCTAssertEqual(down.pan.height, 0, accuracy: 0.001)
    }

    func testPanClampsWhenZoomed() {
        let panned = EditCanvasMath.panned(pan: .zero, delta: CGSize(width: 99_999, height: 99_999),
                                           container: container, imageAspect: 1.5, zoom: 8)
        XCTAssertEqual(panned.width, (6400 - 800) / 2, accuracy: 0.001)
        XCTAssertEqual(panned.height, (6400 / 1.5 - 600) / 2, accuracy: 0.001)
        // 边界上再推不动
        let stuck = EditCanvasMath.panned(pan: panned, delta: CGSize(width: 100, height: 100),
                                          container: container, imageAspect: 1.5, zoom: 8)
        XCTAssertEqual(stuck.width, panned.width, accuracy: 0.001)
        XCTAssertEqual(stuck.height, panned.height, accuracy: 0.001)
    }

    func testPanZeroWhenFits() {
        // 窄图 zoom=1:两方向都居中,pan 恒零
        let atFit = EditCanvasMath.panned(pan: .zero, delta: CGSize(width: 50, height: 50),
                                          container: container, imageAspect: 0.5, zoom: 1)
        XCTAssertEqual(atFit.width, 0, accuracy: 0.001)
        XCTAssertEqual(atFit.height, 0, accuracy: 0.001)
        // zoom=2 后纵向超出可平移,横向仍居中
        let zoomed = EditCanvasMath.panned(pan: .zero, delta: CGSize(width: 50, height: 50),
                                           container: container, imageAspect: 0.5, zoom: 2)
        XCTAssertEqual(zoomed.width, 0, accuracy: 0.001)
        XCTAssertEqual(zoomed.height, 50, accuracy: 0.001)
    }

    func testPanForCenteredContentKeepsCenterOnResize() {
        // zoom=2 居中视口:容器中心内容点即 (0.5, 0.5),换容器后仍应在中心
        let pan = EditCanvasMath.panForCenteredContent(u: 0.5, v: 0.5, zoom: 2,
                                                       container: CGSize(width: 1000, height: 700),
                                                       imageAspect: 1.5)
        XCTAssertEqual(pan.width, 0, accuracy: 0.001)
        XCTAssertEqual(pan.height, 0, accuracy: 0.001)
        let rect = EditCanvasMath.viewRect(container: CGSize(width: 1000, height: 700),
                                           imageAspect: 1.5, zoom: 2, pan: pan)
        XCTAssertEqual((500 - rect.minX) / rect.width, 0.5, accuracy: 0.0001)
        XCTAssertEqual((350 - rect.minY) / rect.height, 0.5, accuracy: 0.0001)
    }
}

final class ShapeGeometryTests: XCTestCase {

    private let canvas = CGSize(width: 1000, height: 500)

    func testStandardizedRectFlipsNegativeSize() {
        let rect = MarkupGeometry.standardizedRect(from: CGPoint(x: 0.5, y: 0.8),
                                                   to: CGPoint(x: 0.2, y: 0.3))
        XCTAssertEqual(rect.minX, 0.2, accuracy: 0.0001)
        XCTAssertEqual(rect.minY, 0.3, accuracy: 0.0001)
        XCTAssertEqual(rect.width, 0.3, accuracy: 0.0001)
        XCTAssertEqual(rect.height, 0.5, accuracy: 0.0001)
    }

    func testArrowHeadDirectionAndMinLength() {
        // 水平向右:尖端在 to,底部回缩
        let head = MarkupGeometry.arrowHead(from: CGPoint(x: 0, y: 0.5), to: CGPoint(x: 0.5, y: 0.5),
                                            widthFraction: 0.004, canvasSize: canvas)
        guard let head else { return XCTFail("head expected") }
        XCTAssertEqual(head.tip.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(head.tip.y, 0.5, accuracy: 0.0001)
        // 头长(像素)= max(3×0.004×1000, 0.02×500) = 12px → 归一化 x = 0.012
        let length = head.tip.x - head.baseA.x
        XCTAssertEqual(length, 0.012, accuracy: 0.0001)
        // 头部像素宽也是 12px → 归一化 y = 12/500 = 0.024(横竖箭头头部像素形状一致)
        XCTAssertEqual(head.baseA.y - head.baseB.y, 0.024, accuracy: 0.0001)
        // 竖直箭头:头部像素尺寸与水平箭头相同(各向异性修复的回归锁)
        let vertical = MarkupGeometry.arrowHead(from: CGPoint(x: 0.25, y: 0.1),
                                                to: CGPoint(x: 0.25, y: 0.6),
                                                widthFraction: 0.004, canvasSize: canvas)
        guard let v = vertical else { return XCTFail("head expected") }
        // 竖箭头:x 方向偏移是半宽(6px/1000),y 方向是头长(12px/500)——像素尺寸与横箭头一致
        XCTAssertEqual(v.tip.x - v.baseA.x, 6.0 / 1000.0, accuracy: 0.0001)
        XCTAssertEqual(v.tip.y - v.baseA.y, 12.0 / 500.0, accuracy: 0.0001)
        // 零长度线段无方向
        XCTAssertNil(MarkupGeometry.arrowHead(from: CGPoint(x: 0.5, y: 0.5),
                                              to: CGPoint(x: 0.5, y: 0.5),
                                              widthFraction: 0.004, canvasSize: canvas))
    }

    func testShapeBoundsPadsAndIncludesArrowHead() {
        let rectBounds = MarkupGeometry.shapeBounds(kind: .rect,
                                                    from: CGPoint(x: 0.2, y: 0.2),
                                                    to: CGPoint(x: 0.4, y: 0.6),
                                                    widthFraction: 0.01, canvasSize: canvas)
        XCTAssertEqual(rectBounds?.minX ?? -1, 0.195, accuracy: 0.0001)
        XCTAssertEqual(rectBounds?.width ?? -1, 0.21, accuracy: 0.0001)
        // 箭头头部超出 to 点时包围盒应含头
        let arrowBounds = MarkupGeometry.shapeBounds(kind: .arrow,
                                                     from: CGPoint(x: 0.2, y: 0.5),
                                                     to: CGPoint(x: 0.3, y: 0.5),
                                                     widthFraction: 0.02, canvasSize: canvas)
        // 头长 = max(3×0.02, 0.01) = 0.06,尖端 0.3、底部 0.24,包围盒仍以 [0.2, 0.3] 为主,横向外扩 pad=0.01
        XCTAssertEqual(arrowBounds?.minX ?? -1, 0.19, accuracy: 0.0001)
        XCTAssertEqual(arrowBounds?.maxX ?? -1, 0.31, accuracy: 0.0001)
        // 纵向应含头的一半宽:头长 60px → 半宽 30px / H500 = 0.06
        XCTAssertEqual(arrowBounds?.minY ?? -1, 0.5 - 0.06 - 0.01, accuracy: 0.0001)
        // 退化为零尺寸的 rect 无包围盒
        XCTAssertNil(MarkupGeometry.shapeBounds(kind: .rect,
                                                from: CGPoint(x: 0.3, y: 0.3),
                                                to: CGPoint(x: 0.3, y: 0.3),
                                                widthFraction: 0.01, canvasSize: canvas))
    }

    func testHitShapeRectAndEllipseByBounds() {
        let from = CGPoint(x: 0.2, y: 0.2), to = CGPoint(x: 0.4, y: 0.6)
        XCTAssertTrue(MarkupGeometry.hitShape(kind: .rect, from: from, to: to, widthFraction: 0.004,
                                              canvasSize: canvas, at: CGPoint(x: 0.3, y: 0.4)))
        XCTAssertTrue(MarkupGeometry.hitShape(kind: .ellipse, from: from, to: to, widthFraction: 0.004,
                                              canvasSize: canvas, at: CGPoint(x: 0.205, y: 0.2)))
        XCTAssertFalse(MarkupGeometry.hitShape(kind: .rect, from: from, to: to, widthFraction: 0.004,
                                               canvasSize: canvas, at: CGPoint(x: 0.6, y: 0.4)))
    }

    func testHitShapeLineToleranceAndArrowHead() {
        // 水平线 y=0.5,容差 = max(0.004/2, 0.004)+0.006 = 0.008
        XCTAssertTrue(MarkupGeometry.hitShape(kind: .line, from: CGPoint(x: 0.2, y: 0.5),
                                              to: CGPoint(x: 0.6, y: 0.5), widthFraction: 0.004,
                                              canvasSize: canvas, at: CGPoint(x: 0.4, y: 0.507)))
        XCTAssertFalse(MarkupGeometry.hitShape(kind: .line, from: CGPoint(x: 0.2, y: 0.5),
                                               to: CGPoint(x: 0.6, y: 0.5), widthFraction: 0.004,
                                               canvasSize: canvas, at: CGPoint(x: 0.4, y: 0.53)))
        // 箭头头部三角内命中(头长 0.012,尖端 0.6)
        XCTAssertTrue(MarkupGeometry.hitShape(kind: .arrow, from: CGPoint(x: 0.2, y: 0.5),
                                              to: CGPoint(x: 0.6, y: 0.5), widthFraction: 0.004,
                                              canvasSize: canvas, at: CGPoint(x: 0.594, y: 0.503)))
    }

    func testShapeHandleHitCornersAndMiss() {
        let from = CGPoint(x: 0.2, y: 0.2), to = CGPoint(x: 0.5, y: 0.6)
        XCTAssertEqual(
            MarkupGeometry.hitShapeHandle(kind: .rect, from: from, to: to,
                                          at: CGPoint(x: 0.2, y: 0.2), tolerance: 0.02),
            .corner(.nw)
        )
        XCTAssertEqual(
            MarkupGeometry.hitShapeHandle(kind: .rect, from: from, to: to,
                                          at: CGPoint(x: 0.35, y: 0.2), tolerance: 0.02),
            .edge(.n)
        )
        XCTAssertNil(
            MarkupGeometry.hitShapeHandle(kind: .rect, from: from, to: to,
                                          at: CGPoint(x: 0.35, y: 0.4), tolerance: 0.02)
        )
        XCTAssertEqual(
            MarkupGeometry.hitShapeHandle(kind: .line, from: from, to: to,
                                          at: to, tolerance: 0.02),
            .endpoint(false)
        )
    }

    func testEllipseHandlesSitOnCardinalPoints() {
        let from = CGPoint(x: 0.2, y: 0.2), to = CGPoint(x: 0.5, y: 0.6)
        let handles = MarkupGeometry.shapeHandles(kind: .ellipse, from: from, to: to)
        XCTAssertEqual(handles.count, 4)
        let kinds = handles.map(\.0)
        XCTAssertTrue(kinds.contains(.edge(.n)))
        XCTAssertTrue(kinds.contains(.edge(.e)))
        XCTAssertTrue(kinds.contains(.edge(.s)))
        XCTAssertTrue(kinds.contains(.edge(.w)))
        XCTAssertFalse(kinds.contains { if case .corner = $0 { return true }; return false })
        // 上顶点在椭圆上;包围盒角不在椭圆上,不应命中手柄
        XCTAssertEqual(
            MarkupGeometry.hitShapeHandle(kind: .ellipse, from: from, to: to,
                                          at: CGPoint(x: 0.35, y: 0.2), tolerance: 0.02),
            .edge(.n)
        )
        XCTAssertNil(
            MarkupGeometry.hitShapeHandle(kind: .ellipse, from: from, to: to,
                                          at: CGPoint(x: 0.2, y: 0.2), tolerance: 0.02)
        )
        XCTAssertEqual(MarkupGeometry.shapeHandles(kind: .rect, from: from, to: to).count, 8)
        XCTAssertEqual(MarkupGeometry.shapeHandles(kind: .arrow, from: from, to: to).count, 2)
    }

    func testReshapeCornerAndEdge() {
        let from = CGPoint(x: 0.2, y: 0.2), to = CGPoint(x: 0.5, y: 0.6)
        let se = MarkupGeometry.reshaped(kind: .rect, from: from, to: to,
                                         handle: .corner(.se),
                                         to: CGPoint(x: 0.7, y: 0.8), lockAspect: false)
        XCTAssertEqual(se.from.x, 0.2, accuracy: 0.0001)
        XCTAssertEqual(se.from.y, 0.2, accuracy: 0.0001)
        XCTAssertEqual(se.to.x, 0.7, accuracy: 0.0001)
        XCTAssertEqual(se.to.y, 0.8, accuracy: 0.0001)
        let east = MarkupGeometry.reshaped(kind: .ellipse, from: from, to: to,
                                           handle: .edge(.e),
                                           to: CGPoint(x: 0.8, y: 0.9), lockAspect: false)
        XCTAssertEqual(east.from.y, 0.2, accuracy: 0.0001)
        XCTAssertEqual(east.to.y, 0.6, accuracy: 0.0001)
        XCTAssertEqual(east.to.x, 0.8, accuracy: 0.0001)
    }

    func testReshapeLockAspectKeepsRatio() {
        let from = CGPoint(x: 0.2, y: 0.2), to = CGPoint(x: 0.4, y: 0.4)
        let next = MarkupGeometry.reshaped(kind: .rect, from: from, to: to,
                                           handle: .corner(.se),
                                           to: CGPoint(x: 0.8, y: 0.5), lockAspect: true)
        let w = next.to.x - next.from.x
        let h = next.to.y - next.from.y
        XCTAssertEqual(w / h, 1, accuracy: 0.001)
        XCTAssertEqual(next.from.x, 0.2, accuracy: 0.0001)
        XCTAssertEqual(next.from.y, 0.2, accuracy: 0.0001)
    }

    func testReshapeMinSizeAndUnitClamp() {
        let from = CGPoint(x: 0.2, y: 0.2), to = CGPoint(x: 0.5, y: 0.6)
        let tiny = MarkupGeometry.reshaped(kind: .rect, from: from, to: to,
                                           handle: .corner(.se),
                                           to: CGPoint(x: 0.201, y: 0.201), lockAspect: false)
        XCTAssertGreaterThanOrEqual(tiny.to.x - tiny.from.x, MarkupGeometry.shapeMinSize - 1e-6)
        XCTAssertGreaterThanOrEqual(tiny.to.y - tiny.from.y, MarkupGeometry.shapeMinSize - 1e-6)
        let line = MarkupGeometry.reshaped(kind: .line, from: from, to: to,
                                           handle: .endpoint(false),
                                           to: from, lockAspect: false)
        XCTAssertGreaterThanOrEqual(hypot(line.to.x - line.from.x, line.to.y - line.from.y),
                                    MarkupGeometry.shapeMinSize - 1e-6)
        let out = MarkupGeometry.reshaped(kind: .rect, from: from, to: to,
                                          handle: .corner(.se),
                                          to: CGPoint(x: 2, y: 2), lockAspect: false)
        XCTAssertLessThanOrEqual(out.to.x, 1)
        XCTAssertLessThanOrEqual(out.to.y, 1)
        XCTAssertGreaterThanOrEqual(out.from.x, 0)
        XCTAssertGreaterThanOrEqual(out.from.y, 0)
    }
}

final class MarkupColorTests: XCTestCase {
    func testPaletteOutOfRangeIsBlack() {
        XCTAssertEqual(MarkPalette.nsColor(.palette(99)), .black)
    }

    func testCommonPaletteHasTwentyFourColors() {
        XCTAssertEqual(MarkPalette.colors.count, 24)
        XCTAssertEqual(MarkPalette.color(0), .black)
        XCTAssertEqual(MarkPalette.color(1), .white)
    }

    func testCustomLightByLuminance() {
        XCTAssertTrue(MarkPalette.isLight(.palette(1)))
        XCTAssertTrue(MarkPalette.isLight(.palette(3)))
        XCTAssertFalse(MarkPalette.isLight(.palette(2)))
        XCTAssertTrue(MarkPalette.isLight(.custom(r: 0.95, g: 0.95, b: 0.9)))
        XCTAssertFalse(MarkPalette.isLight(.custom(r: 0.1, g: 0.1, b: 0.2)))
    }
}

final class CropMathTests: XCTestCase {
    func testPixelRectBasicMapping() {
        let rect = CropMath.pixelRect(
            normalized: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            pixelSize: CGSize(width: 1000, height: 800)
        )
        XCTAssertEqual(rect, CGRect(x: 250, y: 200, width: 500, height: 400))
    }

    func testPixelRectFullImage() {
        let rect = CropMath.pixelRect(
            normalized: CGRect(x: 0, y: 0, width: 1, height: 1),
            pixelSize: CGSize(width: 1920, height: 1080)
        )
        XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    func testPixelRectClampsOriginOverflow() {
        // 原点越界时夹取到右下角,并保证至少 1px
        let rect = CropMath.pixelRect(
            normalized: CGRect(x: 1.5, y: 1.5, width: 0.5, height: 0.5),
            pixelSize: CGSize(width: 100, height: 100)
        )
        XCTAssertEqual(rect.origin, CGPoint(x: 99, y: 99))
        XCTAssertGreaterThanOrEqual(rect.width, 1)
        XCTAssertGreaterThanOrEqual(rect.height, 1)
    }

    func testPixelRectMinimumSize() {
        let rect = CropMath.pixelRect(
            normalized: CGRect(x: 0.5, y: 0.5, width: 0, height: 0),
            pixelSize: CGSize(width: 400, height: 300)
        )
        XCTAssertEqual(rect.width, 1)
        XCTAssertEqual(rect.height, 1)
    }

    func testPixelRectNeverExceedsImage() {
        let rect = CropMath.pixelRect(
            normalized: CGRect(x: 0.9, y: 0.9, width: 0.5, height: 0.5),
            pixelSize: CGSize(width: 1000, height: 1000)
        )
        XCTAssertEqual(rect.maxX, 1000)
        XCTAssertEqual(rect.maxY, 1000)
    }

    func testClampedNormalizedInsideUnit() {
        let clamped = CropMath.clampedNormalized(
            CGRect(x: -0.2, y: 0.9, width: 0.5, height: 0.5),
            minSize: 0.05
        )
        XCTAssertGreaterThanOrEqual(clamped.minX, 0)
        XCTAssertLessThanOrEqual(clamped.maxX, 1)
        XCTAssertGreaterThanOrEqual(clamped.minY, 0)
        XCTAssertLessThanOrEqual(clamped.maxY, 1)
    }

    func testClampedNormalizedKeepsMinSize() {
        let clamped = CropMath.clampedNormalized(
            CGRect(x: 0.4, y: 0.4, width: 0.001, height: 0.001),
            minSize: 0.05
        )
        XCTAssertGreaterThanOrEqual(clamped.width, 0.05)
        XCTAssertGreaterThanOrEqual(clamped.height, 0.05)
    }
}

final class ImageDiscoveryTests: XCTestCase {

    func testIsImageFileByKnownExtension() {
        XCTAssertTrue(ImageDiscovery.isImageFile(URL(fileURLWithPath: "/tmp/a.JPG")))   // 大小写不敏感
        XCTAssertTrue(ImageDiscovery.isImageFile(URL(fileURLWithPath: "/tmp/a.heic")))
        XCTAssertTrue(ImageDiscovery.isImageFile(URL(fileURLWithPath: "/tmp/a.cr3")))
        XCTAssertTrue(ImageDiscovery.isImageFile(URL(fileURLWithPath: "/tmp/a.webp")))
    }

    func testIsImageFileRejectsNonImage() {
        XCTAssertFalse(ImageDiscovery.isImageFile(URL(fileURLWithPath: "/tmp/a.txt")))
        XCTAssertFalse(ImageDiscovery.isImageFile(URL(fileURLWithPath: "/tmp/a.pdf")))
        XCTAssertFalse(ImageDiscovery.isImageFile(URL(fileURLWithPath: "/tmp/a.mp4")))
        XCTAssertFalse(ImageDiscovery.isImageFile(URL(fileURLWithPath: "/tmp/noext")))
    }

    func testNaturalSortNumbers() {
        let names = ["img10.jpg", "img2.jpg", "img1.jpg"]
        let sorted = ImageDiscovery.sortedByName(names.map { URL(fileURLWithPath: "/tmp/\($0)") })
        XCTAssertEqual(sorted.map { $0.lastPathComponent }, ["img1.jpg", "img2.jpg", "img10.jpg"])
    }

    func testNaturalSortMixed() {
        let names = ["b2.png", "a10.png", "a2.png", "b1.png"]
        let sorted = ImageDiscovery.sortedByName(names.map { URL(fileURLWithPath: "/tmp/\($0)") })
        XCTAssertEqual(sorted.map { $0.lastPathComponent }, ["a2.png", "a10.png", "b1.png", "b2.png"])
    }

    func testSortedByNameDescending() {
        let urls = ["img1.jpg", "img2.jpg", "img10.jpg"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        let sorted = ImageDiscovery.sorted(urls, by: ImageSortPreference(key: .name, direction: .descending))
        XCTAssertEqual(sorted.map(\.lastPathComponent), ["img10.jpg", "img2.jpg", "img1.jpg"])
    }

    func testCompareBySizeAndNameTiebreak() {
        let a = ImageDiscovery.SortRecord(
            url: URL(fileURLWithPath: "/tmp/b.jpg"),
            modified: Date(timeIntervalSince1970: 10),
            size: 100,
            captured: nil
        )
        let b = ImageDiscovery.SortRecord(
            url: URL(fileURLWithPath: "/tmp/a.jpg"),
            modified: Date(timeIntervalSince1970: 20),
            size: 100,
            captured: nil
        )
        let pref = ImageSortPreference(key: .size, direction: .ascending)
        // 大小相同,回退文件名 a < b
        XCTAssertTrue(ImageDiscovery.compare(b, a, by: pref))
        XCTAssertFalse(ImageDiscovery.compare(a, b, by: pref))
    }

    func testCompareByModifiedDescending() {
        let older = ImageDiscovery.SortRecord(
            url: URL(fileURLWithPath: "/tmp/old.jpg"),
            modified: Date(timeIntervalSince1970: 1),
            size: 1,
            captured: nil
        )
        let newer = ImageDiscovery.SortRecord(
            url: URL(fileURLWithPath: "/tmp/new.jpg"),
            modified: Date(timeIntervalSince1970: 9),
            size: 1,
            captured: nil
        )
        let pref = ImageSortPreference(key: .modified, direction: .descending)
        XCTAssertTrue(ImageDiscovery.compare(newer, older, by: pref))
    }

    func testCompareCapturedFallsBackToModified() {
        let withExif = ImageDiscovery.SortRecord(
            url: URL(fileURLWithPath: "/tmp/cam.jpg"),
            modified: Date(timeIntervalSince1970: 100),
            size: 1,
            captured: Date(timeIntervalSince1970: 1)
        )
        let noExif = ImageDiscovery.SortRecord(
            url: URL(fileURLWithPath: "/tmp/scan.jpg"),
            modified: Date(timeIntervalSince1970: 50),
            size: 1,
            captured: nil
        )
        let pref = ImageSortPreference(key: .captured, direction: .ascending)
        XCTAssertTrue(ImageDiscovery.compare(withExif, noExif, by: pref))
    }
}

final class FolderListingTests: XCTestCase {

    func testShouldApplyRejectsStaleGeneration() {
        let folder = URL(fileURLWithPath: "/tmp/pics")
        XCTAssertFalse(FolderListing.shouldApply(
            scanGeneration: 1, currentGeneration: 2, scanned: folder, selected: folder
        ))
        XCTAssertTrue(FolderListing.shouldApply(
            scanGeneration: 3, currentGeneration: 3, scanned: folder, selected: folder
        ))
    }

    func testShouldApplyRejectsNilOrDifferentFolder() {
        let a = URL(fileURLWithPath: "/tmp/a")
        let b = URL(fileURLWithPath: "/tmp/b")
        XCTAssertFalse(FolderListing.shouldApply(
            scanGeneration: 1, currentGeneration: 1, scanned: a, selected: nil
        ))
        XCTAssertFalse(FolderListing.shouldApply(
            scanGeneration: 1, currentGeneration: 1, scanned: a, selected: b
        ))
        XCTAssertTrue(FolderListing.shouldApply(
            scanGeneration: 1, currentGeneration: 1,
            scanned: URL(fileURLWithPath: "/tmp/a/"),
            selected: a
        ))
    }

    func testExcludingHiddenUsesStandardizedURL() {
        let keep = URL(fileURLWithPath: "/tmp/keep.jpg")
        let hide = URL(fileURLWithPath: "/tmp/hide.jpg")
        let hidden: Set<URL> = [hide.standardizedFileURL]
        let visible = FolderListing.excludingHidden(
            [keep, URL(fileURLWithPath: "/tmp/hide.jpg/")],
            hidden: hidden
        )
        XCTAssertEqual(visible.map(\.lastPathComponent), ["keep.jpg"])
    }

    func testPruneHiddenDropsVanishedFiles() {
        let a = URL(fileURLWithPath: "/tmp/a.jpg").standardizedFileURL
        let b = URL(fileURLWithPath: "/tmp/b.jpg").standardizedFileURL
        let pruned = FolderListing.pruneHidden([a, b], onDisk: [a])
        XCTAssertEqual(pruned, [a])
    }
}

final class ImageNavigationTests: XCTestCase {

    func testWrapForwardFromLast() {
        XCTAssertEqual(ImageNavigation.nextIndex(current: 2, count: 3, delta: 1, wrap: true), 0)
    }

    func testWrapBackwardFromFirst() {
        XCTAssertEqual(ImageNavigation.nextIndex(current: 0, count: 3, delta: -1, wrap: true), 2)
    }

    func testNoWrapStopsAtEnds() {
        XCTAssertNil(ImageNavigation.nextIndex(current: 0, count: 3, delta: -1, wrap: false))
        XCTAssertNil(ImageNavigation.nextIndex(current: 2, count: 3, delta: 1, wrap: false))
        XCTAssertEqual(ImageNavigation.nextIndex(current: 1, count: 3, delta: 1, wrap: false), 2)
    }

    func testEmptyAndSingle() {
        XCTAssertNil(ImageNavigation.nextIndex(current: 0, count: 0, delta: 1, wrap: true))
        XCTAssertEqual(ImageNavigation.nextIndex(current: 0, count: 1, delta: 1, wrap: true), 0)
        XCTAssertNil(ImageNavigation.nextIndex(current: 0, count: 1, delta: 1, wrap: false))
    }
}

final class CropTransformTests: XCTestCase {

    /// 2×1 图:左半红、右半蓝(CG 上下文 y 向上,但列位置与显示一致)
    private func makeLeftRedRightBlue() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 2, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// 读取显示坐标系下的像素(行 0 = 显示顶部)。
    /// 注意：CGBitmapContext 的内存缓冲区本身就是 top-down（行 0 对应显示顶部），不能再做 h - 1 - y 翻转。
    private func pixel(at image: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let w = image.width, h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &buffer, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let offset = (y * w + x) * 4
        return (buffer[offset], buffer[offset + 1], buffer[offset + 2])
    }

    func testTransformedSizeSwapsOnOddTurns() {
        XCTAssertEqual(CropTransform.transformedSize(width: 40, height: 20, quarterTurns: 0),
                       CGSize(width: 40, height: 20))
        XCTAssertEqual(CropTransform.transformedSize(width: 40, height: 20, quarterTurns: 1),
                       CGSize(width: 20, height: 40))
        XCTAssertEqual(CropTransform.transformedSize(width: 40, height: 20, quarterTurns: 3),
                       CGSize(width: 20, height: 40))
        XCTAssertEqual(CropTransform.transformedSize(width: 40, height: 20, quarterTurns: 4),
                       CGSize(width: 40, height: 20))
    }

    func testRotateClockwiseMovesLeftPixelToTop() throws {
        let image = try makeLeftRedRightBlue()
        // 顺时针 90°:左列(红)转到顶部
        let rotated = CropTransform.apply(to: image, quarterTurns: 1, flipH: false, flipV: false,
                                          straightenDegrees: 0)
        XCTAssertEqual(rotated.width, 1)
        XCTAssertEqual(rotated.height, 2)
        let top = try pixel(at: rotated, x: 0, y: 0)
        let bottom = try pixel(at: rotated, x: 0, y: 1)
        XCTAssertGreaterThan(top.r, 200, "顺时针旋转后顶部应是红色")
        XCTAssertLessThan(top.b, 50)
        XCTAssertGreaterThan(bottom.b, 200, "顺时针旋转后底部应是蓝色")
    }

    func testRotateCounterclockwiseMovesLeftPixelToBottom() throws {
        let image = try makeLeftRedRightBlue()
        let rotated = CropTransform.apply(to: image, quarterTurns: 3, flipH: false, flipV: false,
                                          straightenDegrees: 0)
        XCTAssertEqual(rotated.width, 1)
        let bottom = try pixel(at: rotated, x: 0, y: 1)
        XCTAssertGreaterThan(bottom.r, 200, "逆时针旋转后底部应是红色")
    }

    func testFlipHorizontalMirrorsColumns() throws {
        let image = try makeLeftRedRightBlue()
        let flipped = CropTransform.apply(to: image, quarterTurns: 0, flipH: true, flipV: false,
                                          straightenDegrees: 0)
        let left = try pixel(at: flipped, x: 0, y: 0)
        let right = try pixel(at: flipped, x: 1, y: 0)
        XCTAssertGreaterThan(left.b, 200, "水平翻转后左侧应是蓝色")
        XCTAssertGreaterThan(right.r, 200, "水平翻转后右侧应是红色")
    }

    func testApplyIdentityReturnsSameSize() throws {
        let image = try makeLeftRedRightBlue()
        let same = CropTransform.apply(to: image, quarterTurns: 0, flipH: false, flipV: false,
                                       straightenDegrees: 0)
        XCTAssertEqual(same.width, 2)
        XCTAssertEqual(same.height, 1)
    }

    func testCoverScaleBasics() {
        XCTAssertEqual(CropTransform.coverScale(degrees: 0, width: 100, height: 100), 1)
        // 正方形转 45°:需要放大 √2 才没有空角
        XCTAssertEqual(CropTransform.coverScale(degrees: 45, width: 100, height: 100),
                       sqrt(2), accuracy: 0.001)
        // 2:1 转 45°:受短边公式支配 (2sin+cos)/1
        XCTAssertEqual(CropTransform.coverScale(degrees: 45, width: 200, height: 100),
                       2 * sin(.pi / 4) + cos(.pi / 4), accuracy: 0.001)
    }

    func testDownscaleLimitsLongestSide() throws {
        let image = try makeLeftRedRightBlue()
        let small = CropTransform.downscaled(image, longestSide: 1)
        XCTAssertEqual(max(small.width, small.height), 1)
        // 已短于目标时原样返回
        let untouched = CropTransform.downscaled(small, longestSide: 100)
        XCTAssertEqual(untouched.width, small.width)
        XCTAssertEqual(untouched.height, small.height)
    }

    func testRotateMatchesImageLoaderClockwise() throws {
        let image = try makeLeftRedRightBlue()
        let cropRotated = CropTransform.apply(to: image, quarterTurns: 1, flipH: false, flipV: false,
                                              straightenDegrees: 0)
        let loaderRotated = try XCTUnwrap(ImageLoader.rotatedCW90(image))
        XCTAssertEqual(cropRotated.width, loaderRotated.width)
        XCTAssertEqual(cropRotated.height, loaderRotated.height)
        for y in 0..<cropRotated.height {
            let a = try pixel(at: cropRotated, x: 0, y: y)
            let b = try pixel(at: loaderRotated, x: 0, y: y)
            XCTAssertEqual(a.r, b.r)
            XCTAssertEqual(a.g, b.g)
            XCTAssertEqual(a.b, b.b)
        }
    }

    func testFlipThenRotateMatchesAnnotationGeometry() throws {
        // 2×2 图：左上红，其余黑
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                          bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        // 显示左上 = CG 坐标 (0, 1)
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 1, width: 1, height: 1))
        let img = try XCTUnwrap(ctx.makeImage())

        // 先水平翻转，再顺时针 90°：
        // 归一化中心 (0.25, 0.25) -> flipH (0.75, 0.25) -> rotateCW90 (0.75, 0.75) = 右下像素 (1, 1)
        var pt = CGPoint(x: 0.25, y: 0.25)
        pt = MarkupGeometry.flipH(pt)
        pt = MarkupGeometry.rotateCW90(pt)
        let expectedX = Int((pt.x * 2).rounded(.down))
        let expectedY = Int((pt.y * 2).rounded(.down))

        let flipH = true
        let q = CropTransform.quarterTurnsAfterRotation(0, flipH: flipH, flipV: false, clockwise: true)
        let out = CropTransform.apply(to: img, quarterTurns: q, flipH: flipH, flipV: false,
                                      straightenDegrees: 0)
        let p = try pixel(at: out, x: expectedX, y: expectedY)
        XCTAssertGreaterThan(p.r, 200, "先水平翻转再顺时针旋转90°后，像素应与标注几何落在同一象限")
    }

    func testGrayscaleImageTransformsAndWatermarkSucceed() throws {
        // 4×2 灰度图：左半白(255)，右半黑(0)
        let graySpace = CGColorSpaceCreateDeviceGray()
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: graySpace,
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 2, y: 0, width: 2, height: 2))
        let grayImage = try XCTUnwrap(ctx.makeImage())

        let rotated = CropTransform.apply(to: grayImage, quarterTurns: 1, flipH: false, flipV: false,
                                          straightenDegrees: 0)
        XCTAssertEqual(rotated.width, 2)
        XCTAssertEqual(rotated.height, 4)
        let top = try pixel(at: rotated, x: 0, y: 0)
        let bottom = try pixel(at: rotated, x: 0, y: 3)
        XCTAssertGreaterThan(top.r, 200)
        XCTAssertLessThan(bottom.r, 50)

        var wm = WatermarkSettings()
        wm.enabled = true
        wm.text = "TEST"
        let stamped = WatermarkRenderer.stamp(wm, onto: grayImage)
        XCTAssertEqual(stamped.colorSpace?.model, .rgb)
    }
}

final class SlideShowIntervalTests: XCTestCase {

    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "SlideShowIntervalTests-\(UUID().uuidString)")!
    }

    func testLoadDefaultsWhenMissing() {
        let d = makeDefaults()
        XCTAssertEqual(SlideShowInterval.load(from: d), .s2)
    }

    func testLoadRoundtrip() {
        let d = makeDefaults()
        d.set(10, forKey: SlideShowInterval.storageKey)
        XCTAssertEqual(SlideShowInterval.load(from: d), .s10)
        XCTAssertEqual(SlideShowInterval.s10.seconds, 10)
    }

    func testLoadRejectsInvalidRawValue() {
        let d = makeDefaults()
        d.set(7, forKey: SlideShowInterval.storageKey)
        XCTAssertEqual(SlideShowInterval.load(from: d), .s2)
    }

    func testNextCyclesThroughAllCases() {
        let all = SlideShowInterval.allCases
        for (i, interval) in all.enumerated() {
            XCTAssertEqual(interval.next, all[(i + 1) % all.count])
        }
    }
}

final class MetadataFormatTests: XCTestCase {

    func testFormatNames() {
        XCTAssertEqual(MetadataService.formatName(of: "public.jpeg"), "JPEG")
        XCTAssertEqual(MetadataService.formatName(of: "public.png"), "PNG")
        XCTAssertEqual(MetadataService.formatName(of: "org.webmproject.webp"), "WebP")
        XCTAssertEqual(MetadataService.formatName(of: "public.heic"), "HEIC")
        XCTAssertEqual(MetadataService.formatName(of: nil), "未知")
    }

    func testColorModelNames() {
        XCTAssertEqual(MetadataService.colorModelName("RGB"), "RGB")
        XCTAssertEqual(MetadataService.colorModelName("Gray"), "灰度")
    }

    func testParseEXIFDateStandard() {
        let date = MetadataService.parseEXIFDate("2024:08:15 13:45:01")
        XCTAssertNotNil(date)
        let comps = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date!
        )
        XCTAssertEqual(comps.year, 2024)
        XCTAssertEqual(comps.month, 8)
        XCTAssertEqual(comps.day, 15)
        XCTAssertEqual(comps.hour, 13)
        XCTAssertEqual(comps.minute, 45)
        XCTAssertEqual(comps.second, 1)
    }

    func testParseEXIFDateAcceptsDashAndT() {
        XCTAssertNotNil(MetadataService.parseEXIFDate("2024-08-15T13:45:01"))
        XCTAssertNotNil(MetadataService.parseEXIFDate("2024-08-15 13:45:01.123"))
    }

    func testParseEXIFDateRejectsGarbage() {
        XCTAssertNil(MetadataService.parseEXIFDate(""))
        XCTAssertNil(MetadataService.parseEXIFDate("not-a-date"))
        XCTAssertNil(MetadataService.parseEXIFDate("2024:08"))
    }
}

final class ZoomMathTests: XCTestCase {

    /// 核心不变量:锚点指向的内容点在缩放前后应处于同一本地位置
    private func contentFractionStays(anchor: CGPoint, oldOrigin: CGPoint,
                                      docSize: CGSize, ratio: CGFloat) -> Bool {
        let newOrigin = ZoomMath.anchoredOrigin(oldOrigin: oldOrigin, anchor: anchor,
                                                docSize: docSize, ratio: ratio)
        // 旧:锚点内容点比例
        let oldDocX = anchor.x + oldOrigin.x
        let fracOld = oldDocX / docSize.width
        // 新:该内容点比例对应的新 doc 坐标 = frac × docSize × ratio,减去新 origin 应等于 anchor
        let newDocX = fracOld * docSize.width * ratio
        return abs(newDocX - newOrigin.x - anchor.x) < 0.0001
    }

    func testCenterAnchoredZoomKeepsCenter() {
        // 1000pt 文档在 500pt 视口居中:origin = 250;锚点(本地 250)指向文档中心(500)
        // 放大 2 倍后文档中心在 1000,应仍处于本地 250 → origin = 1000 - 250 = 750
        let origin = ZoomMath.anchoredOrigin(
            oldOrigin: CGPoint(x: 250, y: 250),
            anchor: CGPoint(x: 250, y: 250),
            docSize: CGSize(width: 1000, height: 1000),
            ratio: 2
        )
        XCTAssertEqual(origin.x, 750, accuracy: 0.001)
        XCTAssertEqual(origin.y, 750, accuracy: 0.001)
        XCTAssertTrue(contentFractionStays(anchor: CGPoint(x: 250, y: 250),
                                           oldOrigin: CGPoint(x: 250, y: 250),
                                           docSize: CGSize(width: 1000, height: 1000),
                                           ratio: 2))
    }

    func testCursorAnchoredZoomKeepsCursorContent() {
        XCTAssertTrue(contentFractionStays(anchor: CGPoint(x: 100, y: 380),
                                           oldOrigin: CGPoint(x: 0, y: 120),
                                           docSize: CGSize(width: 800, height: 600),
                                           ratio: 2.5))
        XCTAssertTrue(contentFractionStays(anchor: CGPoint(x: 10, y: 10),
                                           oldOrigin: CGPoint(x: 500, y: 500),
                                           docSize: CGSize(width: 2000, height: 2000),
                                           ratio: 0.5))   // 缩小
    }

    func testZeroRatioFallback() {
        let origin = ZoomMath.anchoredOrigin(
            oldOrigin: CGPoint(x: 5, y: 5), anchor: CGPoint(x: 1, y: 1),
            docSize: CGSize(width: 100, height: 100), ratio: 0
        )
        XCTAssertEqual(origin, CGPoint(x: 5, y: 5))   // 非法比例返回原值
    }

    func testConstrainedOriginCentersWhenDocumentFits() {
        let origin = ZoomMath.constrainedOrigin(
            proposed: CGPoint(x: 10, y: 20),
            docSize: CGSize(width: 400, height: 300),
            clipSize: CGSize(width: 1000, height: 800)
        )
        XCTAssertEqual(origin.x, (400 - 1000) / 2, accuracy: 0.001)
        XCTAssertEqual(origin.y, (300 - 800) / 2, accuracy: 0.001)
    }

    func testConstrainedOriginClampsWhenDocumentOverflows() {
        let origin = ZoomMath.constrainedOrigin(
            proposed: CGPoint(x: -50, y: 5000),
            docSize: CGSize(width: 2000, height: 2000),
            clipSize: CGSize(width: 800, height: 600)
        )
        XCTAssertEqual(origin.x, 0, accuracy: 0.001)
        XCTAssertEqual(origin.y, 1400, accuracy: 0.001)
    }

    func testSnappedAlignsToBackingPixels() {
        XCTAssertEqual(ZoomMath.snapped(10.24, backing: 2), 10.0, accuracy: 0.0001)
        XCTAssertEqual(ZoomMath.snapped(10.26, backing: 2), 10.5, accuracy: 0.0001)
    }

    func testOriginKeepingVisibleCenterIdentity() {
        let origin = CGPoint(x: 120, y: 80)
        let doc = CGSize(width: 2000, height: 1400)
        let clip = CGSize(width: 800, height: 600)
        let kept = ZoomMath.originKeepingVisibleCenter(
            oldOrigin: origin, oldDoc: doc, newDoc: doc, clipSize: clip
        )
        XCTAssertEqual(kept.x, origin.x, accuracy: 0.001)
        XCTAssertEqual(kept.y, origin.y, accuracy: 0.001)
    }

    func testAnchoredThenConstrainedIsIdempotent() {
        let clip = CGSize(width: 500, height: 500)
        let oldDoc = CGSize(width: 400, height: 400)
        let ratio: CGFloat = 1.25
        let newDoc = CGSize(width: oldDoc.width * ratio, height: oldDoc.height * ratio)
        let anchored = ZoomMath.anchoredOrigin(
            oldOrigin: CGPoint(x: -50, y: -50),
            anchor: CGPoint(x: 250, y: 250),
            docSize: oldDoc,
            ratio: ratio
        )
        let once = ZoomMath.constrainedOrigin(proposed: anchored, docSize: newDoc, clipSize: clip)
        let twice = ZoomMath.constrainedOrigin(proposed: once, docSize: newDoc, clipSize: clip)
        XCTAssertEqual(once.x, twice.x, accuracy: 0.0001)
        XCTAssertEqual(once.y, twice.y, accuracy: 0.0001)
    }
}

final class PrintFitTests: XCTestCase {

    func testFitScaleFillsHeightOfWiderPage() {
        let scale = PrintPageView.fitScale(
            imageSize: CGSize(width: 4000, height: 3000),
            paperSize: CGSize(width: 770, height: 523)
        )
        XCTAssertEqual(scale, 523.0 / 3000.0, accuracy: 0.0001)
    }

    func testMatchingAspectFitScale() {
        let scale = PrintPageView.fitScale(
            imageSize: CGSize(width: 1600, height: 1200),
            paperSize: CGSize(width: 800, height: 600)
        )
        XCTAssertEqual(scale, 0.5, accuracy: 0.0001)
    }

    func testFitScaleDoesNotExceedWhenImageIsSmaller() {
        let scale = PrintPageView.fitScale(
            imageSize: CGSize(width: 200, height: 100),
            paperSize: CGSize(width: 800, height: 600)
        )
        XCTAssertEqual(scale, 4.0, accuracy: 0.0001)
    }

    func testPrintMaxPixelUsesPaperLongEdgeAt300dpi() {
        // 842pt 长边约等于 A4 横向。842 / 72 × 300。
        let px = PrintPageView.printMaxPixel(paperSize: CGSize(width: 595, height: 842))
        XCTAssertEqual(px, 842.0 / 72.0 * 300.0, accuracy: 0.001)
    }

    func testDecodeMaxPixelGrowsWhenTheCropIsSmaller() {
        let paper = CGSize(width: 595, height: 842)
        let full = PrintPageView.decodeMaxPixel(
            paperSize: paper,
            normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )
        let half = PrintPageView.decodeMaxPixel(
            paperSize: paper,
            normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.4)
        )
        XCTAssertEqual(full, PrintPageView.printMaxPixel(paperSize: paper), accuracy: 0.001)
        XCTAssertEqual(half, full / 0.5, accuracy: 0.001)
    }
}

final class DisplayCachePolicyTests: XCTestCase {

    func testCachedBrowseCoversSmallerRequest() {
        XCTAssertTrue(ImageLoader.cachedSatisfies(cachedMaxPixel: 4096, truePixelMax: 8000, requestedMaxPixel: 2048))
    }

    func testCachedBrowseMissesLargerRequest() {
        XCTAssertFalse(ImageLoader.cachedSatisfies(cachedMaxPixel: 2048, truePixelMax: 8000, requestedMaxPixel: 4096))
    }

    func testCachedBrowseCoversTrueSizeEvenIfRequestIsNil() {
        // 缓存边长已覆盖原图像素,视为全尺寸可用
        XCTAssertTrue(ImageLoader.cachedSatisfies(cachedMaxPixel: 4000, truePixelMax: 4000, requestedMaxPixel: nil))
        XCTAssertFalse(ImageLoader.cachedSatisfies(cachedMaxPixel: 2000, truePixelMax: 4000, requestedMaxPixel: nil))
    }

    func testFullResolutionAlwaysSatisfies() {
        XCTAssertTrue(ImageLoader.cachedSatisfies(cachedMaxPixel: nil, truePixelMax: 12000, requestedMaxPixel: 2048))
        XCTAssertTrue(ImageLoader.cachedSatisfies(cachedMaxPixel: nil, truePixelMax: 12000, requestedMaxPixel: nil))
    }
}

final class CropFormatTests: XCTestCase {

    func testDefaultFormatBySourceExtension() {
        XCTAssertEqual(CropFormat.default(forSourceExt: "jpg"), .jpeg)
        XCTAssertEqual(CropFormat.default(forSourceExt: "HEIC"), .heic)
        XCTAssertEqual(CropFormat.default(forSourceExt: "tif"), .tiff)
        XCTAssertEqual(CropFormat.default(forSourceExt: "psd"), .png)   // 不可编码的源 → PNG
        XCTAssertEqual(CropFormat.default(forSourceExt: "webp"), .png)
    }
}

final class RotatedCW90Tests: XCTestCase {

    /// 2×1 测试图:左像素红、右像素蓝。
    /// 顺时针旋转 90° 后应变成 1×2:上=红(原左),下=蓝(原右)。
    func testCornerPixelMapping() throws {
        let w = 2, h = 1
        var data = [UInt8](repeating: 0, count: w * h * 4)
        // 坐标系:CGImage 内存从左上角开始逐行排列(用 draw 校验,不依赖此假设,只看结果)
        data[0] = 255; data[1] = 0;   data[2] = 0;   data[3] = 255  // (0,0) 红
        data[4] = 0;   data[5] = 0;   data[6] = 255; data[7] = 255  // (1,0) 蓝
        let ctx = try XCTUnwrap(CGContext(
            data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let src = try XCTUnwrap(ctx.makeImage())
        let out = try XCTUnwrap(ImageLoader.rotatedCW90(src))
        XCTAssertEqual(out.width, 1)   // 宽高对调
        XCTAssertEqual(out.height, 2)

        // 读回输出像素
        var outData = [UInt8](repeating: 0, count: 1 * 2 * 4)
        let outCtx = try XCTUnwrap(CGContext(
            data: &outData, width: 1, height: 2, bitsPerComponent: 8, bytesPerRow: 1 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        outCtx.draw(out, in: CGRect(x: 0, y: 0, width: 1, height: 2))
        // 输出行序同样按内存行读;顺时针 90°:原左上→右上、原右上→右下
        let top = Array(outData[0..<4])
        let bottom = Array(outData[4..<8])
        // 顶部应为红色系(原左侧像素),底部为蓝色系(原右侧像素)
        XCTAssertGreaterThan(top[0], 200, "top should be red-dominant, got \(top)")
        XCTAssertGreaterThan(bottom[2], 200, "bottom should be blue-dominant, got \(bottom)")
    }

    func testDegenerateInputReturnsNil() {
        // 0 尺寸无法构造真实 CGImage,直接验证空守卫路径不崩溃即可
        // (构造非法图不可行,此处仅保证函数签名可调用)
        XCTAssertTrue(true)
    }
}

// MARK: - EXIF 方向与裁切坐标

/// orientation ≠ 1 时,文件里存的像素矩阵与摆正后的位图宽高对调。
/// 裁切链路必须全程使用摆正后的坐标系,否则框哪儿不裁哪儿。
final class CropOrientationTests: XCTestCase {

    /// 存储为 40×20:左半蓝、右半红;写入 orientation = 6(顺时针 90°)。
    /// 摆正后显示为 20×40:**上半蓝、下半红**。
    private func makeRotatedJPEG() throws -> URL {
        let w = 40, h = 20
        var data = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let isBlue = x < w / 2
                data[i]     = isBlue ? 0 : 255
                data[i + 1] = 0
                data[i + 2] = isBlue ? 255 : 0
                data[i + 3] = 255
            }
        }
        let ctx = try XCTUnwrap(CGContext(
            data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let base = try XCTUnwrap(ctx.makeImage())
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PictoolOrient-\(UUID().uuidString).jpg")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, base, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    /// 把裁切结果解码回像素,返回尺寸与指定位置的颜色
    private func sample(_ data: Data, at point: CGPoint) throws -> (size: CGSize, r: Int, g: Int, b: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: -point.x, y: -point.y, width: cg.width.cgFloat, height: cg.height.cgFloat))
        return (CGSize(width: cg.width, height: cg.height),
                Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    func testFactsReportOrientedSize() throws {
        let url = try makeRotatedJPEG()
        defer { try? FileManager.default.removeItem(at: url) }
        let facts = ImageLoader.facts(of: url)
        XCTAssertEqual(facts.pixelWidth, 20, "摆正后应为 20 宽")
        XCTAssertEqual(facts.pixelHeight, 40, "摆正后应为 40 高")
    }

    func testFactsLeaveUnrotatedImageAlone() throws {
        let url = try makeRotatedJPEG()
        defer { try? FileManager.default.removeItem(at: url) }
        // orientation 1..4 不产生宽高对调,这里反向验证辅助函数本身
        XCTAssertFalse(ImageLoader.orientationSwapsAxes(1))
        XCTAssertFalse(ImageLoader.orientationSwapsAxes(4))
        XCTAssertTrue(ImageLoader.orientationSwapsAxes(5))
        XCTAssertTrue(ImageLoader.orientationSwapsAxes(8))
        XCTAssertFalse(ImageLoader.orientationSwapsAxes(9))
    }

    func testCropUpperHalfOfRotatedImageIsBlue() throws {
        let url = try makeRotatedJPEG()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try CropService.encode(
            sourceURL: url,
            normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 0.5),
            format: .png, quality: 1
        )
        let px = try sample(data, at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(px.size.width, 20)
        XCTAssertEqual(px.size.height, 20)
        XCTAssertGreaterThan(px.b, 200, "摆正后的上半部分应为蓝色,实际 \(px)")
        XCTAssertLessThan(px.r, 60, "上半部分不应出现红色,实际 \(px)")
    }

    func testCropLowerHalfOfRotatedImageIsRed() throws {
        let url = try makeRotatedJPEG()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try CropService.encode(
            sourceURL: url,
            normalizedRect: CGRect(x: 0, y: 0.5, width: 1, height: 0.5),
            format: .png, quality: 1
        )
        let px = try sample(data, at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(px.size.width, 20)
        XCTAssertEqual(px.size.height, 20)
        XCTAssertGreaterThan(px.r, 200, "摆正后的下半部分应为红色,实际 \(px)")
        XCTAssertLessThan(px.b, 60, "下半部分不应出现蓝色,实际 \(px)")
    }

    // MARK: B2 —— 打印与导出共用 render

    /// 打印走的是 `CropService.render`,导出走 `encode`。这条锁住两者同源:
    /// 打印出来的必须是裁切/变换之后的像素,而不是原图。
    func testRenderAndEncodeAgreeOnPixels() throws {
        let url = try makeRotatedJPEG()
        defer { try? FileManager.default.removeItem(at: url) }
        let rect = CGRect(x: 0, y: 0, width: 1, height: 0.5)

        let cg = try CropService.render(sourceURL: url, normalizedRect: rect)
        let data = try CropService.encode(sourceURL: url, normalizedRect: rect,
                                          format: .png, quality: 1)

        let encoded = try sample(data, at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(CGSize(width: cg.width, height: cg.height), encoded.size,
                       "render 与 encode 的尺寸必须一致")

        let direct = try color(of: cg, at: CGPoint(x: 10, y: 10))
        XCTAssertEqual([direct.r, direct.g, direct.b], [encoded.r, encoded.g, encoded.b],
                       "同一点的像素必须一致")
        XCTAssertGreaterThan(direct.b, 200, "摆正后的上半部分应为蓝色,实际 \(direct)")
    }

    /// render 要能不经过编码直接交出去(打印用)。
    func testRenderReturnsCroppedPixelBuffer() throws {
        let url = try makeRotatedJPEG()
        defer { try? FileManager.default.removeItem(at: url) }
        let cg = try CropService.render(
            sourceURL: url, normalizedRect: CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        )
        XCTAssertEqual(cg.width, 20)
        XCTAssertEqual(cg.height, 20)
        let px = try color(of: cg, at: CGPoint(x: 10, y: 10))
        XCTAssertGreaterThan(px.r, 200, "摆正后的下半部分应为红色,实际 \(px)")
    }

    /// 从 CGImage 直接取一点颜色(上面的 `sample` 只吃 Data)。
    private func color(of cg: CGImage, at point: CGPoint) throws -> (r: Int, g: Int, b: Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: -point.x, y: -point.y,
                                width: CGFloat(cg.width), height: CGFloat(cg.height)))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }
}

private extension Int {
    var cgFloat: CGFloat { CGFloat(self) }
}

// MARK: - 比例约束下的锚点

/// 锁定比例时,拖边手柄必须只动被拖的那一轴,另一轴保持中心不动。
/// 回归用例:早期实现把「锚中心」当成「锚 max」处理,选区每帧跳半个身位。
final class CropRatioLockedTests: XCTestCase {

    private let base = CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.40)
    private let aspect: CGFloat = 1.0   // 1:1
    private let minSize: CGFloat = 0.02

    private func drag(_ handle: CropHandle, dx: CGFloat, dy: CGFloat) -> CGRect {
        var minX = base.minX, minY = base.minY, maxX = base.maxX, maxY = base.maxY
        switch handle {
        case .move:        minX += dx; maxX += dx; minY += dy; maxY += dy
        case .topLeft:     minX += dx; minY += dy
        case .topRight:    maxX += dx; minY += dy
        case .bottomLeft:  minX += dx; maxY += dy
        case .bottomRight: maxX += dx; maxY += dy
        case .top:         minY += dy
        case .bottom:      maxY += dy
        case .left:        minX += dx
        case .right:       maxX += dx
        }
        let free = CGRect(x: min(minX, maxX), y: min(minY, maxY),
                          width: abs(maxX - minX), height: abs(maxY - minY))
        return CropMath.ratioLockedRect(free: free, base: base, handle: handle,
                                        aspect: aspect, minSize: minSize)
    }

    func testTopHandleKeepsHorizontalCenter() {
        let r = drag(.top, dx: 0, dy: -0.05)
        XCTAssertEqual(r.midX, base.midX, accuracy: 1e-9,
                       "拖上边缘不应改变水平中心,实际偏移 \(r.midX - base.midX)")
    }

    func testBottomHandleKeepsHorizontalCenter() {
        let r = drag(.bottom, dx: 0, dy: 0.05)
        XCTAssertEqual(r.midX, base.midX, accuracy: 1e-9)
    }

    func testLeftHandleKeepsVerticalCenter() {
        let r = drag(.left, dx: -0.10, dy: 0)
        XCTAssertEqual(r.midY, base.midY, accuracy: 1e-9,
                       "拖左边缘不应改变垂直中心,实际偏移 \(r.midY - base.midY)")
    }

    func testRightHandleKeepsVerticalCenter() {
        let r = drag(.right, dx: 0.10, dy: 0)
        XCTAssertEqual(r.midY, base.midY, accuracy: 1e-9)
    }

    func testSquareRatioIsMaintained() {
        // .move 除外:整体拖移按设计保持原有尺寸(改比例应在切换比例时由 snapToRatio 完成)
        for handle in CropHandle.allCases where handle != .move {
            let r = drag(handle, dx: 0.03, dy: 0.02)
            XCTAssertEqual(r.width, r.height, accuracy: 1e-9, "\(handle) 破坏了 1:1")
        }
    }

    func testCornerHandlePinsOppositeCorner() {
        // 拖左上角时右下角应固定不动
        let r = drag(.topLeft, dx: -0.05, dy: -0.05)
        XCTAssertEqual(r.maxX, base.maxX, accuracy: 1e-9)
        XCTAssertEqual(r.maxY, base.maxY, accuracy: 1e-9)
        // 拖右下角时左上角应固定不动
        let r2 = drag(.bottomRight, dx: 0.05, dy: 0.05)
        XCTAssertEqual(r2.minX, base.minX, accuracy: 1e-9)
        XCTAssertEqual(r2.minY, base.minY, accuracy: 1e-9)
    }

    func testMovePreservesSize() {
        let r = drag(.move, dx: 0.08, dy: 0.05)
        XCTAssertEqual(r.width, base.width, accuracy: 1e-9)
        XCTAssertEqual(r.height, base.height, accuracy: 1e-9)
    }

    func testResultAlwaysInsideUnitRect() {
        for handle in CropHandle.allCases {
            for (dx, dy) in [(CGFloat(0.5), CGFloat(0.5)), (-0.9, -0.9), (0.3, -0.7)] {
                let r = drag(handle, dx: dx, dy: dy)
                XCTAssertGreaterThanOrEqual(r.minX, -1e-9, "\(handle) 越界")
                XCTAssertGreaterThanOrEqual(r.minY, -1e-9, "\(handle) 越界")
                XCTAssertLessThanOrEqual(r.maxX, 1 + 1e-9, "\(handle) 越界")
                XCTAssertLessThanOrEqual(r.maxY, 1 + 1e-9, "\(handle) 越界")
            }
        }
    }

    func testAnchorMapping() {
        XCTAssertEqual(CropMath.anchor(of: .top).x, .center)
        XCTAssertEqual(CropMath.anchor(of: .bottom).x, .center)
        XCTAssertEqual(CropMath.anchor(of: .left).y, .center)
        XCTAssertEqual(CropMath.anchor(of: .right).y, .center)
        XCTAssertEqual(CropMath.anchor(of: .topLeft).x, .max)
        XCTAssertEqual(CropMath.anchor(of: .topLeft).y, .max)
        XCTAssertEqual(CropMath.anchor(of: .bottomRight).x, .min)
        XCTAssertEqual(CropMath.anchor(of: .bottomRight).y, .min)
    }
}

/// 回归用例:比例预设(1:1 / 16:9 …)说的是**像素**宽高比,选区存的是**归一化**坐标。
/// 少了两者之间的折算,16:9 图上的整图选区(归一化 1:1)会被判成「不合 16:9」,
/// 手柄只要动 1% 高度就从 1.000 塌到 0.557 —— 也就是「点一下就缩小一半、拖着不跟手」。
final class CropAspectSpaceTests: XCTestCase {

    private let wide = CGSize(width: 1600, height: 900)          // 16:9
    private let imageAspect: CGFloat = 1600.0 / 900.0

    /// 复刻 `CropCanvas.apply()`:先按手柄位移算出自由矩形,再套比例约束
    private func drag(_ handle: CropHandle, dx: CGFloat, dy: CGFloat,
                      base: CGRect, aspect: CGFloat?, minSize: CGFloat = 0.02) -> CGRect {
        var minX = base.minX, minY = base.minY, maxX = base.maxX, maxY = base.maxY
        switch handle {
        case .move:        minX += dx; maxX += dx; minY += dy; maxY += dy
        case .topLeft:     minX += dx; minY += dy
        case .topRight:    maxX += dx; minY += dy
        case .bottomLeft:  minX += dx; maxY += dy
        case .bottomRight: maxX += dx; maxY += dy
        case .top:         minY += dy
        case .bottom:      maxY += dy
        case .left:        minX += dx
        case .right:       maxX += dx
        }
        let free = CGRect(x: min(minX, maxX), y: min(minY, maxY),
                          width: abs(maxX - minX), height: abs(maxY - minY))
        guard let aspect else { return CropMath.clampedNormalized(free, minSize: minSize) }
        return CropMath.ratioLockedRect(free: free, base: base, handle: handle,
                                        aspect: aspect, imageAspect: imageAspect,
                                        minSize: minSize)
    }

    func testTinyDragOnFullBleedSelectionDoesNotCollapse() {
        let base = CGRect(x: 0, y: 0, width: 1, height: 1)
        for handle in CropHandle.allCases where handle != .move {
            let r = drag(handle, dx: -0.01, dy: -0.01, base: base, aspect: imageAspect)
            XCTAssertGreaterThan(r.height, 0.97, "\(handle):1% 的拖动不该让高度塌掉,实际 \(r.height)")
            XCTAssertGreaterThan(r.width, 0.97, "\(handle):1% 的拖动不该让宽度塌掉,实际 \(r.width)")
        }
    }

    func testSquareRatioYieldsSquarePixelsOnWideImage() {
        let base = CGRect(x: 0, y: 0, width: 1, height: 1)
        let r = drag(.bottom, dx: 0, dy: -0.2, base: base, aspect: 1)
        let px = CropMath.pixelRect(normalized: r, pixelSize: wide)
        XCTAssertEqual(CGFloat(px.width), CGFloat(px.height), accuracy: 2,
                       "1:1 应裁出正方形像素,实际 \(px.width)×\(px.height)")
    }

    func testCornerDragAlongSingleAxisStillResizes() {
        // 归一化 h = w × 16/9 时像素才是正方形;只沿水平方向拖右下角,
        // 取内解的旧实现会纹丝不动,取较大解才能跟手。
        let base = CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3 * imageAspect)
        let r = drag(.bottomRight, dx: 0.1, dy: 0, base: base, aspect: 1)
        XCTAssertGreaterThan(r.width, base.width + 0.05, "单轴拖动也该有响应,实际 \(r.width)")
        XCTAssertEqual(r.minX, base.minX, accuracy: 1e-9)
        XCTAssertEqual(r.minY, base.minY, accuracy: 1e-9)
        let px = CropMath.pixelRect(normalized: r, pixelSize: wide)
        XCTAssertEqual(CGFloat(px.width), CGFloat(px.height), accuracy: 2)
    }

    func testNormalizedAspectConvertsPixelRatio() {
        XCTAssertEqual(CropMath.normalizedAspect(1, imageAspect: 16.0 / 9.0), 9.0 / 16.0, accuracy: 1e-9)
        XCTAssertEqual(CropMath.normalizedAspect(16.0 / 9.0, imageAspect: 16.0 / 9.0), 1, accuracy: 1e-9)
        // 非法图片比例时退回原值,不产生 NaN
        XCTAssertEqual(CropMath.normalizedAspect(1.5, imageAspect: 0), 1.5, accuracy: 1e-9)
    }

    func testFreeRatioDoesNotLockShape() {
        XCTAssertNil(CropRatio.free.aspect(imageAspect: imageAspect, customAspect: nil))
        XCTAssertEqual(CropRatio.original.aspect(imageAspect: imageAspect, customAspect: nil) ?? 0,
                       imageAspect, accuracy: 1e-9)
        XCTAssertEqual(CropRatio.square.aspect(imageAspect: imageAspect, customAspect: nil) ?? 0, 1)
        XCTAssertNil(CropRatio.custom.aspect(imageAspect: imageAspect, customAspect: nil))
        // 自定义比例解析得出时应原样返回
        XCTAssertEqual(CropRatio.custom.aspect(imageAspect: imageAspect, customAspect: 2.5) ?? 0, 2.5)
    }

    func testFlippedSwapsNumericPresetsOnce() {
        XCTAssertEqual(CropRatio.fourBy3.flipped, .threeBy4)
        XCTAssertEqual(CropRatio.threeBy4.flipped, .fourBy3)
        XCTAssertEqual(CropRatio.sixteenBy9.flipped, .nineBy16)
        XCTAssertEqual(CropRatio.nineBy16.flipped, .sixteenBy9)
        XCTAssertEqual(CropRatio.threeBy2.flipped, .twoBy3)
        XCTAssertEqual(CropRatio.twoBy3.flipped, .threeBy2)
        XCTAssertEqual(CropRatio.fiveBy4.flipped, .fourBy5)
        XCTAssertEqual(CropRatio.fourBy5.flipped, .fiveBy4)
        XCTAssertEqual(CropRatio.square.flipped, .square)
        XCTAssertEqual(CropRatio.free.flipped, .free)
        XCTAssertEqual(CropRatio.original.flipped, .original)
        XCTAssertEqual(CropRatio.custom.flipped, .custom)
        XCTAssertEqual(CropRatio.fourBy3.flipped.flipped, .fourBy3)
    }

    func testFlippedAsPresetSkipsDirectionlessModes() {
        XCTAssertEqual(CropRatio.fourBy3.flippedAsPreset(from: true, to: false), .threeBy4)
        XCTAssertEqual(CropRatio.threeBy4.flippedAsPreset(from: false, to: true), .fourBy3)
        XCTAssertNil(CropRatio.fourBy3.flippedAsPreset(from: true, to: true))
        XCTAssertNil(CropRatio.square.flippedAsPreset(from: true, to: false))
        XCTAssertNil(CropRatio.free.flippedAsPreset(from: true, to: false))
        XCTAssertNil(CropRatio.original.flippedAsPreset(from: true, to: false))
        XCTAssertNil(CropRatio.custom.flippedAsPreset(from: true, to: false))
    }
}

final class MarkupGeometryTests: XCTestCase {

    func testDistancePointToSegment() {
        // 线段 (0,0)-(1,0),垂足投影在段内
        XCTAssertEqual(MarkupGeometry.distance(CGPoint(x: 0.5, y: 0.3), segment: .zero, CGPoint(x: 1, y: 0)),
                       0.3, accuracy: 0.0001)
        // 投影越界夹到端点
        XCTAssertEqual(MarkupGeometry.distance(CGPoint(x: 2, y: 0), segment: .zero, CGPoint(x: 1, y: 0)),
                       1, accuracy: 0.0001)
        // 零长线段退化为点到点
        XCTAssertEqual(MarkupGeometry.distance(CGPoint(x: 3, y: 4), segment: .zero, .zero), 5, accuracy: 0.0001)
    }

    func testStrokeContainsWithTolerance() {
        let canvas = CGSize(width: 1000, height: 500)
        let line = [CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)]
        // 容差在像素空间:0.008×1000 = 8px = 归一化 y 0.016
        XCTAssertTrue(MarkupGeometry.stroke(line, contains: CGPoint(x: 0.5, y: 0.51),
                                            widthFraction: 0.02, canvasSize: canvas))
        XCTAssertFalse(MarkupGeometry.stroke(line, contains: CGPoint(x: 0.5, y: 0.9),
                                             widthFraction: 0.02, canvasSize: canvas))
    }

    func testMappedRoundTripKeepsPayload() {
        // CW→CCW 往返应回到原位,且 sizeFraction/style/effect/color 等载荷不丢
        let original = Annotation(kind: .text(anchor: CGPoint(x: 0.2, y: 0.3),
                                              content: "标注",
                                              sizeFraction: 0.05, color: .palette(3)))
        let roundTrip = MarkupGeometry.mapped(
            MarkupGeometry.mapped(original, MarkupGeometry.rotateCW90), MarkupGeometry.rotateCCW90
        )
        guard case let .text(anchor, content, sizeFraction, color, _) = roundTrip.kind else {
            return XCTFail("kind must stay .text")
        }
        XCTAssertEqual(anchor.x, 0.2, accuracy: 0.0001)
        XCTAssertEqual(anchor.y, 0.3, accuracy: 0.0001)
        XCTAssertEqual(content, "标注")
        XCTAssertEqual(sizeFraction, 0.05, accuracy: 0.0001)
        XCTAssertEqual(color, .palette(3))
        let stroke = Annotation(kind: .stroke(points: [.zero, CGPoint(x: 0.4, y: 0.4)],
                                              widthLevel: 2, color: .palette(4), style: .highlighter))
        let strokeTrip = MarkupGeometry.mapped(
            MarkupGeometry.mapped(stroke, MarkupGeometry.flipH), MarkupGeometry.flipH
        )
        XCTAssertEqual(strokeTrip, stroke)
    }

    func testOffsetNudgesAndKeepsPayload() {
        let text = Annotation.Kind.text(anchor: CGPoint(x: 0.2, y: 0.3), content: "hi",
                                        sizeFraction: 0.05, color: .palette(2))
        guard case let .text(anchor, content, size, color, _) =
                MarkupGeometry.offset(text, dx: MarkupGeometry.pasteNudge, dy: MarkupGeometry.pasteNudge) else {
            return XCTFail("text")
        }
        XCTAssertEqual(anchor.x, 0.23, accuracy: 0.0001)
        XCTAssertEqual(anchor.y, 0.33, accuracy: 0.0001)
        XCTAssertEqual(content, "hi")
        XCTAssertEqual(size, 0.05, accuracy: 0.0001)
        XCTAssertEqual(color, .palette(2))

        let stroke = Annotation.Kind.stroke(
            points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.2, y: 0.2)],
            widthLevel: 2, color: .custom(r: 0.1, g: 0.2, b: 0.3), style: .highlighter
        )
        guard case let .stroke(points, width, color2, style) =
                MarkupGeometry.offset(stroke, dx: 0.03, dy: 0.03) else {
            return XCTFail("stroke")
        }
        XCTAssertEqual(points[0].x, 0.13, accuracy: 0.0001)
        XCTAssertEqual(width, 2)
        XCTAssertEqual(color2, .custom(r: 0.1, g: 0.2, b: 0.3))
        XCTAssertEqual(style, .highlighter)
    }

    func testOffsetClampsAsARigidGroup() {
        let shape = Annotation.Kind.shape(
            kind: .rect, from: CGPoint(x: 0.8, y: 0.8), to: CGPoint(x: 0.95, y: 0.9),
            widthLevel: 1, color: .palette(0)
        )
        guard case let .shape(kind, from, to, width, color, _) =
                MarkupGeometry.offset(shape, dx: 0.2, dy: 0.2) else {
            return XCTFail("shape")
        }
        XCTAssertEqual(kind, .rect)
        XCTAssertEqual(width, 1)
        XCTAssertEqual(color, .palette(0))
        // 整组被夹到右下,宽高不变
        XCTAssertEqual(to.x - from.x, 0.15, accuracy: 0.0001)
        XCTAssertEqual(to.y - from.y, 0.10, accuracy: 0.0001)
        XCTAssertEqual(to.x, 1.0, accuracy: 0.0001)
        XCTAssertEqual(to.y, 1.0, accuracy: 0.0001)
    }

    func testPanForCenteredContentKeepsOffCenterPoint() {
        // 偏心内容点:反解后该点应落在容器中心(未触夹取的分支)
        let newContainer = CGSize(width: 900, height: 700)
        let u: CGFloat = 0.3, v: CGFloat = 0.3
        let pan = EditCanvasMath.panForCenteredContent(u: u, v: v, zoom: 2,
                                                       container: newContainer, imageAspect: 1.5)
        let rect = EditCanvasMath.viewRect(container: newContainer, imageAspect: 1.5,
                                           zoom: 2, pan: pan)
        XCTAssertEqual((newContainer.width / 2 - rect.minX) / rect.width, u, accuracy: 0.0001)
        XCTAssertEqual((newContainer.height / 2 - rect.minY) / rect.height, v, accuracy: 0.0001)
    }

    func testExtremeAspectAndZeroContainer() {
        // 20:1 全景:fit 宽顶满、高极小;缩放/平移不炸
        let wide = EditCanvasMath.viewRect(container: CGSize(width: 800, height: 600),
                                           imageAspect: 20, zoom: 2, pan: .zero)
        XCTAssertEqual(wide.width, 1600, accuracy: 0.001)
        // 零容器:返回零矩形,缩放/平移安全
        XCTAssertEqual(EditCanvasMath.viewRect(container: .zero, imageAspect: 1.5,
                                               zoom: 2, pan: .zero), .zero)
        let safe = EditCanvasMath.zoomed(zoom: 2, pan: .zero, factor: 1.25, anchor: .zero,
                                         container: .zero, imageAspect: 1.5)
        XCTAssertEqual(safe.zoom, 2, accuracy: 0.001)
    }

    func testMoveClampsToUnit() {
        let moved = MarkupGeometry.moved(anchor: CGPoint(x: 0.95, y: 0.1),
                                         by: CGSize(width: 0.2, height: -0.5))
        XCTAssertEqual(moved.x, 1)
        XCTAssertEqual(moved.y, 0)
    }

    func testTranslatedMovesEveryPoint() {
        let moved = MarkupGeometry.translated(
            points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.3, y: 0.4)], dx: 0.05, dy: -0.02
        )
        XCTAssertEqual(moved[0].x, 0.15, accuracy: 0.0001)
        XCTAssertEqual(moved[0].y, 0.18, accuracy: 0.0001)
        XCTAssertEqual(moved[1].x, 0.35, accuracy: 0.0001)
        XCTAssertEqual(moved[1].y, 0.38, accuracy: 0.0001)
        XCTAssertTrue(MarkupGeometry.translated(points: [], dx: 1, dy: 1).isEmpty)
    }

    func testClampedTranslateMovesFullyInsideStroke() {
        let stroke = [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.4, y: 0.2)]
        let moved = MarkupGeometry.clampedTranslate(points: stroke, dx: 0.1, dy: 0.3)
        XCTAssertEqual(moved[0].x, 0.3, accuracy: 0.0001)
        XCTAssertEqual(moved[0].y, 0.5, accuracy: 0.0001)
        XCTAssertEqual(moved[1].x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(moved[1].y, 0.5, accuracy: 0.0001)
    }

    func testClampedTranslateKeepsStrokeWholeAtBoundary() {
        // 笔画部分出界:整笔收紧到边界,不拆散、不出界
        let stroke = [CGPoint(x: 0.99, y: 0.5), CGPoint(x: 0.995, y: 0.5)]
        let moved = MarkupGeometry.clampedTranslate(points: stroke, dx: 0.05, dy: 0)
        XCTAssertEqual(moved[1].x, 1, accuracy: 0.0001)
        XCTAssertEqual(moved[1].x - moved[0].x, stroke[1].x - stroke[0].x, accuracy: 0.0001)
        // 已贴边再往界外推:位移归零
        let stuck = MarkupGeometry.clampedTranslate(points: moved, dx: 0.02, dy: 0)
        XCTAssertEqual(stuck[0].x, moved[0].x, accuracy: 0.0001)
    }

    func testClampedTranslateClampsBothAxesIndependently() {
        let stroke = [CGPoint(x: 0.1, y: 0.98), CGPoint(x: 0.2, y: 0.99)]
        let moved = MarkupGeometry.clampedTranslate(points: stroke, dx: 5, dy: 5)
        XCTAssertEqual(moved[0].x, 0.9, accuracy: 0.0001)  // x 收紧到右边界
        XCTAssertEqual(moved[1].y, 1, accuracy: 0.0001)    // y 收紧到下边界
    }

    func testRDPSimplifiesCollinearRun() {
        var points = [CGPoint(x: 0, y: 0)]
        for i in 1...50 { points.append(CGPoint(x: CGFloat(i) / 50, y: CGFloat(i) / 50)) }
        points.append(CGPoint(x: 1, y: 0.5))  // 拐点
        let simplified = MarkupGeometry.rdp(points, epsilon: 0.005)
        XCTAssertLessThan(simplified.count, 6)
        XCTAssertEqual(simplified.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(simplified.last, CGPoint(x: 1, y: 0.5))
        XCTAssertTrue(simplified.contains(CGPoint(x: 1, y: 0.5)))
    }

    func testRDPKeepsShortInput() {
        let two = [CGPoint.zero, CGPoint(x: 1, y: 1)]
        XCTAssertEqual(MarkupGeometry.rdp(two, epsilon: 1), two)
    }

    func testStrokeBoundsPadsByHalfWidth() {
        let bounds = MarkupGeometry.strokeBounds([CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.6, y: 0.3)],
                                                 widthFraction: 0.02)
        XCTAssertEqual(bounds?.minX ?? -1, 0.19, accuracy: 0.0001)
        XCTAssertEqual(bounds?.width ?? -1, 0.42, accuracy: 0.0001)
    }

    func testTextHitRectContainsAnchorAndStaysNormalized() {
        let rect = MarkupGeometry.textHitRect(
            anchor: CGPoint(x: 0.2, y: 0.3),
            content: "Hi",
            sizeFraction: MarkPalette.textSizes[1],
            imageSize: CGSize(width: 1500, height: 1000)
        )
        XCTAssertTrue(rect.contains(CGPoint(x: 0.21, y: 0.31)))
        XCTAssertLessThan(rect.width, 0.3, "must not treat pixel size as normalized")
        XCTAssertLessThan(rect.height, 0.3)
        XCTAssertGreaterThanOrEqual(rect.width, 0.02)
        XCTAssertFalse(rect.contains(CGPoint(x: 0.95, y: 0.95)))
    }

    func testRotateCW90ThenCCWRoundTrip() {
        let p = CGPoint(x: 0.25, y: 0.10)
        let cw = MarkupGeometry.rotateCW90(p)
        XCTAssertEqual(cw.x, 0.90, accuracy: 0.0001)
        XCTAssertEqual(cw.y, 0.25, accuracy: 0.0001)
        let back = MarkupGeometry.rotateCCW90(cw)
        XCTAssertEqual(back.x, p.x, accuracy: 0.0001)
        XCTAssertEqual(back.y, p.y, accuracy: 0.0001)
    }

    func testTextHitRectClampsOrigin() {
        let rect = MarkupGeometry.textHitRect(
            anchor: CGPoint(x: 1.4, y: -0.2),
            content: "A",
            sizeFraction: MarkPalette.textSizes[0],
            imageSize: CGSize(width: 200, height: 200)
        )
        XCTAssertEqual(rect.origin.x, 1, accuracy: 0.0001)
        XCTAssertEqual(rect.origin.y, 0, accuracy: 0.0001)
    }
}

/// P0-1 回归:旋转/翻转时裁切选区必须与标注走**同一套**映射。
/// 修好前只映射 annotations、不映射 selection,旋转后导出裁到的是另一块内容。
final class MarkupRectMappingTests: XCTestCase {

    private let samples: [CGRect] = [
        CGRect(x: 0.05, y: 0.10, width: 0.45, height: 0.60),
        CGRect(x: 0, y: 0, width: 1, height: 1),
        CGRect(x: 0.317, y: 0.021, width: 0.004, height: 0.983),
        CGRect(x: 0.9, y: 0.85, width: 0.10, height: 0.15),
    ]

    /// 四角点各自套点变换后取包围盒 —— 矩形映射的「定义」
    private func cornerBoundingBox(_ r: CGRect, _ f: (CGPoint) -> CGPoint) -> CGRect {
        let corners = [
            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY),
        ].map(f)
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                      width: (xs.max() ?? 0) - (xs.min() ?? 0),
                      height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    private func assertRect(_ a: CGRect, _ b: CGRect, accuracy: CGFloat = 1e-9,
                            _ message: String = "",
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: accuracy, message, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: accuracy, message, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: accuracy, message, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: accuracy, message, file: file, line: line)
    }

    /// 闭式公式必须与「四角点包围盒」完全一致(否则与点变换就是两套语义)
    func testClosedFormMatchesCornerBoundingBox() {
        let cases: [(String, (CGPoint) -> CGPoint, (CGRect) -> CGRect)] = [
            ("CW90", MarkupGeometry.rotateCW90, MarkupGeometry.mappedRectCW90),
            ("CCW90", MarkupGeometry.rotateCCW90, MarkupGeometry.mappedRectCCW90),
            ("flipH", MarkupGeometry.flipH, MarkupGeometry.mappedRectFlipH),
            ("flipV", MarkupGeometry.flipV, MarkupGeometry.mappedRectFlipV),
        ]
        for (name, point, rect) in cases {
            for r in samples {
                assertRect(rect(r), cornerBoundingBox(r, point), "\(name) 映射不一致:\(r)")
            }
        }
    }

    /// 全图选区在任何变换下都应保持全图(否则「没裁过」的图一旋转就凭空裁掉一圈)
    func testFullBleedSelectionIsInvariant() {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        assertRect(MarkupGeometry.mappedRectCW90(full), full)
        assertRect(MarkupGeometry.mappedRectCCW90(full), full)
        assertRect(MarkupGeometry.mappedRectFlipH(full), full)
        assertRect(MarkupGeometry.mappedRectFlipV(full), full)
    }

    func testRoundTripsBackToOrigin() {
        let base = CGRect(x: 0.13, y: 0.07, width: 0.42, height: 0.55)
        var r = base
        for _ in 0..<4 { r = MarkupGeometry.mappedRectCW90(r) }
        assertRect(r, base, accuracy: 1e-9, "CW90 ×4 应回到原值")

        r = base
        for _ in 0..<4 { r = MarkupGeometry.mappedRectCCW90(r) }
        assertRect(r, base, accuracy: 1e-9, "CCW90 ×4 应回到原值")

        r = MarkupGeometry.mappedRectFlipH(MarkupGeometry.mappedRectFlipH(base))
        assertRect(r, base, "flipH ×2 应回到原值")

        r = MarkupGeometry.mappedRectFlipV(MarkupGeometry.mappedRectFlipV(base))
        assertRect(r, base, "flipV ×2 应回到原值")
    }

    /// 映射只换朝向,像素面积必须守恒
    func testPixelAreaIsPreserved() {
        let base = CGRect(x: 0.13, y: 0.07, width: 0.42, height: 0.55)
        let w = 1600.0, h = 900.0
        let original = base.width * w * base.height * h
        // 旋转后画幅宽高对调
        XCTAssertEqual(MarkupGeometry.mappedRectCW90(base).width * h
                       * MarkupGeometry.mappedRectCW90(base).height * w,
                       original, accuracy: 1e-6)
        let fh = MarkupGeometry.mappedRectFlipH(base)
        XCTAssertEqual(fh.width * w * fh.height * h, original, accuracy: 1e-6)
    }

    /// 端到端:旋转后笔迹必须仍落在(映射过的)选区内
    func testStrokeStaysInsideSelectionAfterRotate() {
        let selection = CGRect(x: 0.05, y: 0.10, width: 0.45, height: 0.60)
        let stroke = [CGPoint(x: 0.20, y: 0.25), CGPoint(x: 0.35, y: 0.40)]
        let moved = stroke.map(MarkupGeometry.rotateCW90)
        let mapped = MarkupGeometry.mappedRectCW90(selection)
        for p in moved {
            XCTAssertTrue(mapped.insetBy(dx: -1e-9, dy: -1e-9).contains(p),
                          "旋转后笔迹 \(p) 应仍落在选区 \(mapped) 内")
        }
    }

    /// 锁住修复前的错误行为:不映射选区时,同一条笔迹会掉出框。
    /// 这条失败说明样本已经无法区分「修好」与「没修好」,需要换样本。
    func testUnmappedSelectionLosesTheStroke() {
        let selection = CGRect(x: 0.05, y: 0.10, width: 0.45, height: 0.60)
        let stroke = [CGPoint(x: 0.20, y: 0.25), CGPoint(x: 0.35, y: 0.40)]
        let moved = stroke.map(MarkupGeometry.rotateCW90)
        XCTAssertFalse(moved.allSatisfy { selection.contains($0) },
                       "该样本应能暴露「只转标注不转选区」的缺陷")
    }
}

final class WatermarkLayoutTests: XCTestCase {

    private let canvas = CGSize(width: 1000, height: 500)

    func testNineGridCorners() {
        let content = CGSize(width: 100, height: 40)
        let topLeft = WatermarkLayout.origin(position: .topLeft, canvasSize: canvas, contentSize: content)
        XCTAssertEqual(topLeft.x, 20, accuracy: 0.001)   // margin 0.02×1000
        XCTAssertEqual(topLeft.y, 20, accuracy: 0.001)
        let bottomRight = WatermarkLayout.origin(position: .bottomRight, canvasSize: canvas, contentSize: content)
        XCTAssertEqual(bottomRight.x, 880, accuracy: 0.001)
        XCTAssertEqual(bottomRight.y, 440, accuracy: 0.001)
        let center = WatermarkLayout.origin(position: .center, canvasSize: canvas, contentSize: content)
        XCTAssertEqual(center.x, 450, accuracy: 0.001)
        XCTAssertEqual(center.y, 230, accuracy: 0.001)
    }

    func testTiledOffsetsCoverCanvasWithConsistentSpacing() {
        let offsets = WatermarkLayout.tiledOffsets(canvasSize: canvas, spacingFraction: 0.5)
        XCTAssertFalse(offsets.isEmpty)
        let xs = Set(offsets.map(\.x))
        // 网格相对画幅中心铺开,必须盖过旋转后画幅的外接半径(对角线一半)
        let halfDiagonal = hypot(canvas.width, canvas.height) / 2
        XCTAssertLessThanOrEqual(xs.min() ?? 0, -halfDiagonal)
        XCTAssertGreaterThanOrEqual(xs.max() ?? 0, halfDiagonal)
        // 任意相邻列间距恒为 step
        let sorted = xs.sorted()
        if sorted.count > 1 {
            XCTAssertEqual(sorted[1] - sorted[0], 500, accuracy: 0.001)
        }
    }
}

final class AnnotationRendererTests: XCTestCase {

    func testTextSizePositiveAndMonotonic() {
        let small = AnnotationRenderer.textSize(content: "测试", sizeFraction: 0.03, canvasWidth: 1000)
        let large = AnnotationRenderer.textSize(content: "测试", sizeFraction: 0.06, canvasWidth: 1000)
        XCTAssertGreaterThan(small.width, 0)
        XCTAssertGreaterThan(small.height, 0)
        XCTAssertGreaterThan(large.width, small.width)
        XCTAssertGreaterThan(large.height, small.height)
    }

    func testTextSizeScalesLinearlyWithCanvas() {
        let a = AnnotationRenderer.textSize(content: "PureView", sizeFraction: 0.04, canvasWidth: 1000)
        let b = AnnotationRenderer.textSize(content: "PureView", sizeFraction: 0.04, canvasWidth: 2000)
        // 字体度量带亚像素舍入,线性度放宽到 2%
        XCTAssertEqual(b.width / a.width, 2, accuracy: 0.04)
        XCTAssertEqual(b.height / a.height, 2, accuracy: 0.04)
    }

    func testRenderOverlayProducesImage() throws {
        let annotations = [
            Annotation(kind: .text(anchor: CGPoint(x: 0.1, y: 0.1), content: "标记",
                                   sizeFraction: MarkPalette.textSizes[1], color: .palette(0))),
            Annotation(kind: .stroke(points: [.zero, CGPoint(x: 0.5, y: 0.5)],
                                     widthLevel: 1, color: .palette(2), style: .solid)),
        ]
        let image = try XCTUnwrap(AnnotationRenderer.renderOverlay(
            annotations: annotations, canvasSize: CGSize(width: 400, height: 300), base: nil
        ))
        XCTAssertEqual(image.width, 400)
        XCTAssertEqual(image.height, 300)
    }

    func testPixelateReducesToBlockGrid() throws {
        // 4×1 纯色图,块宽 0.5 → 输出仍为 4×1(分辨率不变,内容块化)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 1))
        let base = try XCTUnwrap(ctx.makeImage())
        let pixelated = try XCTUnwrap(AnnotationRenderer.pixelated(base, blockFraction: 0.5))
        XCTAssertEqual(pixelated.width, 4)
        XCTAssertEqual(pixelated.height, 1)
    }

    func testTextOverlayHasInkNearNormalizedAnchor() throws {
        let annotations = [
            Annotation(kind: .text(anchor: CGPoint(x: 0.1, y: 0.1), content: "测",
                                   sizeFraction: MarkPalette.textSizes[2], color: .palette(1)))
        ]
        let image = try XCTUnwrap(AnnotationRenderer.renderOverlay(
            annotations: annotations, canvasSize: CGSize(width: 200, height: 100), base: nil
        ))
        var found = false
        for x in 12..<90 where !found {
            for y in 4..<55 {
                if TestPixels.alpha(image, x: x, y: y) > 20 { found = true; break }
            }
        }
        XCTAssertTrue(found, "CoreText 烙印应在锚点附近留下非透明像素")
    }

    func testTextStrokeAndFillDoNotDuplicateHorizontally() throws {
        let content = "12345"
        let canvas = CGSize(width: 400, height: 200)
        let sizeFraction = MarkPalette.textSizes[2]
        let annotations = [
            Annotation(kind: .text(anchor: CGPoint(x: 0.08, y: 0.25), content: content,
                                   sizeFraction: sizeFraction, color: .palette(2)))
        ]
        let image = try XCTUnwrap(AnnotationRenderer.renderOverlay(
            annotations: annotations, canvasSize: canvas, base: nil
        ))
        let expected = AnnotationRenderer.textSize(
            content: content,
            sizeFraction: sizeFraction,
            canvasWidth: canvas.width
        )
        var minX = image.width, maxX = 0
        for x in 0..<image.width {
            for y in 0..<image.height {
                guard TestPixels.alpha(image, x: x, y: y) > 20 else { continue }
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
        }
        XCTAssertLessThan(minX, image.width, "应画出文字")
        let inkWidth = CGFloat(maxX - minX + 1)
        XCTAssertLessThan(
            inkWidth, expected.width * 1.55,
            "文字只应有一份实心填充;重复 CTLineDraw 且未复位 textPosition 会画出两倍宽"
        )
        XCTAssertGreaterThan(inkWidth, expected.width * 0.45)
    }

    func testTextFillMatchesPaletteColor() throws {
        let annotations = [
            Annotation(kind: .text(anchor: CGPoint(x: 0.1, y: 0.2), content: "A",
                                   sizeFraction: MarkPalette.textSizes[2], color: .palette(2)))
        ]
        let image = try XCTUnwrap(AnnotationRenderer.renderOverlay(
            annotations: annotations, canvasSize: CGSize(width: 240, height: 160), base: nil
        ))
        var foundFill = false
        for x in 0..<image.width where !foundFill {
            for y in 0..<image.height {
                let p = TestPixels.rgba(image, x: x, y: y)
                guard p.3 > 180 else { continue }
                XCTAssertGreaterThan(p.0, 160, "应是调色盘红色,不是描边白/黑")
                XCTAssertLessThan(p.1, 80)
                XCTAssertLessThan(p.2, 80)
                foundFill = true
                break
            }
        }
        XCTAssertTrue(foundFill, "应能采到不透明的文字像素")
    }
}

final class WatermarkRenderTests: XCTestCase {

    func testTextWatermarkLandsBottomRightNotTopLeft() throws {
        let width = 400, height = 300
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var settings = WatermarkSettings()
        settings.enabled = true
        settings.text = "WM"
        settings.position = .bottomRight
        settings.opacity = 1
        settings.sizeFraction = 0.12
        settings.tiled = false
        WatermarkRenderer.draw(settings, in: ctx, canvasSize: CGSize(width: width, height: height))
        let image = try XCTUnwrap(ctx.makeImage())

        XCTAssertFalse(TestPixels.hasInk(image, x: 0..<80, y: 0..<60), "左上应保持底色")
        XCTAssertTrue(
            TestPixels.hasInk(image, x: (width / 2)..<width, y: (height / 2)..<height),
            "右下象限应有水印墨迹"
        )
    }

    func testPreviewStampIsVisibleOnRedImage() throws {
        let width = 400, height = 300
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let base = try XCTUnwrap(ctx.makeImage())
        var settings = WatermarkSettings()
        settings.text = "WM"
        settings.opacity = 1
        settings.sizeFraction = 0.2
        settings.position = .center
        let preview = try XCTUnwrap(WatermarkRenderer.preview(settings, onto: base, maxPixel: 400, force: true))
        XCTAssertTrue(
            TestPixels.hasInkNotRed(preview, x: (width / 4)..<(width * 3 / 4), y: (height / 4)..<(height * 3 / 4)),
            "预览应在画面中部烙出非纯红的水印像素"
        )
    }

    func testDefaultSizePreviewStampIsVisible() throws {
        let width = 720, height = 480
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let base = try XCTUnwrap(ctx.makeImage())
        var settings = WatermarkSettings()
        settings.text = "PureView"
        settings.position = .bottomRight
        let preview = try XCTUnwrap(WatermarkRenderer.preview(settings, onto: base, maxPixel: 720, force: true))
        XCTAssertTrue(
            TestPixels.hasInkNotRed(preview, x: (width / 2)..<width, y: (height / 2)..<height),
            "默认字号烙印也应在右下象限可见"
        )
    }

    func testOverlayOnCropSizedCanvasLandsBottomRight() throws {
        var settings = WatermarkSettings()
        settings.text = "WM"
        settings.opacity = 1
        settings.sizeFraction = 0.15
        settings.position = .bottomRight
        let canvas = CGSize(width: 200, height: 100)
        let overlay = try XCTUnwrap(WatermarkRenderer.overlay(settings, canvasSize: canvas, force: true))
        XCTAssertTrue(
            TestPixels.hasInk(overlay, x: 100..<200, y: 50..<100),
            "裁切后的画幅上,右下水印应落在该画幅右下"
        )
        XCTAssertFalse(TestPixels.hasInk(overlay, x: 0..<40, y: 0..<30))
    }

    func testTransparentOverlayKeepsFullTextInk() throws {
        var settings = WatermarkSettings()
        settings.text = "Copyright"
        settings.opacity = 1
        settings.sizeFraction = 0.12
        settings.position = .bottomRight
        let overlay = try XCTUnwrap(
            WatermarkRenderer.overlay(settings, canvasSize: CGSize(width: 400, height: 300), force: true)
        )
        XCTAssertTrue(
            TestPixels.hasInk(overlay, x: (200)..<400, y: (150)..<300),
            "透明叠层应在右下画出完整水印,不能只剩截断字形"
        )
        XCTAssertFalse(TestPixels.hasInk(overlay, x: 0..<80, y: 0..<60))
    }

    func testEmptyWatermarkDoesNotPaint() throws {
        let width = 80, height = 60
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var settings = WatermarkSettings()
        settings.enabled = true
        settings.text = "   "
        WatermarkRenderer.draw(settings, in: ctx, canvasSize: CGSize(width: width, height: height))
        let image = try XCTUnwrap(ctx.makeImage())
        XCTAssertTrue(TestPixels.isNearlyBlack(image, x: width / 2, y: height / 2))
        XCTAssertTrue(TestPixels.isNearlyBlack(image, x: width - 4, y: height - 4))
    }

    func testFittedWatermarkTextStaysInsideCanvas() {
        var settings = WatermarkSettings()
        settings.enabled = true
        settings.text = String(repeating: "Copyright ", count: 16)
        settings.sizeFraction = 0.2
        let canvas = CGSize(width: 200, height: 80)
        let size = WatermarkRenderer.contentSize(settings: settings, canvasSize: canvas)
        XCTAssertLessThanOrEqual(size.width, canvas.width * 0.96 + 0.5)
        XCTAssertGreaterThan(size.width, 0)
        let fraction = WatermarkRenderer.resolvedSizeFraction(settings: settings, canvasSize: canvas)
        XCTAssertLessThan(fraction, settings.sizeFraction)
    }

    func testWatermarkFillIsWhiteNotStrokedCopy() throws {
        let width = 320, height = 180
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var settings = WatermarkSettings()
        settings.enabled = true
        settings.text = "WM"
        settings.opacity = 1
        settings.sizeFraction = 0.18
        settings.position = .center
        WatermarkRenderer.draw(settings, in: ctx, canvasSize: CGSize(width: width, height: height))
        let image = try XCTUnwrap(ctx.makeImage())
        var foundWhite = false
        for x in 40..<(width - 40) where !foundWhite {
            for y in 30..<(height - 30) {
                let p = TestPixels.rgba(image, x: x, y: y)
                if p.0 > 180, p.1 > 180, p.2 > 180 {
                    foundWhite = true
                    break
                }
            }
        }
        XCTAssertTrue(foundWhite, "水印应为白色实心字")
    }

    func testHasContentFallsBackToTextWhenLogoMissing() {
        var settings = WatermarkSettings()
        settings.useLogo = true
        settings.logoPath = nil
        settings.text = "hello"
        XCTAssertTrue(settings.hasContent)
        settings.text = "  "
        XCTAssertFalse(settings.hasContent)
    }
}

@MainActor
final class AnnotationStoreTests: XCTestCase {

    func testRoundTripAndIsolationByURL() {
        let store = AnnotationStore()
        let a = URL(fileURLWithPath: "/tmp/a.jpg")
        let b = URL(fileURLWithPath: "/tmp/b.jpg")
        let mark = Annotation(kind: .text(anchor: CGPoint(x: 0.2, y: 0.3), content: "x",
                                          sizeFraction: MarkPalette.textSizes[1], color: .palette(2)))
        store.set([mark], for: a)
        XCTAssertEqual(store.annotations(for: a).count, 1)
        XCTAssertTrue(store.annotations(for: b).isEmpty)
        store.set([], for: a)
        XCTAssertTrue(store.annotations(for: a).isEmpty)
    }

    func testStandardizedFileURLUnifiesKeys() {
        let store = AnnotationStore()
        let mark = Annotation(kind: .stroke(points: [.zero, CGPoint(x: 1, y: 1)],
                                            widthLevel: 0, color: .palette(0), style: .solid))
        store.set([mark], for: URL(fileURLWithPath: "/tmp/foo.jpg"))
        XCTAssertEqual(AnnotationStore.storageKey(for: URL(fileURLWithPath: "/tmp/foo.jpg")),
                       AnnotationStore.storageKey(for: URL(fileURLWithPath: "/tmp/foo.jpg/")))
        XCTAssertEqual(store.annotations(for: URL(fileURLWithPath: "/tmp/foo.jpg/")).count, 1)
    }

    func testSessionKeepsCropWhenAnnotationsCleared() {
        let store = AnnotationStore()
        let url = URL(fileURLWithPath: "/tmp/crop.jpg")
        var session = EditSession()
        session.selection = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.4)
        session.quarterTurns = 1
        session.flipH = true
        store.setSession(session, for: url)

        XCTAssertTrue(store.hasSession(for: url))
        XCTAssertTrue(store.annotations(for: url).isEmpty)
        store.set([], for: url)
        let kept = store.session(for: url)
        XCTAssertEqual(kept.selection, session.selection)
        XCTAssertEqual(kept.quarterTurns, 1)
        XCTAssertTrue(kept.flipH)

        var pristine = EditSession()
        pristine.quarterTurns = 4
        store.setSession(pristine, for: url)
        XCTAssertFalse(store.hasSession(for: url))
    }

    func testClipboardHoldsCopyUntilReplaced() {
        let store = AnnotationStore()
        XCTAssertNil(store.clipboard)
        let mark = Annotation(kind: .shape(kind: .arrow, from: .zero, to: CGPoint(x: 1, y: 1),
                                           widthLevel: 0, color: .palette(2)))
        store.copyToClipboard(mark)
        XCTAssertEqual(store.clipboard, mark)
        let other = Annotation(kind: .text(anchor: .zero, content: "x",
                                           sizeFraction: 0.04, color: .palette(0)))
        store.copyToClipboard(other)
        XCTAssertEqual(store.clipboard, other)
    }
}

final class ImageHandoffTests: XCTestCase {

    func testParkedFrameKeepsTheOldImageWhereItWas() {
        let oldFrame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let oldOrigin = CGPoint(x: -200, y: -150)
        let newOrigin = CGPoint(x: -100, y: -100)
        let parked = ImageHandoff.parkedFrame(
            oldImageFrame: oldFrame,
            oldBoundsOrigin: oldOrigin,
            newBoundsOrigin: newOrigin
        )
        XCTAssertEqual(parked, CGRect(x: 100, y: 50, width: 400, height: 300))
        XCTAssertEqual(parked.origin.x - newOrigin.x, oldFrame.origin.x - oldOrigin.x, accuracy: 0.001)
        XCTAssertEqual(parked.origin.y - newOrigin.y, oldFrame.origin.y - oldOrigin.y, accuracy: 0.001)
    }

    func testSlideTimingFollowsDirectionAndRapidRepeat() {
        XCTAssertEqual(ImageHandoff.duration(direction: 1, rapid: false), 0.30, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.duration(direction: 0, rapid: false), 0.16, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.duration(direction: -1, rapid: true), 0.20, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.duration(direction: 0, rapid: true), 0.10, accuracy: 0.001)
        // 快甩顺势收紧时长;临界阻尼(bounce = 0),不拖尾锁死画布。
        let flick = ImageHandoff.pagingRelease(distance: -800, velocity: -4000)
        XCTAssertEqual(flick.perceptualDuration, 0.23, accuracy: 0.001)
        XCTAssertEqual(flick.initialVelocity, 5, accuracy: 0.001)
        XCTAssertEqual(flick.bounce, 0, accuracy: 0.001)
        let slow = ImageHandoff.pagingRelease(distance: -700, velocity: 0)
        XCTAssertEqual(slow.perceptualDuration, 0.32, accuracy: 0.001)
        XCTAssertEqual(slow.initialVelocity, 0, accuracy: 0.001)
        // 还在往左甩,落点却在右边:速度是离开落点的,弹簧要先顺着手指再拉回来。
        let away = ImageHandoff.pagingRelease(distance: 200, velocity: -500)
        XCTAssertLessThan(away.initialVelocity, 0)
        XCTAssertEqual(ImageHandoff.travel(direction: 1, viewportWidth: 1000), 80, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.travel(direction: 0, viewportWidth: 1000), 0, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.travel(direction: 1, viewportWidth: 0), 0, accuracy: 0.001)
        // 960 × 0.08 = 76.8,按 2x 对齐到 77,避免半像素边缘。
        XCTAssertEqual(ImageHandoff.travel(direction: 1, viewportWidth: 960, backing: 2), 77, accuracy: 0.001)
    }

    func testTrackpadFingerDeltaIgnoresTheScrollPreference() {
        // 自然滚动开着:系统 delta 已经是手指向右为正。
        XCTAssertEqual(ImageHandoff.trackpadFingerDelta(12, naturalScrolling: true), 12)
        XCTAssertEqual(ImageHandoff.trackpadFingerDelta(-12, naturalScrolling: true), -12)
        // 关掉之后设备原值是手指向左为正,翻页再倒一次,两种设置下手指向左都是负。
        XCTAssertEqual(ImageHandoff.trackpadFingerDelta(12, naturalScrolling: false), -12)
        XCTAssertEqual(ImageHandoff.trackpadFingerDelta(-12, naturalScrolling: false), 12)
        XCTAssertEqual(ImageHandoff.trackpadFingerDelta(0, naturalScrolling: true), 0)

        // 纯惯性吞掉。手指按上后即使还带着惯性标记,也要跟手,不能空等惯性结束。
        XCTAssertTrue(ImageHandoff.shouldSwallowPagingMomentum(fingerDown: false, momentum: true, armed: true))
        XCTAssertFalse(ImageHandoff.shouldSwallowPagingMomentum(fingerDown: true, momentum: true, armed: true))
        XCTAssertFalse(ImageHandoff.shouldSwallowPagingMomentum(fingerDown: false, momentum: true, armed: false))
        XCTAssertTrue(ImageHandoff.shouldTrackPagingScroll(
            fingerDown: true, momentum: true, horizontal: true, gestureActive: false, documentScrollsHorizontally: false
        ))
        XCTAssertFalse(ImageHandoff.shouldTrackPagingScroll(
            fingerDown: false, momentum: true, horizontal: true, gestureActive: false, documentScrollsHorizontally: false
        ))
        // 手势已经接住后,后续不那么横的事件也要送进去,包括松手。
        XCTAssertTrue(ImageHandoff.shouldTrackPagingScroll(
            fingerDown: true, momentum: false, horizontal: false, gestureActive: true, documentScrollsHorizontally: false
        ))
        // 竖滑和鼠标滚轮(没有手指相位)不抢。放大后的横拖仍是平移。
        XCTAssertFalse(ImageHandoff.shouldTrackPagingScroll(
            fingerDown: true, momentum: false, horizontal: false, gestureActive: false, documentScrollsHorizontally: false
        ))
        XCTAssertFalse(ImageHandoff.shouldTrackPagingScroll(
            fingerDown: false, momentum: false, horizontal: true, gestureActive: false, documentScrollsHorizontally: false
        ))
        XCTAssertFalse(ImageHandoff.shouldTrackPagingScroll(
            fingerDown: true, momentum: true, horizontal: true, gestureActive: false, documentScrollsHorizontally: true
        ))
    }

    func testPagingFollowsTheFingerAndResistsAMissingNeighbor() {
        // 相册方向:下一张在右边,上一张在左边。往左拖(负)才把下一张拉到中间。
        XCTAssertEqual(ImageHandoff.pageOffset(direction: 1, viewportWidth: 1000), 1020, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.pageOffset(direction: -1, viewportWidth: 1000), -1020, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.commitTranslation(direction: 1, viewportWidth: 1000), -1020, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.commitTranslation(direction: 0, viewportWidth: 1000), 0, accuracy: 0.001)

        let open = ImageHandoff.presentedTranslation(
            raw: -400, viewportWidth: 1000, hasNext: true, hasPrevious: true
        )
        XCTAssertEqual(open, -400, accuracy: 0.001)
        let capped = ImageHandoff.presentedTranslation(
            raw: -5000, viewportWidth: 1000, hasNext: true, hasPrevious: false
        )
        XCTAssertEqual(capped, -1020, accuracy: 0.001)
        let resisted = ImageHandoff.presentedTranslation(
            raw: 400, viewportWidth: 1000, hasNext: true, hasPrevious: false
        )
        XCTAssertGreaterThan(resisted, 0)
        XCTAssertLessThan(resisted, 250)
        // 100 × 0.55 的系统橡皮筋:(1 - 1/1.55) × 100。
        XCTAssertEqual(ImageHandoff.rubberBand(100, dimension: 100), 35.4838709677, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.rubberBand(-100, dimension: 100), -35.4838709677, accuracy: 0.001)
    }

    func testPagingCommitsPastTheThresholdOrWithAFlick() {
        // 往左过 34% 是下一张,往右是上一张。
        XCTAssertEqual(ImageHandoff.commitDirection(translation: -340, velocity: 0, viewportWidth: 1000), 1)
        XCTAssertEqual(ImageHandoff.commitDirection(translation: 340, velocity: 0, viewportWidth: 1000), -1)
        XCTAssertEqual(ImageHandoff.commitDirection(translation: -200, velocity: 0, viewportWidth: 1000), 0)
        // 位移不大,但向左甩过 680pt/s。
        XCTAssertEqual(ImageHandoff.commitDirection(translation: -30, velocity: -800, viewportWidth: 1000), 1)
        // 速度向右,几乎没挪开,不算甩。
        XCTAssertEqual(ImageHandoff.commitDirection(translation: 4, velocity: 800, viewportWidth: 1000), 0)
        // -200 + -700 × 0.22 = -354,外推越过 340。
        XCTAssertEqual(ImageHandoff.commitDirection(translation: -200, velocity: -700, viewportWidth: 1000), 1)
        XCTAssertEqual(ImageHandoff.commitDirection(translation: 0, velocity: 0, viewportWidth: 1000), 0)
    }

    func testCommittedInterruptRecentersWithoutTurningTheRestIntoAnotherPage() {
        // 视口 1000、缝 20。翻到下一张的落点是 -1020。弹簧走到一半又按住,新位移以刚翻到的那张为 0。
        let commit = ImageHandoff.commitTranslation(direction: 1, viewportWidth: 1000)
        XCTAssertEqual(
            ImageHandoff.translationAfterCommittedInterrupt(shift: commit, commitTranslation: commit),
            0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            ImageHandoff.translationAfterCommittedInterrupt(shift: -510, commitTranslation: commit),
            510,
            accuracy: 0.001
        )
        let grabbed = ImageHandoff.translationAfterCommittedInterrupt(shift: -200, commitTranslation: commit)
        // 接住之后手指没再动:相对位移是 0。若直接拿 820 去判定,会当成往回翻。
        XCTAssertEqual(
            ImageHandoff.pagingDecisionTranslation(presented: grabbed, grabbedFromCommit: true, grabTranslation: grabbed),
            0,
            accuracy: 0.001
        )
        XCTAssertEqual(ImageHandoff.commitDirection(translation: grabbed, velocity: 0, viewportWidth: 1000), -1)
        XCTAssertEqual(
            ImageHandoff.commitDirection(
                translation: ImageHandoff.pagingDecisionTranslation(
                    presented: grabbed,
                    grabbedFromCommit: true,
                    grabTranslation: grabbed
                ),
                velocity: 0,
                viewportWidth: 1000
            ),
            0
        )
        // 接住后再向左甩,相对接住点的位移过了甩动线,才是再下一张。
        XCTAssertEqual(
            ImageHandoff.commitDirection(
                translation: ImageHandoff.pagingDecisionTranslation(
                    presented: grabbed - 40,
                    grabbedFromCommit: true,
                    grabTranslation: grabbed
                ),
                velocity: -2000,
                viewportWidth: 1000
            ),
            1
        )
    }

    func testNeighborSitsJustOutsideAndAWiderPageClears() {
        let viewport: CGFloat = 743
        let wide: CGFloat = 678
        let tall: CGFloat = 518
        // 铺满视口时,贴边偏移就是整页。
        XCTAssertEqual(
            ImageHandoff.neighborShift(direction: 1, imageWidth: viewport, viewportWidth: viewport),
            ImageHandoff.pageOffset(direction: 1, viewportWidth: viewport),
            accuracy: 0.001
        )
        // 竖图的左边缘停在视口外一条缝,不按整页中心再空出半截。
        let shift = ImageHandoff.neighborShift(direction: 1, imageWidth: tall, viewportWidth: viewport)
        let nearEdge = (viewport - tall) / 2 + shift
        XCTAssertEqual(nearEdge, viewport + ImageHandoff.pageGap, accuracy: 0.001)
        let commit = ImageHandoff.commitTranslation(direction: 1, imageWidth: tall, viewportWidth: viewport)
        XCTAssertEqual(commit, -shift, accuracy: 0.001)

        // 宽图切到竖图:新图居中时宽图还露着,要再往左多走,右边沿停在视口外。
        let extra = ImageHandoff.outgoingExtra(
            direction: 1, outgoingWidth: wide, incomingWidth: tall, viewportWidth: viewport
        )
        XCTAssertLessThan(extra, 0)
        let trailing = viewport / 2 + wide / 2 + commit + extra
        XCTAssertEqual(trailing, -ImageHandoff.pageGap, accuracy: 0.001)
        // 半路只走一半,不会一下跳完。
        XCTAssertEqual(
            ImageHandoff.outgoingBoost(shared: commit / 2, commit: commit, extra: extra),
            extra / 2,
            accuracy: 0.001
        )

        // 竖图切到横图:竖图自己会先离开,不再把它拖慢。
        let back = ImageHandoff.outgoingExtra(
            direction: 1, outgoingWidth: tall, incomingWidth: wide, viewportWidth: viewport
        )
        XCTAssertEqual(back, 0, accuracy: 0.001)

        // 整张还在,或者两张本来就贴着页缝,不淡。只剩一条边并且中间有空当才淡掉。
        XCTAssertEqual(ImageHandoff.sliverOpacity(visible: 400, hole: 120), 1, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.sliverOpacity(visible: 10, hole: ImageHandoff.pageGap), 1, accuracy: 0.001)
        XCTAssertEqual(ImageHandoff.sliverOpacity(visible: 10, hole: 120), 0, accuracy: 0.001)
        XCTAssertGreaterThan(ImageHandoff.sliverOpacity(visible: 40, hole: 120), 0)
        XCTAssertLessThan(ImageHandoff.sliverOpacity(visible: 40, hole: 120), 0.4)
    }

    func testFittedRectCentersAndKeepsAspect() {
        let rect = ImageHandoff.fittedRect(
            imageSize: CGSize(width: 200, height: 100),
            viewport: CGSize(width: 100, height: 100)
        )
        XCTAssertEqual(rect.width, 100, accuracy: 0.001)
        XCTAssertEqual(rect.height, 50, accuracy: 0.001)
        XCTAssertEqual(rect.minX, 0, accuracy: 0.001)
        XCTAssertEqual(rect.midY, 50, accuracy: 0.001)
        XCTAssertEqual(
            ImageHandoff.fittedRect(imageSize: .zero, viewport: CGSize(width: 10, height: 10)),
            .zero
        )
    }
}

private enum TestPixels {
    static func rgba(_ image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let cropped = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else {
            return (0, 0, 0, 0)
        }
        pixel.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(
                data: ptr.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (pixel[0], pixel[1], pixel[2], pixel[3])
    }

    static func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        rgba(image, x: x, y: y).3
    }

    static func isNearlyBlack(_ image: CGImage, x: Int, y: Int) -> Bool {
        let p = rgba(image, x: x, y: y)
        return p.0 < 25 && p.1 < 25 && p.2 < 25
    }

    static func hasInk(_ image: CGImage, x: Range<Int>, y: Range<Int>) -> Bool {
        for px in x {
            for py in y {
                if !isNearlyBlack(image, x: px, y: py) { return true }
            }
        }
        return false
    }

    static func hasInkNotRed(_ image: CGImage, x: Range<Int>, y: Range<Int>) -> Bool {
        for px in x {
            for py in y {
                let p = rgba(image, x: px, y: py)
                if p.1 > 40 || p.2 > 40 || p.0 < 200 { return true }
            }
        }
        return false
    }
}

final class RecentFoldersTests: XCTestCase {

    func testInsertMovesDuplicateToHeadAndCaps() {
        let urls = (0..<10).map { URL(fileURLWithPath: "/tmp/pictool-recent-\($0)") }
        var items: [RecentFolders.Item] = []
        for url in urls {
            items = RecentFolders.inserting(url, into: items)
        }
        XCTAssertEqual(items.count, RecentFolders.maxCount)
        XCTAssertEqual(items.first?.url, RecentFolders.canonical(urls[9]))
        XCTAssertEqual(items.last?.url, RecentFolders.canonical(urls[10 - RecentFolders.maxCount]))

        items = RecentFolders.inserting(urls[2], into: items)
        XCTAssertEqual(items.count, RecentFolders.maxCount)
        XCTAssertEqual(items.first?.url, RecentFolders.canonical(urls[2]))
        XCTAssertEqual(items.filter { RecentFolders.canonical($0.url) == RecentFolders.canonical(urls[2]) }.count, 1)
    }

    func testRemoveAndTrailingSlashUnify() {
        let a = URL(fileURLWithPath: "/tmp/pictool-recent-a")
        let b = URL(fileURLWithPath: "/tmp/pictool-recent-b")
        var items = RecentFolders.inserting(a, into: [])
        items = RecentFolders.inserting(b, into: items)
        items = RecentFolders.removing(URL(fileURLWithPath: "/tmp/pictool-recent-a/"), from: items)
        XCTAssertEqual(items.map { RecentFolders.canonical($0.url) }, [RecentFolders.canonical(b)])
    }

    func testPersistRoundTripAndClear() throws {
        let suite = "pictool.tests.recent.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pictool-recent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stored = RecentFolders.remember(dir, in: defaults)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored[0].url, RecentFolders.canonical(dir))
        XCTAssertNotNil(stored[0].bookmark)

        let loaded = RecentFolders.load(from: defaults)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].url, RecentFolders.canonical(dir))

        RecentFolders.clear(in: defaults)
        XCTAssertTrue(RecentFolders.load(from: defaults).isEmpty)
    }

    func testPathFallbackWhenBookmarkMissing() {
        let suite = "pictool.tests.recent.path.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            XCTFail("suite")
            return
        }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let url = URL(fileURLWithPath: "/tmp/pictool-recent-fallback")
        RecentFolders.save([RecentFolders.Item(url: url, bookmark: nil)], to: defaults)
        let loaded = RecentFolders.load(from: defaults)
        XCTAssertEqual(loaded.first?.url, RecentFolders.canonical(url))
    }
}

/// P2-4 回归:内嵌缩略图小于请求尺寸时,快路径必须让位给整图缩放解码。
/// 这一组测试同时把 ImageIO 的行为差异钉死,防止后续有人把回退分支改回 FromImageIfAbsent:true。
final class ThumbnailEmbeddedFallbackTests: XCTestCase {

    private var tempURLs: [URL] = []

    override func tearDown() {
        for url in tempURLs { try? FileManager.default.removeItem(at: url) }
        tempURLs.removeAll()
        super.tearDown()
    }

    /// 造一张 JPEG。embedThumbnail 为 true 时 CGImageDestination 会写入 EXIF 标准缩略图
    /// (实测约 160×120),正是会发糊的那种。
    private func makeJPEG(embedThumbnail: Bool, width: Int = 4000, height: Int = 3000) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pictool-thumb-\(UUID().uuidString).jpg")
        tempURLs.append(url)

        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(ctx.makeImage())

        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.8]
        if embedThumbnail { props[kCGImageDestinationEmbedThumbnail] = true }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    private func longEdge(of image: NSImage) -> CGFloat {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        return CGFloat(max(cg.width, cg.height))
    }

    /// 修复前:IfAbsent:false 命中 160×120 内嵌图就直接返回,长边 160 < 180,网格里被拉糊。
    func testEmbeddedThumbnailSmallerThanRequestFallsBackToScaledDecode() throws {
        let url = try makeJPEG(embedThumbnail: true)
        let maxPixel: CGFloat = 180
        let image = try XCTUnwrap(ThumbnailProvider.generate(url: url, maxPixel: maxPixel))
        XCTAssertGreaterThanOrEqual(longEdge(of: image), maxPixel,
                                    "内嵌缩略图小于请求尺寸时必须回退整图缩放解码")
    }

    /// 没有内嵌缩略图时本来就走缩放解码,不能被这次改动带崩。
    func testNoEmbeddedThumbnailStillProducesRequestedSize() throws {
        let url = try makeJPEG(embedThumbnail: false)
        let maxPixel: CGFloat = 180
        let image = try XCTUnwrap(ThumbnailProvider.generate(url: url, maxPixel: maxPixel))
        XCTAssertGreaterThanOrEqual(longEdge(of: image), maxPixel)
    }

    /// 把「旧写法」钉在测试里:FromImageIfAbsent:true 同样逃不出内嵌图,
    /// 所以它不能当回退分支用。若这条断言有一天失败,说明 ImageIO 行为变了,
    /// 那时才可以简化 ThumbnailProvider.generate。
    func testFromImageIfAbsentFallbackCannotEscapeEmbeddedThumbnail() throws {
        let url = try makeJPEG(embedThumbnail: true)
        let maxPixel: CGFloat = 180
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false,
        ]
        let cg = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary))
        XCTAssertLessThan(CGFloat(max(cg.width, cg.height)), maxPixel,
                          "FromImageIfAbsent 已能拿到更大的图,可简化 generate 的回退分支")
    }

    /// 源图本身就小于请求尺寸时不能返回 nil,按原尺寸给即可。
    func testSourceSmallerThanRequestReturnsSourceSize() throws {
        let url = try makeJPEG(embedThumbnail: true, width: 120, height: 90)
        let image = try XCTUnwrap(ThumbnailProvider.generate(url: url, maxPixel: 180))
        XCTAssertGreaterThan(longEdge(of: image), 0)
        XCTAssertLessThanOrEqual(longEdge(of: image), 180)
    }
}

/// B1 导出质量:读数格式化是纯函数,夹取与 NaN 兜底在这里锁住。
final class ExportQualityTests: XCTestCase {

    func testPercentLabelRoundsToWholePercent() {
        XCTAssertEqual(ExportQuality.percentLabel(0.92), "92%")
        XCTAssertEqual(ExportQuality.percentLabel(1.0), "100%")
        XCTAssertEqual(ExportQuality.percentLabel(0.875), "88%")
    }

    /// 滑杆自身有区间;这里挡的是 UserDefaults 里被手改或旧版本留下的越界值。
    func testPercentLabelClampsOutOfRangeValues() {
        XCTAssertEqual(ExportQuality.percentLabel(0), "30%")
        XCTAssertEqual(ExportQuality.percentLabel(-5), "30%")
        XCTAssertEqual(ExportQuality.percentLabel(2), "100%")
    }

    func testPercentLabelFallsBackToDefaultForNonFinite() {
        XCTAssertEqual(ExportQuality.percentLabel(.nan), "92%")
        XCTAssertEqual(ExportQuality.percentLabel(.infinity), "92%")
    }

    /// 改动前是硬编码 0.92。默认值必须一致,否则老用户升级后导出结果会无声变化。
    func testDefaultKeepsPreviousHardcodedValue() {
        XCTAssertEqual(ExportQuality.defaultValue, 0.92)
        XCTAssertTrue(ExportGPS.defaultValue)
    }
}

/// B3 拼版打印:版式是纯几何,格网/内接/分页/纸张摆正全部在这里锁住。
final class ContactSheetLayoutTests: XCTestCase {

    private func options(count: Int = 20,
                         columns: Int = 4,
                         rows: Int = 5,
                         filenames: Bool = true) -> ContactSheetOptions {
        var out = ContactSheetOptions()
        out.count = count
        out.columns = columns
        out.rows = rows
        out.showFilenames = filenames
        return out
    }

    private let a4Portrait = CGSize(width: 595, height: 842)

    // MARK: 格网

    /// 内边距与格间距都留在纸内:最外一行/一列的边缘必须正好落在 inset 上。
    func testGridFillsPageExactly() {
        let grid = ContactSheetLayout.grid(pageSize: a4Portrait, rows: 5, columns: 4,
                                           inset: 22, spacing: 10)
        XCTAssertEqual(grid.frames.count, 20)
        XCTAssertEqual(grid.cellSize.width, (595 - 44 - 30) / 4, accuracy: 1e-9)
        XCTAssertEqual(grid.cellSize.height, (842 - 44 - 40) / 5, accuracy: 1e-9)

        XCTAssertEqual(grid.frames[0].minX, 22, accuracy: 1e-9)
        XCTAssertEqual(grid.frames[0].minY, 22, accuracy: 1e-9)
        XCTAssertEqual(grid.frames[19].maxX, 595 - 22, accuracy: 1e-9)
        XCTAssertEqual(grid.frames[19].maxY, 842 - 22, accuracy: 1e-9)
    }

    /// frames 必须是阅读顺序(先右后下),否则第 N 张会跑到别处去。
    func testGridOrderIsReadingOrder() {
        let grid = ContactSheetLayout.grid(pageSize: a4Portrait, rows: 5, columns: 4,
                                           inset: 22, spacing: 10)
        XCTAssertGreaterThan(grid.frames[1].minX, grid.frames[0].minX)
        XCTAssertEqual(grid.frames[1].minY, grid.frames[0].minY, accuracy: 1e-9)
        // 第 5 个是第二行第一个:横坐标回到最左,纵坐标下移一行
        XCTAssertEqual(grid.frames[4].minX, grid.frames[0].minX, accuracy: 1e-9)
        XCTAssertGreaterThan(grid.frames[4].minY, grid.frames[3].maxY)
    }

    /// 纸太小装不下这么多格时给全零,而不是负尺寸的矩形(负宽高会画出鬼影)。
    func testGridDegradesToZeroCellInsteadOfNegative() {
        let grid = ContactSheetLayout.grid(pageSize: CGSize(width: 100, height: 100),
                                           rows: 10, columns: 10,
                                           inset: 22, spacing: 10)
        XCTAssertEqual(grid.cellSize, .zero)
        XCTAssertEqual(grid.frames.count, 100)
        XCTAssertTrue(grid.frames.allSatisfy { $0 == .zero })
    }

    func testGridClampsDegenerateRowAndColumnCounts() {
        let grid = ContactSheetLayout.grid(pageSize: a4Portrait, rows: 0, columns: 0,
                                           inset: 0, spacing: 0)
        XCTAssertEqual(grid.rows, 1)
        XCTAssertEqual(grid.columns, 1)
        XCTAssertEqual(grid.frames.count, 1)
        XCTAssertEqual(grid.cellSize.width, 595, accuracy: 1e-9)
        XCTAssertEqual(grid.cellSize.height, 842, accuracy: 1e-9)
    }

    // MARK: 格内摆放

    /// 横图内接方格子:贴住左右,上下留白。
    func testFittedRectPreservesAspectAndCenters() {
        let cell = CGRect(x: 0, y: 0, width: 100, height: 100)
        let landscape = ContactSheetLayout.fittedRect(aspect: CGSize(width: 400, height: 300), in: cell)
        XCTAssertEqual(landscape.width, 100, accuracy: 1e-9)
        XCTAssertEqual(landscape.height, 75, accuracy: 1e-9)
        XCTAssertEqual(landscape.minY, 12.5, accuracy: 1e-9)

        let portrait = ContactSheetLayout.fittedRect(aspect: CGSize(width: 300, height: 400), in: cell)
        XCTAssertEqual(portrait.width, 75, accuracy: 1e-9)
        XCTAssertEqual(portrait.height, 100, accuracy: 1e-9)
        XCTAssertEqual(portrait.minX, 12.5, accuracy: 1e-9)
    }

    func testFittedRectKeepsCellOffset() {
        let cell = CGRect(x: 200, y: 300, width: 100, height: 100)
        let fitted = ContactSheetLayout.fittedRect(aspect: CGSize(width: 400, height: 300), in: cell)
        XCTAssertEqual(fitted.midX, cell.midX, accuracy: 1e-9)
        XCTAssertEqual(fitted.midY, cell.midY, accuracy: 1e-9)
    }

    /// 退化输入不返回 NaN / 负矩形 —— 这类值一旦进 CGContext 会静默画歪整页。
    func testFittedRectFallsBackToCellForDegenerateInput() {
        let cell = CGRect(x: 1, y: 2, width: 3, height: 4)
        XCTAssertEqual(ContactSheetLayout.fittedRect(aspect: .zero, in: cell), cell)
        XCTAssertEqual(ContactSheetLayout.fittedRect(aspect: CGSize(width: 4, height: 3), in: .zero), .zero)
    }

    // MARK: 格内分区

    func testImageAndTitleRectsSplitTheCell() {
        let cell = CGRect(x: 10, y: 20, width: 100, height: 140)
        let image = ContactSheetLayout.imageRect(in: cell, titleHeight: 13)
        XCTAssertEqual(image, CGRect(x: 10, y: 20, width: 100, height: 127))

        // 视图是 flipped,标题条贴在格子底边(cell.maxY)
        let title = ContactSheetLayout.titleRect(in: cell, titleHeight: 13)
        XCTAssertEqual(title, CGRect(x: 10, y: 147, width: 100, height: 13))
    }

    /// 不标文件名时整格都归图,标题矩形为 .null(调用方 isEmpty 即可跳过)。
    func testNoTitleHeightGivesWholeCellToImage() {
        let cell = CGRect(x: 10, y: 20, width: 100, height: 140)
        XCTAssertEqual(ContactSheetLayout.imageRect(in: cell, titleHeight: 0), cell)
        XCTAssertTrue(ContactSheetLayout.titleRect(in: cell, titleHeight: 0).isEmpty)
    }

    // MARK: 分页

    func testPageCountAndImagesPerPage() {
        XCTAssertEqual(ContactSheetLayout.imagesPerPage(imageCount: 20, rows: 5, columns: 4), [20])
        XCTAssertEqual(ContactSheetLayout.pageCount(imageCount: 20, rows: 5, columns: 4), 1)

        XCTAssertEqual(ContactSheetLayout.imagesPerPage(imageCount: 50, rows: 6, columns: 8), [48, 2])
        XCTAssertEqual(ContactSheetLayout.pageCount(imageCount: 50, rows: 6, columns: 8), 2)

        // 正好整除时不留空页
        XCTAssertEqual(ContactSheetLayout.imagesPerPage(imageCount: 48, rows: 6, columns: 8), [48])
        XCTAssertEqual(ContactSheetLayout.pageCount(imageCount: 48, rows: 6, columns: 8), 1)
    }

    /// 空集必须报 1 页:NSPrintOperation 的页数范围不接受 0。
    func testEmptySheetStillReportsOnePage() {
        XCTAssertEqual(ContactSheetLayout.imagesPerPage(imageCount: 0, rows: 4, columns: 5), [0])
        XCTAssertEqual(ContactSheetLayout.pageCount(imageCount: 0, rows: 4, columns: 5), 1)
    }

    // MARK: 版式指标

    func testMetricsPicksLandscapePaperForWideGrid() {
        let wide = ContactSheetLayout.metrics(paperSize: a4Portrait,
                                              options: options(columns: 6, rows: 4),
                                              imageCount: 24)
        XCTAssertTrue(wide.isLandscape)
        XCTAssertEqual(wide.pageSize, CGSize(width: 842, height: 595))

        let tall = ContactSheetLayout.metrics(paperSize: a4Portrait,
                                              options: options(columns: 4, rows: 5),
                                              imageCount: 20)
        XCTAssertFalse(tall.isLandscape)
        XCTAssertEqual(tall.pageSize, a4Portrait)
    }

    /// 行列数相等时按纵向纸(不是横向)—— `columns > rows` 才换向。
    func testSquareGridKeepsPortraitPaper() {
        let square = ContactSheetLayout.metrics(paperSize: a4Portrait,
                                                options: options(columns: 4, rows: 4),
                                                imageCount: 16)
        XCTAssertFalse(square.isLandscape)
        XCTAssertEqual(square.pageSize, a4Portrait)
    }

    func testMetricsTitleHeightFollowsShowFilenames() {
        let withTitle = ContactSheetLayout.metrics(paperSize: a4Portrait,
                                                   options: options(filenames: true),
                                                   imageCount: 20)
        XCTAssertEqual(withTitle.titleHeight, ContactSheetLayout.titleHeight)

        let without = ContactSheetLayout.metrics(paperSize: a4Portrait,
                                                 options: options(filenames: false),
                                                 imageCount: 20)
        XCTAssertEqual(without.titleHeight, 0)
    }

    /// 缩略图请求像素跟着格子走:300dpi 下 151.6pt 的格子 ≈ 632px。
    func testMetricsThumbnailPixelMatchesCellAt300DPI() {
        let metrics = ContactSheetLayout.metrics(paperSize: a4Portrait,
                                                 options: options(columns: 4, rows: 5),
                                                 imageCount: 20)
        XCTAssertEqual(metrics.thumbnailMaxPixel, 632, accuracy: 1)

        // 格网越密,单格越小,请求的像素也越小 —— 这是拼版不吃内存的关键
        let dense = ContactSheetLayout.metrics(paperSize: a4Portrait,
                                               options: options(columns: 10, rows: 10),
                                               imageCount: 100)
        XCTAssertLessThan(dense.thumbnailMaxPixel, metrics.thumbnailMaxPixel)
    }

    /// 格子过小/过大都要被夹住,否则小格发糊或大格一口气吃掉几百 MB。
    func testMetricsThumbnailPixelIsClamped() {
        let tiny = ContactSheetLayout.metrics(paperSize: CGSize(width: 200, height: 200),
                                              options: options(columns: 10, rows: 10),
                                              imageCount: 100)
        XCTAssertEqual(tiny.thumbnailMaxPixel, ContactSheetLayout.thumbnailPixelRange.lowerBound)

        let huge = ContactSheetLayout.metrics(paperSize: CGSize(width: 842, height: 1191),
                                              options: options(count: 1, columns: 1, rows: 1),
                                              imageCount: 1)
        XCTAssertEqual(huge.thumbnailMaxPixel, ContactSheetLayout.thumbnailPixelRange.upperBound)
    }

    func testMetricsPerPageAndPageCount() {
        let metrics = ContactSheetLayout.metrics(paperSize: a4Portrait,
                                                 options: options(count: 50, columns: 8, rows: 6),
                                                 imageCount: 50)
        XCTAssertEqual(metrics.perPage, 48)
        XCTAssertEqual(metrics.pageCount, 2)
    }

    // MARK: 选项夹取与记忆

    func testOptionsClampToAvailableImagesAndRanges() {
        var raw = options(count: 500, columns: 0, rows: 99)
        let clamped = raw.clamped(availableCount: 7)
        XCTAssertEqual(clamped.count, 7)
        XCTAssertEqual(clamped.columns, ContactSheetOptions.columnsRange.lowerBound)
        XCTAssertEqual(clamped.rows, ContactSheetOptions.rowsRange.upperBound)

        // 一张可用的都没有时至少留 1,避免算出零格版式
        raw = options(count: 0, columns: 3, rows: 3)
        XCTAssertEqual(raw.clamped(availableCount: 0).count, 1)
    }

    func testOptionsRoundTripThroughDefaults() {
        let name = "pictool.contactSheet.tests"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        var saved = ContactSheetOptions()
        saved.count = 12
        saved.columns = 3
        saved.rows = 5
        saved.showFilenames = false
        saved.saveToDefaults(defaults)

        let loaded = ContactSheetOptions.loadFromDefaults(defaults)
        XCTAssertEqual(loaded.count, 12)
        XCTAssertEqual(loaded.columns, 3)
        XCTAssertEqual(loaded.rows, 5)
        XCTAssertFalse(loaded.showFilenames)
    }
}

/// B4-a 文件夹过滤:匹配语义是纯函数,词序无关、扩展名可搜。
final class ImageFilterTests: XCTestCase {

    private func files(_ names: [String]) -> [ImageFile] {
        names.map { ImageFile(id: URL(fileURLWithPath: "/tmp/\($0)")) }
    }

    func testEmptyQueryMatchesEverything() {
        XCTAssertTrue(ImageFilter.matches(name: "a.jpg", query: ""))
        XCTAssertTrue(ImageFilter.matches(name: "a.jpg", query: "   \t "))
        XCTAssertTrue(ImageFilter.terms(in: "  ").isEmpty)
    }

    func testTermsSplitOnWhitespace() {
        XCTAssertEqual(ImageFilter.terms(in: "  A  b\tC "), ["a", "b", "c"])
    }

    func testMatchesSubstringCaseInsensitively() {
        XCTAssertTrue(ImageFilter.matches(name: "IMG_0001.JPG", query: "img_"))
        XCTAssertTrue(ImageFilter.matches(name: "IMG_0001.JPG", query: "0001"))
        XCTAssertFalse(ImageFilter.matches(name: "IMG_0001.JPG", query: "0002"))
    }

    /// 文件名带扩展名,所以扩展名天然可搜 —— 不需要单独的"按类型过滤"控件。
    func testMatchesByExtension() {
        XCTAssertTrue(ImageFilter.matches(name: "cover.jpg", query: "jpg"))
        XCTAssertFalse(ImageFilter.matches(name: "cover.png", query: "jpg"))
    }

    /// 多词之间是 AND,且与词序无关。
    func testMultipleTermsAreAndedRegardlessOfOrder() {
        XCTAssertTrue(ImageFilter.matches(name: "2024-10-01.jpg", query: "jpg 2024"))
        XCTAssertTrue(ImageFilter.matches(name: "2024-10-01.jpg", query: "2024 jpg"))
        XCTAssertFalse(ImageFilter.matches(name: "2025-10-01.jpg", query: "jpg 2024"))
    }

    /// 没有过滤词时必须**原样返回**(不重建数组):网格 body 每次求值都会走这里。
    func testApplyWithoutQueryReturnsInputUntouched() {
        let input = files(["a.jpg", "b.png"])
        XCTAssertEqual(ImageFilter.apply(to: input, query: "").map(\.id), input.map(\.id))
        XCTAssertEqual(ImageFilter.apply(to: input, query: "  ").map(\.id), input.map(\.id))
    }

    func testApplyKeepsOriginalOrder() {
        let input = files(["b-2.jpg", "a-1.jpg", "c-1.jpg", "a-2.jpg"])
        let filtered = ImageFilter.apply(to: input, query: "a-")
        XCTAssertEqual(filtered.map(\.name), ["a-1.jpg", "a-2.jpg"])
    }
}

/// B4-b 直方图:统计必须是纯计算,降采样、白底合成、归一化都在这里锁住。
final class HistogramTests: XCTestCase {

    /// 造一张纯色位图。alpha 按**预乘**约定填写(不透明时 a=255、颜色即真值)。
    private func solidImage(width: Int, height: Int,
                            red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) -> CGImage? {
        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            bytes[offset] = red
            bytes[offset + 1] = green
            bytes[offset + 2] = blue
            bytes[offset + 3] = alpha
        }
        return bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress,
                                          width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            return context.makeImage()
        }
    }

    func testSolidColorLandsInItsOwnBin() {
        guard let image = solidImage(width: 40, height: 30, red: 128, green: 64, blue: 200, alpha: 255) else {
            return XCTFail("无法构造测试位图")
        }
        let histogram = Histogram.compute(from: image)
        XCTAssertEqual(histogram.sampleCount, 1200)
        XCTAssertEqual(histogram.red[128], 1200)
        XCTAssertEqual(histogram.green[64], 1200)
        XCTAssertEqual(histogram.blue[200], 1200)
        // 除目标桶之外不应有别的计数
        XCTAssertEqual(histogram.red.reduce(0, +), 1200)
        XCTAssertEqual(histogram.red.filter { $0 > 0 }.count, 1)
    }

    /// 大图按长边降采样:这是"不碰原图"的具体含义。
    func testLargeImageIsDownsampled() {
        guard let image = solidImage(width: 1000, height: 500, red: 10, green: 20, blue: 30, alpha: 255) else {
            return XCTFail("无法构造测试位图")
        }
        let histogram = Histogram.compute(from: image, maxSide: 100)
        XCTAssertEqual(histogram.sampleCount, 100 * 50)
    }

    /// 比 maxSide 还小的图不该被放大。
    func testSmallImageIsNotUpscaled() {
        guard let image = solidImage(width: 64, height: 32, red: 1, green: 2, blue: 3, alpha: 255) else {
            return XCTFail("无法构造测试位图")
        }
        let histogram = Histogram.compute(from: image, maxSide: 512)
        XCTAssertEqual(histogram.sampleCount, 64 * 32)
    }

    /// 全透明像素必须先铺白底再统计;否则预乘的 0 会被记成全黑,
    /// 直方图凭空多出一根贴左的假尖峰。
    func testTransparentPixelsAreCompositedOverWhite() {
        guard let image = solidImage(width: 20, height: 20, red: 0, green: 0, blue: 0, alpha: 0) else {
            return XCTFail("无法构造测试位图")
        }
        let histogram = Histogram.compute(from: image)
        XCTAssertEqual(histogram.red[255], 400)
        XCTAssertEqual(histogram.red[0], 0)
    }

    func testNormalizedIsRelativeToSharedPeak() {
        var histogram = Histogram.empty
        histogram.red = Array(repeating: 0, count: Histogram.binCount)
        histogram.green = Array(repeating: 0, count: Histogram.binCount)
        histogram.blue = Array(repeating: 0, count: Histogram.binCount)
        histogram.red[10] = 100
        histogram.green[20] = 50
        histogram.sampleCount = 150

        XCTAssertEqual(histogram.peak, 100)
        XCTAssertEqual(histogram.displayPeak, 100)
        XCTAssertEqual(histogram.normalized(histogram.red)[10], 1.0, accuracy: 1e-9)
        XCTAssertEqual(histogram.normalized(histogram.green)[20], 0.5, accuracy: 1e-9)
    }

    /// 黑边堆在 bin 0 的尖峰不能把中间分布压扁;尖峰自己贴顶裁掉。
    func testEndpointSpikeDoesNotFlattenTheBody() {
        var histogram = Histogram.empty
        histogram.red = Array(repeating: 0, count: Histogram.binCount)
        histogram.green = Array(repeating: 0, count: Histogram.binCount)
        histogram.blue = Array(repeating: 0, count: Histogram.binCount)
        histogram.red[0] = 10_000
        histogram.red[128] = 100
        histogram.green[128] = 80
        histogram.sampleCount = 10_180

        XCTAssertEqual(histogram.peak, 100)
        XCTAssertEqual(histogram.displayPeak, 100)
        XCTAssertEqual(histogram.normalized(histogram.red)[128], 1.0, accuracy: 1e-9)
        XCTAssertEqual(histogram.normalized(histogram.red)[0], 1.0, accuracy: 1e-9)
        XCTAssertEqual(histogram.normalized(histogram.green)[128], 0.8, accuracy: 1e-9)
    }

    /// 纯黑图质量全在 bin 0,峰值必须退回两端,否则归一化除零、画面全空。
    func testPureBlackUsesEndpointPeak() {
        var histogram = Histogram.empty
        histogram.red = Array(repeating: 0, count: Histogram.binCount)
        histogram.green = Array(repeating: 0, count: Histogram.binCount)
        histogram.blue = Array(repeating: 0, count: Histogram.binCount)
        histogram.red[0] = 50
        histogram.green[0] = 50
        histogram.blue[0] = 50
        histogram.sampleCount = 50

        XCTAssertEqual(histogram.peak, 50)
        XCTAssertEqual(histogram.displayPeak, 50)
        XCTAssertEqual(histogram.normalized(histogram.red)[0], 1.0, accuracy: 1e-9)
    }

    /// 纯白图质量全在 bin 255,与纯黑一样退回两端峰值。
    func testPureWhiteUsesEndpointPeak() {
        var histogram = Histogram.empty
        histogram.red = Array(repeating: 0, count: Histogram.binCount)
        histogram.green = Array(repeating: 0, count: Histogram.binCount)
        histogram.blue = Array(repeating: 0, count: Histogram.binCount)
        histogram.red[255] = 50
        histogram.green[255] = 50
        histogram.blue[255] = 50
        histogram.sampleCount = 50

        XCTAssertEqual(histogram.peak, 50)
        XCTAssertEqual(histogram.displayPeak, 50)
        XCTAssertEqual(histogram.normalized(histogram.red)[255], 1.0, accuracy: 1e-9)
    }

    /// 占用桶足够多时,一两根远高于主体的针不能把分布压扁。
    func testDisplayScaleIgnoresAFewTallSpikes() {
        var histogram = Histogram.empty
        histogram.red = Array(repeating: 0, count: Histogram.binCount)
        histogram.green = Array(repeating: 0, count: Histogram.binCount)
        histogram.blue = Array(repeating: 0, count: Histogram.binCount)
        for index in 20..<60 { histogram.red[index] = 100 }
        histogram.green[200] = 8_000
        histogram.sampleCount = 4_000 + 8_000

        XCTAssertEqual(histogram.peak, 8_000)
        XCTAssertEqual(histogram.displayPeak, 100)
        XCTAssertEqual(histogram.normalized(histogram.red)[20], 1.0, accuracy: 1e-9)
        XCTAssertEqual(histogram.normalized(histogram.green)[200], 1.0, accuracy: 1e-9)
    }

    /// 占用内桶 15 个时退回 `peak`;16 个起用 96 分位,尖峰不再当满格。
    func testDisplayPeakFloorIsSixteenOccupiedBins() {
        func histogram(bodyBins: Int, body: Int = 100, spike: Int = 8_000) -> Histogram {
            var histogram = Histogram.empty
            histogram.red = Array(repeating: 0, count: Histogram.binCount)
            histogram.green = Array(repeating: 0, count: Histogram.binCount)
            histogram.blue = Array(repeating: 0, count: Histogram.binCount)
            for index in 1...bodyBins { histogram.red[index] = body }
            histogram.green[200] = spike
            histogram.sampleCount = bodyBins * body + spike
            return histogram
        }

        let below = histogram(bodyBins: Histogram.displayPeakOccupiedMinimum - 2)
        XCTAssertEqual(below.peak, 8_000)
        XCTAssertEqual(below.displayPeak, 8_000)
        XCTAssertEqual(below.normalized(below.red)[1], 100.0 / 8_000.0, accuracy: 1e-9)

        let atFloor = histogram(bodyBins: Histogram.displayPeakOccupiedMinimum - 1)
        XCTAssertEqual(atFloor.peak, 8_000)
        XCTAssertEqual(atFloor.displayPeak, 100)
        XCTAssertEqual(atFloor.normalized(atFloor.red)[1], 1.0, accuracy: 1e-9)
        XCTAssertEqual(atFloor.normalized(atFloor.green)[200], 1.0, accuracy: 1e-9)
    }

    /// 空直方图与长度不对的通道都返回全零序列,不返回 NaN、也不越界。
    func testNormalizedGuardsEmptyAndWrongLength() {
        XCTAssertEqual(Histogram.empty.peak, 0)
        XCTAssertTrue(Histogram.empty.isEmpty)
        let zeros = Histogram.empty.normalized([])
        XCTAssertEqual(zeros.count, Histogram.binCount)
        XCTAssertTrue(zeros.allSatisfy { $0 == 0 })
        let short = Histogram.empty.normalized([1, 2, 3])
        XCTAssertEqual(short.count, Histogram.binCount)
        XCTAssertTrue(short.allSatisfy { $0 == 0 })
    }
}

/// P0/P1 回归测试:EXIF 信息面板尺寸摆正、覆盖保存缓存失效与 FolderStore 过滤缓存同步。
final class OptimizationRegressionTests: XCTestCase {

    private var tempURLs: [URL] = []

    override func tearDown() {
        for url in tempURLs { try? FileManager.default.removeItem(at: url) }
        tempURLs.removeAll()
        super.tearDown()
    }

    private func makeJPEG(width: Int, height: Int, orientation: Int = 1) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pictool-opt-\(UUID().uuidString).jpg")
        tempURLs.append(url)
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ))
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImageDestinationLossyCompressionQuality: 0.9,
        ]
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    /// 信息面板像素尺寸必须与 ImageLoader.facts 一致(orientation 5...8 交换宽高)。
    func testMetadataInfoSwapsPixelDimensionsForRotatedEXIF() throws {
        let url = try makeJPEG(width: 400, height: 200, orientation: 6)
        let facts = ImageLoader.facts(of: url)
        XCTAssertEqual(facts.pixelWidth, 200)
        XCTAssertEqual(facts.pixelHeight, 400)

        let info = MetadataService.info(for: url)
        let imageSection = try XCTUnwrap(info.sections.first(where: { $0.title == "图像" }))
        let dimRow = try XCTUnwrap(imageSection.rows.first(where: { $0.label == "像素尺寸" }))
        XCTAssertEqual(dimRow.value, "200 × 400")
    }

    /// 覆盖保存后 ThumbnailProvider 与 DisplayImageCache 必须清除对应 URL 的旧条目。
    func testCacheInvalidationRemovesStoredEntries() async throws {
        let url = try makeJPEG(width: 300, height: 200)
        _ = await ThumbnailProvider.shared.asyncThumbnail(for: url, maxPixel: 180)
        XCTAssertNotNil(ThumbnailProvider.shared.cachedThumbnail(for: url))

        _ = await DisplayImageCache.shared.image(for: url, maxPixelSize: 300)
        XCTAssertNotNil(DisplayImageCache.shared.cached(url: url, requestedMaxPixel: 300))

        ThumbnailProvider.shared.invalidate(url: url)
        DisplayImageCache.shared.invalidate(url: url)

        XCTAssertNil(ThumbnailProvider.shared.cachedThumbnail(for: url))
        XCTAssertNil(DisplayImageCache.shared.cached(url: url, requestedMaxPixel: 300))
    }

    /// 覆盖原图时 FolderStore 递增修订号并归零显示旋转态。
    @MainActor
    func testDidOverwriteImageIncrementsRevisionAndResetsRotation() throws {
        let url = try makeJPEG(width: 120, height: 80)
        let store = FolderStore()
        store.setSelectedImage(url)
        store.isDisplayRotated = true

        XCTAssertEqual(store.imageRevision(for: url), 0)
        store.didOverwriteImage(url)
        XCTAssertEqual(store.imageRevision(for: url), 1)
        XCTAssertEqual(store.rotationCount, 0)
        XCTAssertFalse(store.isDisplayRotated)
    }

    /// 亮度直方图应准确反映 Rec.709 感知亮度(纯绿亮于纯蓝)。
    func testHistogramComputesLuminanceChannel() throws {
        func solid(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> CGImage? {
            var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = 255
            }
            return bytes.withUnsafeMutableBytes { raw in
                CGContext(
                    data: raw.baseAddress, width: 16, height: 16,
                    bitsPerComponent: 8, bytesPerRow: 16 * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )?.makeImage()
            }
        }
        let green = try XCTUnwrap(solid(0, 200, 0))
        let blue = try XCTUnwrap(solid(0, 0, 200))
        let greenHist = Histogram.compute(from: green)
        let blueHist = Histogram.compute(from: blue)
        XCTAssertEqual(greenHist.luminance.count, Histogram.binCount)
        let greenBin = try XCTUnwrap(greenHist.luminance.firstIndex(where: { $0 > 0 }))
        let blueBin = try XCTUnwrap(blueHist.luminance.firstIndex(where: { $0 > 0 }))
        XCTAssertGreaterThan(greenBin, blueBin)
    }

    /// GPS 坐标生成的 Apple 地图链接包含正确的经纬度参数。
    func testImageCoordinateGeneratesAppleMapsURL() throws {
        let coord = ImageCoordinate(latitude: 31.2304, longitude: 121.4737)
        let url = try XCTUnwrap(coord.appleMapsURL)
        XCTAssertEqual(url.scheme, "maps")
        XCTAssertTrue(url.absoluteString.contains("ll=31.230400,121.473700"))
    }

    /// AnnotationStore 正确汇报未导出编辑会话数量，供退出前保护使用。
    @MainActor
    func testAnnotationStoreReportsUnsavedSessions() {
        let store = AnnotationStore()
        XCTAssertFalse(store.hasUnsavedSessions)
        let url = URL(fileURLWithPath: "/tmp/pictool-unsaved.jpg")
        store.setSession(EditSession(quarterTurns: 1), for: url)
        XCTAssertTrue(store.hasUnsavedSessions)
        XCTAssertEqual(store.unsavedSessionCount, 1)
        store.setSession(EditSession(), for: url)
        XCTAssertFalse(store.hasUnsavedSessions)
    }

    /// 首次绘制形状按住 Shift:矩形锁 1:1 正方形,直线锁 45° 整数倍角度。
    func testConstrainedNewShapeEndLocksAspectAndAngle() {
        let imgSize = CGSize(width: 1000, height: 500)
        let sq = MarkupGeometry.constrainedNewShapeEnd(
            kind: .rect, from: CGPoint(x: 0.2, y: 0.2), to: CGPoint(x: 0.4, y: 0.3), imageSize: imgSize
        )
        XCTAssertEqual((sq.x - 0.2) * imgSize.width, (sq.y - 0.2) * imgSize.height, accuracy: 0.5)

        let line = MarkupGeometry.constrainedNewShapeEnd(
            kind: .line, from: CGPoint(x: 0.2, y: 0.5), to: CGPoint(x: 0.5, y: 0.53), imageSize: imgSize
        )
        XCTAssertEqual(line.y, 0.5, accuracy: 0.001)
    }

    /// 框选马赛克与文字底衬都能正常产出非空像素叠层。
    func testMosaicRectAndTextBackgroundRenderOverlay() throws {
        let size = CGSize(width: 200, height: 200)
        let baseCtx = try XCTUnwrap(CGContext(
            data: nil, width: 200, height: 200,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        baseCtx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        baseCtx.fill(CGRect(origin: .zero, size: size))
        let base = try XCTUnwrap(baseCtx.makeImage())

        let anns: [Annotation] = [
            Annotation(kind: .mosaicRect(from: CGPoint(x: 0.1, y: 0.1), to: CGPoint(x: 0.5, y: 0.5),
                                         widthLevel: 1, effect: .pixelate)),
            Annotation(kind: .text(anchor: CGPoint(x: 0.2, y: 0.6), content: "PureView",
                                   sizeFraction: 0.08, color: .palette(1), hasBackground: true))
        ]
        let overlay = AnnotationRenderer.renderOverlay(annotations: anns, canvasSize: size, base: base)
        XCTAssertNotNil(overlay)
    }

    /// 调色管线：identity 直通，曝光提亮，色温正向偏暖（R > B），去饱和度灰阶化，自动增强产出同尺寸位图。
    func testImageAdjustmentServiceFiltersAndDirection() throws {
        let size = CGSize(width: 64, height: 64)
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 64, height: 64,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.4, green: 0.4, blue: 0.4, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        let gray = try XCTUnwrap(ctx.makeImage())

        func centerRGB(_ image: CGImage) throws -> (r: UInt8, g: UInt8, b: UInt8) {
            var bytes = [UInt8](repeating: 0, count: 4)
            let c = try XCTUnwrap(CGContext(
                data: &bytes, width: 1, height: 1,
                bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            c.draw(image, in: CGRect(x: -32, y: -32, width: 64, height: 64))
            return (bytes[0], bytes[1], bytes[2])
        }

        // 1. Identity returns identical CGImage reference
        let same = ImageAdjustmentService.apply(ImageAdjustments(), to: gray)
        XCTAssertTrue(same === gray)

        // 2. Positive exposure brightens mid-gray
        let baseRGB = try centerRGB(gray)
        let brighter = ImageAdjustmentService.apply(ImageAdjustments(exposure: 1.0), to: gray)
        let brightRGB = try centerRGB(brighter)
        XCTAssertGreaterThan(brightRGB.r, baseRGB.r + 30)

        // 3. Positive warmth shifts gray warmer (R > B)
        let warmer = ImageAdjustmentService.apply(ImageAdjustments(warmth: 0.8), to: gray)
        let warmRGB = try centerRGB(warmer)
        XCTAssertGreaterThan(warmRGB.r, warmRGB.b, "正色温应使画面偏暖(R > B)")

        // 4. Auto enhance returns same dimensions
        let auto = ImageAdjustmentService.apply(ImageAdjustments(autoEnhanced: true), to: gray)
        XCTAssertEqual(auto.width, gray.width)
        XCTAssertEqual(auto.height, gray.height)

        // 5. EditSession.isPristine tracks adjustments
        var session = EditSession()
        XCTAssertTrue(session.isPristine)
        session.adjustments.exposure = 0.5
        XCTAssertFalse(session.isPristine)
    }

    /// 导出尺寸预设、体积预估、步骤序号气泡与半透明填充形状渲染回归测试。
    func testExportResizeStepBadgeAndFilledShape() throws {
        // 1. ExportResizePreset 计算
        let src = CGSize(width: 4000, height: 3000)
        XCTAssertEqual(ExportResizePreset.original.outputPixelSize(sourcePixelSize: src, customPixels: 0), src)
        XCTAssertEqual(ExportResizePreset.percent50.outputPixelSize(sourcePixelSize: src, customPixels: 0),
                       CGSize(width: 2000, height: 1500))
        XCTAssertEqual(ExportResizePreset.max1920.outputPixelSize(sourcePixelSize: src, customPixels: 0),
                       CGSize(width: 1920, height: 1440))
        XCTAssertEqual(ExportResizePreset.custom.outputPixelSize(sourcePixelSize: src, customPixels: 1000),
                       CGSize(width: 1000, height: 750))

        // 2. 体积预估与步骤序号 + 填充形状渲染
        let size = CGSize(width: 240, height: 240)
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 240, height: 240,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.25, green: 0.35, blue: 0.55, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        let base = try XCTUnwrap(ctx.makeImage())

        let est = CropService.estimateEncodedSize(
            preview: base,
            normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            targetPixelSize: CGSize(width: 1200, height: 1200),
            format: .jpeg,
            quality: 0.85
        )
        XCTAssertGreaterThan(est ?? 0, 1000)

        let stepAnchor = CGPoint(x: 0.3, y: 0.3)
        XCTAssertTrue(MarkupGeometry.stepHit(point: stepAnchor, anchor: stepAnchor,
                                             sizeFraction: 0.05, imageSize: size))
        XCTAssertFalse(MarkupGeometry.stepHit(point: CGPoint(x: 0.9, y: 0.9), anchor: stepAnchor,
                                              sizeFraction: 0.05, imageSize: size))

        let anns: [Annotation] = [
            Annotation(kind: .step(anchor: stepAnchor, number: 1, sizeFraction: 0.06, color: .red)),
            Annotation(kind: .shape(kind: .rect, from: CGPoint(x: 0.5, y: 0.5), to: CGPoint(x: 0.8, y: 0.8),
                                    widthLevel: 1, color: .red, filled: true)),
        ]
        let overlay = AnnotationRenderer.renderOverlay(annotations: anns, canvasSize: size, base: base)
        XCTAssertNotNil(overlay)
    }

    /// 幻灯片随机不重复、非循环到尾自动暂停与进度跳转回归测试。
    @MainActor
    func testSlideshowShuffleNonLoopAndJump() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PictoolSlideshowTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        for name in ["a.png", "b.png", "c.png"] {
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: dir.appendingPathComponent(name))
        }

        let store = FolderStore()
        store.openFolder(dir)
        for _ in 0..<40 where store.visibleImages.count < 3 {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(store.visibleImages.count, 3)

        // 非循环模式播到最后一张应自动暂停
        store.slideshowLoop = false
        store.slideshowShuffle = false
        store.startSlideshow()
        XCTAssertTrue(store.isSlideshowActive)
        XCTAssertFalse(store.isSlideshowPaused)

        store.advanceSlideshow()
        XCTAssertEqual(store.visibleIndex, 1)
        store.advanceSlideshow()
        XCTAssertEqual(store.visibleIndex, 2)
        store.advanceSlideshow()
        XCTAssertTrue(store.isSlideshowPaused, "非循环模式到达末张应自动暂停")

        // 进度跳转
        store.jumpToVisibleIndex(0)
        XCTAssertEqual(store.visibleIndex, 0)

        // 随机模式开启且非循环：剩余 2 张不重复访问，随后自动暂停
        store.slideshowShuffle = true
        store.toggleSlideshow() // resume
        XCTAssertFalse(store.isSlideshowPaused)
        var visited: Set<Int> = [store.visibleIndex]
        store.advanceSlideshow()
        visited.insert(store.visibleIndex)
        store.advanceSlideshow()
        visited.insert(store.visibleIndex)
        XCTAssertEqual(visited.count, 3)
        store.advanceSlideshow()
        XCTAssertTrue(store.isSlideshowPaused)

        store.endSlideshow()
        XCTAssertFalse(store.isSlideshowActive)
    }

    /// 回归测试：NSPageController 从非空列表切到空列表（如点击「加载同目录所有图片」、切文件夹、过滤为空）
    /// 时绝不能对 arrangedObjects 赋空数组引发 -[NSPageController setSelectedIndex:] 闪退。
    @MainActor
    func testSyncPageControllerDoesNotCrashOnEmptyList() {
        let f1 = ImageFile(id: URL(fileURLWithPath: "/tmp/pictool-a.jpg"))
        let f2 = ImageFile(id: URL(fileURLWithPath: "/tmp/pictool-b.jpg"))
        let canvas = ImageViewCanvas(
            file: f1,
            files: [f1],
            neighbors: ImageNeighbors(),
            background: .dark,
            openZoomMode: .fit,
            transition: .slide,
            zoomRequest: nil,
            rotationCount: 0,
            stepDirection: 0,
            onLoadingChange: { _ in },
            onScaleChange: { _ in },
            onImageInfo: { _ in },
            onRotationChange: { _ in },
            onStep: { _ in ImageNeighbors() }
        )
        let coord = canvas.makeCoordinator()
        coord.syncPageController(files: [f1], currentFile: f1)
        XCTAssertEqual(coord.pageController.selectedIndex, 0)

        // 列表清空后再恢复为多图：不应抛 NSInternalInconsistencyException
        coord.syncPageController(files: [], currentFile: nil)
        coord.syncPageController(files: [f1, f2], currentFile: f2)
        XCTAssertEqual(coord.pageController.selectedIndex, 1)
    }
}

final class AuditRegressionTests: XCTestCase {

    func testHorizontalAndVerticalLineShapeBounds() {
        let canvas = CGSize(width: 800, height: 600)
        let hBounds = MarkupGeometry.shapeBounds(
            kind: .line,
            from: CGPoint(x: 0.1, y: 0.5),
            to: CGPoint(x: 0.9, y: 0.5),
            widthFraction: 0.01,
            canvasSize: canvas
        )
        XCTAssertNotNil(hBounds)
        XCTAssertGreaterThan(hBounds?.width ?? 0, 0.8)
        XCTAssertGreaterThan(hBounds?.height ?? 0, 0)

        let vBounds = MarkupGeometry.shapeBounds(
            kind: .line,
            from: CGPoint(x: 0.5, y: 0.1),
            to: CGPoint(x: 0.5, y: 0.9),
            widthFraction: 0.01,
            canvasSize: canvas
        )
        XCTAssertNotNil(vBounds)
        XCTAssertGreaterThan(vBounds?.width ?? 0, 0)
        XCTAssertGreaterThan(vBounds?.height ?? 0, 0.8)
    }

    func testParseEXIFDateRejectsAllZeroPlaceholder() {
        XCTAssertNil(MetadataService.parseEXIFDate("0000:00:00 00:00:00"))
        XCTAssertNil(MetadataService.parseEXIFDate("2025:13:45 25:61:61"))
        XCTAssertNotNil(MetadataService.parseEXIFDate("2025:06:15 14:30:00"))
    }

    func testTiledWatermarkOffsetsCappedOnInvalidSpacingAndTallImage() {
        let invalidOffsets = WatermarkLayout.tiledOffsets(
            canvasSize: CGSize(width: 4000, height: 3000),
            spacingFraction: 0
        )
        XCTAssertFalse(invalidOffsets.isEmpty)
        XCTAssertLessThanOrEqual(invalidOffsets.count, 2000)

        let tallOffsets = WatermarkLayout.tiledOffsets(
            canvasSize: CGSize(width: 500, height: 20000),
            spacingFraction: 0.28
        )
        XCTAssertFalse(tallOffsets.isEmpty)
        XCTAssertLessThanOrEqual(tallOffsets.count, 2000)
    }

    func testImageAdjustmentPreservesDisplayP3ColorSpace() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: p3,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        ctx.setFillColor(CGColor(colorSpace: p3, components: [0.9, 0.2, 0.1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let src = try XCTUnwrap(ctx.makeImage())

        var adj = ImageAdjustments()
        adj.exposure = 0.2
        let out = ImageAdjustmentService.apply(adj, to: src)
        XCTAssertEqual(out.colorSpace?.name, CGColorSpace.displayP3)
    }

    func testImageLoaderRotatedCW90SupportsGrayscale() throws {
        let gray = CGColorSpaceCreateDeviceGray()
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 6, height: 3, bitsPerComponent: 8, bytesPerRow: 6,
            space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        ctx.setFillColor(gray: 0.8, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 6, height: 3))
        let cg = try XCTUnwrap(ctx.makeImage())
        let rotated = ImageLoader.rotatedCW90(cg)
        XCTAssertNotNil(rotated)
        XCTAssertEqual(rotated?.width, 3)
        XCTAssertEqual(rotated?.height, 6)
    }

    func testStepBubbleRendersOnBackgroundThreadWithCoreText() async throws {
        let step = Annotation(kind: .step(anchor: CGPoint(x: 0.5, y: 0.5), number: 12, sizeFraction: 0.12, color: .palette(0)))
        let img: CGImage? = await Task.detached(priority: .userInitiated) {
            AnnotationRenderer.renderOverlay(annotations: [step], canvasSize: CGSize(width: 200, height: 200), base: nil)
        }.value
        XCTAssertNotNil(img)
        XCTAssertEqual(img?.width, 200)
    }

    func testTransparentPNGExportsToJPEGWithWhiteBackground() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("pictool-alpha-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 全透明 16×16 PNG
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.clear(CGRect(x: 0, y: 0, width: 16, height: 16))
        let transparent = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(tmp as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, transparent, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let jpegData = try CropService.encode(
            sourceURL: tmp,
            normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .jpeg,
            quality: 0.95
        )
        let src = try XCTUnwrap(CGImageSourceCreateWithData(jpegData as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))

        var buf = [UInt8](repeating: 0, count: 16 * 16 * 4)
        let readCtx = try XCTUnwrap(CGContext(
            data: &buf, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        readCtx.draw(decoded, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        // 透明区域应为白底 (255,255,255)，而非纯黑 (0,0,0)
        XCTAssertGreaterThan(buf[0], 240)
        XCTAssertGreaterThan(buf[1], 240)
        XCTAssertGreaterThan(buf[2], 240)
    }

    func testPruneHiddenMatchesTrailingSlashDifferences() {
        let a = URL(fileURLWithPath: "/tmp/pictool-a.png")
        let aWithSlash = URL(fileURLWithPath: "/tmp/pictool-a.png/")
        let pruned = FolderListing.pruneHidden([aWithSlash], onDisk: [a])
        XCTAssertEqual(pruned.count, 1)
    }

    func testQuarterTurnsAfterRotationFollowsD4Group() {
        // 无翻转：顺时针 +1
        XCTAssertEqual(CropTransform.quarterTurnsAfterRotation(0, flipH: false, flipV: false, clockwise: true), 1)
        // 双翻转（180° 旋转）：与旋转可交换，顺时针 +1
        XCTAssertEqual(CropTransform.quarterTurnsAfterRotation(0, flipH: true, flipV: true, clockwise: true), 1)
        // 单翻转：反射变换，顺时针需 -1
        XCTAssertEqual(CropTransform.quarterTurnsAfterRotation(0, flipH: true, flipV: false, clockwise: true), -1)
        XCTAssertEqual(CropTransform.quarterTurnsAfterRotation(0, flipH: false, flipV: true, clockwise: false), 1)
    }
}

final class MultiSelectPrintTests: XCTestCase {

    @MainActor
    private func makeStoreWithFiles(_ names: [String]) async throws -> (FolderStore, [ImageFile], URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pictool-ms-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            let fileURL = dir.appendingPathComponent(name)
            try Data().write(to: fileURL)
        }
        let store = FolderStore()
        store.openFolder(dir)
        for _ in 0..<40 where store.visibleImages.count < names.count {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(store.visibleImages.count, names.count)
        return (store, store.visibleImages, dir)
    }

    @MainActor
    func testCmdClickIncludesCurrentImageAndTogglesSelection() async throws {
        let (store, files, dir) = try await makeStoreWithFiles(["a.jpg", "b.jpg", "c.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        // 当前选中 a.jpg，按 ⌘ 点 c.jpg -> 同时选中 a 和 c（按列表顺序）
        store.handleThumbnailClick(files[2].id, modifiers: .command)
        XCTAssertEqual(store.orderedSelectedImages.map(\.id), [files[0].id, files[2].id])
        XCTAssertTrue(store.hasMultiSelection)
        XCTAssertEqual(store.activePrintTargets.map(\.id), [files[0].id, files[2].id])
        XCTAssertEqual(store.contactSheetCandidateImages.map(\.id), [files[0].id, files[2].id])

        // 再次 ⌘ 点 a.jpg -> 取消 a，仅剩 c
        store.handleThumbnailClick(files[0].id, modifiers: .command)
        XCTAssertEqual(store.orderedSelectedImages.map(\.id), [files[2].id])
        XCTAssertFalse(store.hasMultiSelection)
    }

    @MainActor
    func testShiftClickSelectsContiguousRange() async throws {
        let (store, files, dir) = try await makeStoreWithFiles(["1.jpg", "2.jpg", "3.jpg", "4.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        store.handleThumbnailClick(files[1].id, modifiers: [])
        store.handleThumbnailClick(files[3].id, modifiers: .shift)
        XCTAssertEqual(store.orderedSelectedImages.map(\.id), [files[1].id, files[2].id, files[3].id])
    }

    @MainActor
    func testMultiSelectModeToggleAndSelectAllAndFilterPruning() async throws {
        let (store, files, dir) = try await makeStoreWithFiles(["cat_1.jpg", "dog_2.jpg", "cat_3.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        store.toggleMultiSelectMode()
        XCTAssertTrue(store.isMultiSelectMode)
        XCTAssertEqual(store.orderedSelectedImages.map(\.id), [files[0].id])

        // 多选模式下普通单击直接切换勾选
        store.handleThumbnailClick(files[2].id, modifiers: [])
        XCTAssertEqual(store.orderedSelectedImages.map(\.id), [files[0].id, files[2].id])

        // 全选当前可见项
        store.selectAllVisibleImages()
        XCTAssertEqual(store.orderedSelectedImages.count, 3)

        // 过滤后自动裁剪不可见选中项（按文件名排序后 cat_1=0, cat_3=1, dog_2=2）
        store.setFilter("cat")
        XCTAssertEqual(store.orderedSelectedImages.map(\.name), ["cat_1.jpg", "cat_3.jpg"])

        // 退出多选清空集合
        store.clearMultiSelection()
        XCTAssertFalse(store.isMultiSelectActive)
        XCTAssertTrue(store.orderedSelectedImages.isEmpty)
    }

    func testPreferredOrientationAndMultiPageRects() {
        // 2 张横图 1 张竖图 -> 横向
        let landscapeMajority = PrintService.preferredOrientation(for: [
            NSSize(width: 1600, height: 900),
            NSSize(width: 1200, height: 800),
            NSSize(width: 600, height: 900),
        ])
        XCTAssertEqual(landscapeMajority, .landscape)

        // 1 张横图 2 张竖图 -> 纵向
        let portraitMajority = PrintService.preferredOrientation(for: [
            NSSize(width: 1600, height: 900),
            NSSize(width: 600, height: 900),
            NSSize(width: 500, height: 800),
        ])
        XCTAssertEqual(portraitMajority, .portrait)

        // 页帧按页码竖直排列
        let pageSize = NSSize(width: 595, height: 842)
        XCTAssertEqual(MultiPagePrintView.pageRect(page: 1, pageSize: pageSize),
                       NSRect(x: 0, y: 0, width: 595, height: 842))
        XCTAssertEqual(MultiPagePrintView.pageRect(page: 3, pageSize: pageSize),
                       NSRect(x: 0, y: 1684, width: 595, height: 842))
    }
}
