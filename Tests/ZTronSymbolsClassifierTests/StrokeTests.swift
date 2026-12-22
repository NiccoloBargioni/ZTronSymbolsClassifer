import XCTest
import CoreGraphics
@testable import ZTronSymbolsClassifier

/// Where the original has the function, expected values follow from its definition in Strokes.hs.
final class StrokeTests: XCTestCase {
    private let fifteenDegrees = Double.pi / 12

    func test_bounding_box() {
        XCTAssertEqual(stroke((3, 1), (-2, 4), (0, -5)).boundingBox(), CGRect(x: -2, y: -5, width: 5, height: 9))
        XCTAssertEqual(stroke((3, 1)).boundingBox(), CGRect(x: 3, y: 1, width: 0, height: 0))
    }

    // MARK: - refit

    func test_refit_scales_each_axis_and_moves_the_stroke_into_the_rect() {
        let points = stroke((1, 1), (2, 1), (3, 5))
        assertClose(points.refit(CGRect(x: 10, y: 20, width: 1, height: 2)), stroke((10, 20), (10.5, 20), (11, 22)))
        assertClose(points.refit(CGRect(x: 20, y: 10, width: 1, height: 2)), stroke((20, 10), (20.5, 10), (21, 12)))
    }

    func test_refit_centers_a_stroke_along_an_axis_it_has_no_extent_in() {
        assertClose(stroke((0, 7), (2, 7)).refit(unitSquare), stroke((0, 0.5), (1, 0.5)))
        assertClose(stroke((7, 0), (7, 2)).refit(unitSquare), stroke((0.5, 0), (0.5, 1)))
        assertClose(stroke((7, 7)).refit(unitSquare), stroke((0.5, 0.5)))
    }

    func test_refit_of_an_empty_stroke_is_empty() {
        XCTAssertEqual(Stroke().refit(unitSquare), [])
    }

    // MARK: - aspectFit

    func test_aspect_fit_fills_the_width_with_a_wider_source() {
        let fitted = Stroke().aspectFit(source: CGRect(x: 5, y: 5, width: 8, height: 4), target: CGRect(x: 10, y: 20, width: 2, height: 2))
        XCTAssertEqual(fitted, CGRect(x: 10, y: 20.5, width: 2, height: 1))
    }

    func test_aspect_fit_fills_the_height_with_a_taller_source() {
        let fitted = Stroke().aspectFit(source: CGRect(x: 5, y: 5, width: 4, height: 8), target: CGRect(x: 10, y: 20, width: 2, height: 2))
        XCTAssertEqual(fitted, CGRect(x: 10.5, y: 20, width: 1, height: 2))
    }

    func test_aspect_refit_keeps_proportions() {
        assertClose(stroke((0, 0), (4, 2)).aspectRefit(in: unitSquare), stroke((0, 0.25), (1, 0.75)))
        assertClose(stroke((3, 9), (5, 9)).aspectRefit(in: unitSquare), stroke((0, 0.5), (1, 0.5)))
        assertClose(stroke((9, 3), (9, 5)).aspectRefit(in: unitSquare), stroke((0.5, 0), (0.5, 1)))
    }

    // MARK: - length and redistribution

    func test_stroke_length_adds_up_the_segments() {
        XCTAssertEqual(Stroke().strokeLength(), 0)
        XCTAssertEqual(stroke((5, 5)).strokeLength(), 0)
        XCTAssertEqual(stroke((0, 0), (3, 4), (3, 10)).strokeLength(), 11)
    }

    /// The original can return the last point twice, which is why `sanitize` calls `unduplicate` again.
    func test_redistribute_spreads_points_evenly_around_corners() {
        assertClose(stroke((0, 0), (2, 0), (2, 2)).redistribute(5).unduplicate(), stroke((0, 0), (1, 0), (2, 0), (2, 1), (2, 2)))
        assertClose(stroke((0, 0), (1, 0), (9, 0)).redistribute(10).unduplicate(), (0...9).map { CGPoint(x: Double($0), y: 0) })
    }

    func test_redistribute_to_one_point_or_fewer() {
        let line = stroke((0, 0), (9, 0))
        XCTAssertEqual(line.redistribute(1), stroke((0, 0)))
        XCTAssertEqual(line.redistribute(0), [])
        XCTAssertEqual(stroke((3, 4)).redistribute(1), stroke((3, 4)))
        XCTAssertLessThanOrEqual(stroke((3, 4)).redistribute(0).count, 1)
        XCTAssertEqual(Stroke().redistribute(10), [])
    }

    /// Strokes.hs:156 skips segments shorter than what is left of the step, so repeated points cost nothing.
    func test_redistribute_by_step_skips_repeated_points() {
        assertClose(stroke((0, 0), (0, 0), (1, 0), (1, 0), (3, 0)).redistribute(step: 1).unduplicate(), stroke((0, 0), (1, 0), (2, 0), (3, 0)))
        XCTAssertEqual(stroke((3, 4)).redistribute(step: 1), stroke((3, 4)))
        XCTAssertEqual(Stroke().redistribute(step: 1), [])
    }

    // MARK: - cleaning up

    func test_unduplicate_drops_repeated_neighbours_only() {
        XCTAssertEqual(stroke((0, 0), (0, 0), (1, 0), (1, 1e-11), (0, 0)).unduplicate(), stroke((0, 0), (1, 0), (0, 0)))
        XCTAssertEqual(stroke((2, 2), (2, 2), (2, 2)).unduplicate(), stroke((2, 2)))
        XCTAssertEqual(stroke((2, 2)).unduplicate(), stroke((2, 2)))
        XCTAssertEqual(stroke((2, 2), (2, 2 + 1e-9)).unduplicate().count, 2)
        XCTAssertEqual(Stroke().unduplicate(), [])
    }

