import XCTest
import CoreGraphics
@testable import ZTronSymbolsClassifier

final class StrokeSampleTests: XCTestCase {
    private func triangles(x: Double, y: Double) -> StrokeSample {
        let triangle = stroke((x, y), (x + 1, y), (x, y + 1))
        return StrokeSample(strokes: [triangle, triangle, triangle])
    }

    func test_strokes_come_back_unchanged() {
        let strokes = [stroke((0, 1), (2, 3)), []] + (0..<10).map { stroke((Double($0), 5)) }
        XCTAssertEqual(StrokeSample(strokes: strokes).getStrokes(), strokes)
    }

    func test_distance_ignores_where_strokes_are_split() {
        let points = (0..<12).map { CGPoint(x: Double($0), y: 0) }
        let oneStroke = StrokeSample(strokes: [points])
        let twelveStrokes = StrokeSample(strokes: points.map { [$0] })

        XCTAssertEqual(StrokeSample.distance(oneStroke, twelveStrokes), 0)
        XCTAssertEqual(StrokeSample.distance(twelveStrokes, oneStroke), 0)
    }

    func test_distance_compares_points_by_manhattan_distance() {
        let a = StrokeSample(strokes: [stroke((0, 0))])
        let b = StrokeSample(strokes: [stroke((3, 4))])

        XCTAssertEqual(StrokeSample.distance(a, b), 7)
    }

    /// The distance is not symmetric.
    func test_distance_goes_from_the_first_sample_to_the_second() {
        let a = StrokeSample(strokes: [stroke((0, 0), (2, 0), (4, 0))])
        let b = StrokeSample(strokes: [stroke((0, 0), (4, 0), (4, 0))])

        XCTAssertEqual(StrokeSample.distance(a, b), 0.4)
        XCTAssertEqual(StrokeSample.distance(b, a), 0.5)
    }

    func test_lower_bound_of_equal_samples_is_zero() {
        XCTAssertEqual(StrokeSample.distanceLowerBound(triangles(x: 0, y: 0), triangles(x: 0, y: 0)), 0)
    }

    func test_lower_bound_of_four_points() {
        let sample = StrokeSample(strokes: [stroke((0, 0), (1, 0)), stroke((1, 1)), stroke((0, 1))])
        XCTAssertEqual(StrokeSample.distanceLowerBound(sample, sample), 0)
    }

    func test_lower_bound_of_samples_one_apart() {
        XCTAssertEqual(StrokeSample.distanceLowerBound(triangles(x: 2, y: 0), triangles(x: 0, y: 0)), 1)
    }
}
