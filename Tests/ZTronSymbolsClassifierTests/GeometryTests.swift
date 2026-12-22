import XCTest
import CoreGraphics
@testable import ZTronSymbolsClassifier

final class GeometryTests: XCTestCase {
    func test_vector_operators() {
        let a = CGPoint(x: 1, y: 2)
        let b = CGPoint(x: 10, y: 30)

        XCTAssertEqual(a + b, CGPoint(x: 11, y: 32))
        XCTAssertEqual(a - b, CGPoint(x: -9, y: -28))
        XCTAssertEqual(3 * a, CGPoint(x: 3, y: 6))
        XCTAssertEqual(a.dot(b), 70)
    }

    func test_norm_and_distances() {
        let a = CGPoint(x: 1, y: 1)
        let b = CGPoint(x: 4, y: 5)

        XCTAssertEqual(CGPoint(x: -3, y: 4).norm(), 5)
        XCTAssertEqual(a.euclideanDistance(to: b), 5)
        XCTAssertEqual(a.manhattanDistance(to: b), 7)
        XCTAssertEqual(b.manhattanDistance(to: a), 7)
    }

    func test_segment_distance_is_measured_to_the_nearest_point_of_the_segment() {
        let a = CGPoint(x: 0, y: 0)
        let b = CGPoint(x: 10, y: 0)

        XCTAssertEqual(CGPoint.pointLineSegmentDistance(CGPoint(x: 6, y: 2), theSegmentA: a, theSegmentB: b), 2)
        XCTAssertEqual(CGPoint.pointLineSegmentDistance(CGPoint(x: -3, y: 4), theSegmentA: a, theSegmentB: b), 5)
        XCTAssertEqual(CGPoint.pointLineSegmentDistance(CGPoint(x: 13, y: 4), theSegmentA: a, theSegmentB: b), 5)
    }

    func test_hull_distance_from_outside() {
        let square = stroke((0, 0), (10, 0), (10, 10), (0, 10))

        XCTAssertEqual(CGPoint.pointHullDistance(CGPoint(x: 12, y: 5), theHull: square), 2)
        XCTAssertEqual(CGPoint.pointHullDistance(CGPoint(x: 13, y: 14), theHull: square), 5)
        XCTAssertEqual(CGPoint.pointHullDistance(CGPoint(x: -1, y: 5), theHull: square), 1)
        XCTAssertEqual(CGPoint.pointHullDistance(CGPoint(x: 5, y: 3), theHull: stroke((0, 0), (10, 0))), 3)
        XCTAssertEqual(CGPoint.pointHullDistance(CGPoint(x: 13, y: 0), theHull: stroke((0, 0), (10, 0))), 3)
        XCTAssertEqual(CGPoint.pointHullDistance(CGPoint(x: 5, y: 3), theHull: stroke((0, 0), (6, 0), (0, 8))), 1, accuracy: 1e-12)
        XCTAssertEqual(CGPoint.pointHullDistance(CGPoint(x: 3, y: 4), theHull: stroke((0, 0))), 5)
    }

    /// `grahamConvexHull` returns three points in the order they were drawn in, so a hull can run clockwise. LB.hs:91-96 gets 1.41 here.
    func test_hull_distance_from_outside_a_clockwise_triangle() {
        XCTAssertEqual(CGPoint.pointHullDistance(CGPoint(x: -1, y: 1), theHull: stroke((0, 0), (0, 4), (4, 0))), 1)
    }

    func test_concatenate_strokes_keeps_drawing_order() {
        let strokes = [stroke((2, 2), (1, 1)), [], stroke((3, 3))]

        XCTAssertEqual(CGPoint.concatenateStrokes(array: strokes), stroke((2, 2), (1, 1), (3, 3)))
        XCTAssertEqual(CGPoint.concatenateStrokes(array: []), [])
    }

    func test_stroke_descriptions() {
        let points = stroke((1, 2), (-0.5, 3))

        XCTAssertEqual(points.toCGString(), "[\nCGPoint(x: 1.0, y: 2.0),\nCGPoint(x: -0.5, y: 3.0),\n]\n")
    }

    func test_bottom_right_is_the_corner_with_the_largest_coordinates() {
        XCTAssertEqual(CGRect(x: 1, y: 2, width: 3, height: 5).bottomRight(), CGPoint(x: 4, y: 7))
    }

    func test_clamp() {
        XCTAssertEqual((-1.0..<1.0).clamp(-1.5), -1)
        XCTAssertEqual((-1.0..<1.0).clamp(0.5), 0.5)
        XCTAssertEqual((-1.0..<1.0).clamp(1.5), 1)
    }
}