    func test_smooth_averages_triples_and_keeps_both_ends() {
        assertClose(stroke((0, 0), (3, 3), (6, 0), (9, 3)).smooth(), stroke((0, 0), (3, 1), (6, 2), (9, 3)))
        assertClose(stroke((0, 0), (3, 3), (6, 0)).smooth(), stroke((0, 0), (3, 1), (6, 0)))
        XCTAssertEqual(stroke((0, 0), (3, 3)).smooth(), stroke((0, 0), (3, 3)))
        XCTAssertEqual(Stroke().smooth(), [])
    }

    func test_dominant_keeps_corners_and_drops_points_on_straight_lines() {
        let corner = stroke((0, 0), (1, 0), (2, 0), (2, 1), (2, 2))
        XCTAssertEqual(corner.dominant(fifteenDegrees), stroke((0, 0), (2, 0), (2, 2)))
        XCTAssertEqual(stroke((0, 0), (1, 0), (2, 0)).dominant(fifteenDegrees), stroke((0, 0), (2, 0)))

        let staircase = stroke((0, 0), (1, 0), (1, 1), (2, 1), (2, 2))
        XCTAssertEqual(staircase.dominant(fifteenDegrees), staircase)
    }

    func test_dominant_keeps_a_turn_of_exactly_the_threshold() {
        let corner = stroke((0, 0), (1, 0), (1, 1))
        XCTAssertEqual(corner.dominant(.pi / 2), corner)
    }

    /// The cosine of the angle between these segments rounds to slightly more than one.
    func test_dominant_recognises_a_straight_line_despite_rounding() {
        XCTAssertEqual(stroke((0, 0), (1, 5), (3, 15)).dominant(fifteenDegrees), stroke((0, 0), (3, 15)))
    }

    func test_dominant_keeps_reversals_and_points_without_a_direction() {
        let reversal = stroke((0, 0), (2, 0), (1, 0))
        XCTAssertEqual(reversal.dominant(fifteenDegrees), reversal)

        let repeated = stroke((0, 0), (0, 0), (1, 0))
        XCTAssertEqual(repeated.dominant(fifteenDegrees), repeated)
    }

    func test_dominant_leaves_short_strokes_alone() {
        XCTAssertEqual(stroke((0, 0), (1, 0)).dominant(fifteenDegrees), stroke((0, 0), (1, 0)))
        XCTAssertEqual(Stroke().dominant(fifteenDegrees), [])
    }

    // MARK: - sanitize

    func test_sanitize_reduces_straight_lines_to_their_ends() {
        let horizontal = (0...30).map { CGPoint(x: 100 + Double($0), y: 40) }
        let vertical = (0...30).map { CGPoint(x: 100, y: 40 + 2 * Double($0)) }
        let sanitized = [horizontal, vertical].sanitize()

        XCTAssertEqual(sanitized.count, 2)
        assertClose(sanitized[0], stroke((0, 0.5), (1, 0.5)))
        assertClose(sanitized[1], stroke((0.5, 0), (0.5, 1)))
    }

    func test_sanitize_describes_a_circle_with_ten_points() {
        let circle = [arc(from: 0, to: 360)].sanitize()[0]

        XCTAssertEqual(circle.count, 10)
        XCTAssertTrue(circle.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 })
        XCTAssertTrue(circle.allSatisfy { $0.euclideanDistance(to: CGPoint(x: 0.5, y: 0.5)) > 0.4 })
    }

    /// The ten points of these arcs turn by about 15.5 and 14.4 degrees each, just above and just below the threshold.
    func test_sanitize_keeps_turns_above_fifteen_degrees_only() {
        XCTAssertGreaterThanOrEqual([arc(from: 0, to: 140)].sanitize()[0].count, 8)
        XCTAssertLessThan([arc(from: 0, to: 130)].sanitize()[0].count, 8)
    }

    func test_sanitize_ignores_repeated_points() {
        let repeated = stroke((0, 0), (0, 0), (4, 0), (4, 4), (4, 4))
        XCTAssertEqual([repeated].sanitize(), [stroke((0, 0), (4, 0), (4, 4))].sanitize())
    }

    func test_sanitize_smooths_a_trembling_line() {
        let trembling = (0...30).map { CGPoint(x: Double($0), y: 1.2 * Double($0 % 2)) }
        XCTAssertEqual([trembling].sanitize()[0].count, 2)
    }

    /// Three rounds along a triangle with equal sides. Smoothing moves all inner points to its centre, where one of them is enough.
    func test_sanitize_drops_points_that_smoothing_moves_to_one_spot() {
        let rounds = polyline(headings: [0, 120, 240, 0, 120, 240, 0, 120, 240])
        XCTAssertEqual([rounds].sanitize()[0].count, 3)
    }

    /// If raw points are smoothed first, as in the original, the first two points of one stroke and all points of the other meet.
    func test_sanitize_copes_with_a_shaky_start() {
        for shaky in [stroke((100, 100), (101, 100), (99, 100), (103, 104), (110, 112), (120, 130)), stroke((100, 100), (101, 100), (99, 100), (100, 100))] {
            let sanitized = [shaky].sanitize()[0]
            XCTAssertFalse(sanitized.isEmpty)
            XCTAssertTrue(sanitized.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        }
    }

    func test_sanitize_keeps_the_first_ten_strokes() {
        let strokes = (1...12).map { stroke((0, 0), (Double($0), 12)) }

        XCTAssertEqual(strokes.sanitize(), Strokes(strokes.prefix(10)).sanitize())
        XCTAssertEqual(strokes.sanitize().count, 10)
        XCTAssertEqual(Strokes().sanitize(), [])
    }
}
