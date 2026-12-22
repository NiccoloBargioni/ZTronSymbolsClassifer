import XCTest
import CoreGraphics
@testable import ZTronSymbolsClassifier

/// Implements only `~~` and gets `/~` from the protocol.
private struct DefinesSimilar: Sim {
    let value: Int
    static func ~~ (lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value }
}

/// Implements only `/~` and gets `~~` from the protocol.
private struct DefinesDissimilar: Sim {
    let value: Int
    static func /~ (lhs: Self, rhs: Self) -> Bool { lhs.value != rhs.value }
}

final class SimilarityTests: XCTestCase {
    func test_each_operator_defaults_to_the_negation_of_the_other() {
        XCTAssertFalse(DefinesSimilar(value: 1) /~ DefinesSimilar(value: 1))
        XCTAssertTrue(DefinesSimilar(value: 1) /~ DefinesSimilar(value: 2))

        XCTAssertTrue(DefinesDissimilar(value: 1) ~~ DefinesDissimilar(value: 1))
        XCTAssertFalse(DefinesDissimilar(value: 1) ~~ DefinesDissimilar(value: 2))
    }

    func test_doubles_are_similar_when_closer_than_EPS() {
        XCTAssertTrue(0.0 ~~ 0.9e-10)
        XCTAssertTrue(0.9e-10 ~~ 0.0)
        XCTAssertTrue(5.0 ~~ 5.0)
        XCTAssertFalse(5.0 ~~ -5.0)
        XCTAssertFalse(0.0 ~~ Double.EPS)
        XCTAssertTrue(0.0 /~ Double.EPS)
    }

    func test_points_are_similar_by_distance_and_not_per_coordinate() {
        XCTAssertTrue(CGPoint.zero ~~ CGPoint(x: 0.7e-10, y: 0.7e-10))
        XCTAssertFalse(CGPoint.zero ~~ CGPoint(x: 0.8e-10, y: 0.8e-10))
        XCTAssertFalse(CGPoint.zero ~~ CGPoint(x: Double.EPS, y: 0))
    }
}
