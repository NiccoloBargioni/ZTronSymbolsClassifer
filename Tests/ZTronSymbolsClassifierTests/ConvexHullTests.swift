import XCTest
import CoreGraphics
@testable import ZTronSymbolsClassifier

/// Expected values follow from the definitions in the original's LB.hs. It has no distance between two hulls.
final class ConvexHullTests: XCTestCase {
    func test_convex_means_a_strict_left_turn() {
        let a = CGPoint(x: 1, y: 2)
        let b = CGPoint(x: 2, y: 2)

        for (c, isLeftTurn) in [(CGPoint(x: 3, y: 3), true), (CGPoint(x: 3, y: 1), false), (CGPoint(x: 3, y: 2), false)] {
            XCTAssertEqual(CGPoint.isConvex(a, b, c), isLeftTurn)
        }
    }

    func test_angle_is_the_ratio_of_x_to_y() {
        XCTAssertEqual(CGPoint(x: 1, y: 2).angle(), 0.5)
        XCTAssertEqual(CGPoint(x: -1, y: 2).angle(), -0.5)
        XCTAssertEqual(CGPoint(x: 3, y: 0).angle(), .infinity)
        XCTAssertEqual(CGPoint.zero.angle(), .infinity)
    }

    func test_compare_sorts_counterclockwise() {
        let low = CGPoint(x: 2, y: 1)
        let high = CGPoint(x: 1, y: 2)

        XCTAssertEqual(CGPoint.compare(low, high), -1)
        XCTAssertEqual(CGPoint.compare(high, low), 1)
    }

    func test_step_accepts_the_first_three_points() {
        XCTAssertEqual(CGPoint.step(hull: [], point: .zero), stroke((0, 0)))
        XCTAssertEqual(CGPoint.step(hull: stroke((0, 0), (1, 0)), point: CGPoint(x: 2, y: -1)), stroke((0, 0), (1, 0), (2, -1)))
    }

    /// (9, 4) lies to the left of the hull's first edge, but to the right of its last one.
    func test_step_replaces_the_last_point_unless_the_new_one_turns_left() {
        let hull = stroke((0, 0), (4, 0), (5, 1))

        XCTAssertEqual(CGPoint.step(hull: hull, point: CGPoint(x: 1, y: 3)), stroke((0, 0), (4, 0), (5, 1), (1, 3)))
        XCTAssertEqual(CGPoint.step(hull: hull, point: CGPoint(x: 9, y: 4)), stroke((0, 0), (4, 0), (9, 4)))
    }

    func test_min_point_is_the_lowest_and_then_the_leftmost() {
        XCTAssertEqual(stroke((0, 5), (4, 1), (2, 1), (3, 1), (0, 9)).minPoint(), CGPoint(x: 2, y: 1))
    }

    /// Only the order counts here: LB.hs:32 also moves the points back, see `convexHullMovesToTheOrigin`.
    func test_sort_points_goes_counterclockwise_around_the_pivot() {
        let sorted = stroke((11, 25), (4, 23), (10, 20), (16, 24), (12, 21)).sortPoints(relativeTo: CGPoint(x: 10, y: 20))
        XCTAssertEqual(sorted.map { $0 - sorted[0] }, stroke((0, 0), (2, 1), (6, 4), (1, 5), (-6, 3)))
    }

    func test_graham_drops_interior_points() {
        let points = stroke((3, 3), (1, 5), (6, 4), (0, 0), (3, 6), (5, 1))
        XCTAssertEqual(points.grahamConvexHull(), stroke((0, 0), (5, 1), (6, 4), (3, 6), (1, 5)))
        XCTAssertEqual(stroke((3, 3), (6, 4), (0, 0), (3, 6), (5, 1)).grahamConvexHull(), stroke((0, 0), (5, 1), (6, 4), (3, 6)))
    }

    func test_graham_leaves_a_handful_of_points_alone() {
        let triangle = stroke((0, 0), (5, 1), (3, 6))
        XCTAssertEqual(triangle.grahamConvexHull(), triangle)
    }

    // MARK: - distance between hulls

    func test_hull_distance_to_an_empty_hull_is_infinite() {
        XCTAssertEqual([CGPoint].distance([], stroke((0, 0))), .infinity)
        XCTAssertEqual([CGPoint].distance(stroke((0, 0)), []), .infinity)
    }

    func test_hull_distance_between_points() {
        XCTAssertEqual([CGPoint].distance(stroke((3, 4)), stroke((0, 0))), 5)
    }

    /// The hulls in this and the next tests are at most 1 apart. Beyond that, see `hullDistanceMixesSquaredAndPlainDistances`.
    func test_hull_distance_between_squares() {
        let square = stroke((0, 0), (1, 0), (1, 1), (0, 1))
        let touching = stroke((2, 1), (1, 1), (1, 0), (2, 0))
        let oneApart = stroke((3, 1), (2, 1), (2, 0), (3, 0))

        XCTAssertEqual([CGPoint].distance(touching, square), 0)
        XCTAssertEqual([CGPoint].distance(oneApart, square), 1)
    }

    func test_hull_distance_between_a_square_and_a_triangle_pointing_at_it() {
        let square = stroke((0, 0), (1, 0), (1, 1), (0, 1))
        XCTAssertEqual([CGPoint].distance(stroke((2, 0), (3, -1), (3, 1)), square), 1)
    }

    /// Irregular hulls whose nearest points are two corners, checked against every pair of edges.
    func test_hull_distance_between_nearest_corners() {
        let pairs: [(ConvexHull, ConvexHull, dx: Double, dy: Double)] = [
            (stroke((-1.5, -0.875), (-3.375, -1.875), (-2, -2)), stroke((0, -0.75), (0, -0.375), (-1, -0.5)), 0.5, 0.375),
            (stroke((1, 2.5), (0, 1.25), (1.25, 2)), stroke((-0.125, 0.5), (-1, -0.875), (0.25, -0.875)), 0.125, 0.75),
            (stroke((0.875, 1.75), (0.875, 0.875), (1.875, 0.5), (2.125, 0.75), (1.875, 1)), stroke((-0.625, -0.75), (0.25, -0.5), (0.25, 0.625)), 0.625, 0.25),
            (stroke((-2.375, 0), (-2.625, -0.5), (-1.25, -0.75)), stroke((-0.875, -0.875), (0.5, -0.625), (0.125, 1), (-0.375, 0.125)), 0.375, 0.125),
            // These two overlap in their bounding boxes only.
            (stroke((1, 0), (3.5, 0), (2.5, 1)), stroke((0, 1.5), (0.5, 0.5), (2, 3)), 0.5, 0.5),
        ]
        for (lhs, rhs, dx, dy) in pairs {
            XCTAssertEqual([CGPoint].distance(lhs, rhs), hypot(dx, dy), accuracy: 1e-12)
        }
    }
}
