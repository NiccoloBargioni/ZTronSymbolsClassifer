import XCTest
@testable import ZTronSymbolsClassifier

/// Expected values follow from the definitions in the original's DTW.hs, with |a - b| as the measure.
final class DynamicTimeWarpingTests: XCTestCase {
    private func greedy(_ lhs: [Double], _ rhs: [Double]) -> Double {
        return DTW.greedyDynamicTimeWarping(lhs, rhs) { abs($0 - $1) }
    }

    private func constrained(_ lhs: [Double], _ rhs: [Double], window: Int) -> Double {
        return DTW.constrainedDynamicTimeWarping(lhs, rhs, windowSize: window) { abs($0 - $1) }
    }

    private func unconstrained(_ lhs: [Double], _ rhs: [Double]) -> Double {
        return DTW.unconstrainedDynamicTimeWarping(lhs, rhs) { abs($0 - $1) }
    }

    func test_equal_series_are_at_distance_zero() {
        let series: [Double] = [3, 1, 4, 1, 5, 9]

        XCTAssertEqual(greedy(series, series), 0)
        XCTAssertEqual(constrained(series, series, window: 1), 0)
        XCTAssertEqual(unconstrained(series, series), 0)
    }

    func test_warping_absorbs_repeated_values() {
        XCTAssertEqual(greedy([0, 5, 9], [0, 0, 5, 5, 9]), 0)
        XCTAssertEqual(constrained([0, 5, 9], [0, 0, 5, 5, 9], window: 2), 0)
        XCTAssertEqual(unconstrained([0, 5, 9], [0, 0, 5, 5, 9]), 0)

        XCTAssertEqual(greedy([0, 0, 5, 5, 9], [0, 5, 9]), 0)
        XCTAssertEqual(constrained([1, 0, 0, 1], [1, 0, 1], window: 1), 0)
        XCTAssertEqual(unconstrained([0, 0, 5, 5, 9], [0, 5, 9]), 0)
    }

    func test_every_value_needs_a_partner() {
        for (lhs, rhs) in [([5.0], [0.0, 5.0]), ([0, 5], [5]), ([0, 0], [5, 1])] {
            XCTAssertGreaterThan(greedy(lhs, rhs), 0)
            XCTAssertGreaterThan(constrained(lhs, rhs, window: 1), 0)
            XCTAssertGreaterThan(unconstrained(lhs, rhs), 0)
        }
    }

    /// (0,0) (2,0) (4,4), then the 4 against both remaining values of 4: a total of 2 over 5 steps.
    /// Going from (0,0) to (2,4) would cost just as much, but a tie advances the left series alone.
    func test_greedy_advances_the_left_series_on_a_tie() {
        XCTAssertEqual(greedy([0, 2, 4], [0, 4, 4]), 0.4)
    }

    /// (1,5) (1,2) (2,2) (2,3), then the 3 against all of 2, 5 and 2: a total of 10 over 7 steps.
    func test_greedy_follows_the_cheapest_step_in_every_direction() {
        XCTAssertEqual(greedy([1, 1, 2, 5, 2], [5, 2, 3]), 10.0 / 7.0)
    }

    /// (0,0) (0,1) (5,5) and the last pair again: a total of 1 over 4 steps.
    func test_greedy_advances_the_right_series_when_that_is_cheapest() {
        XCTAssertEqual(greedy([0, 5], [0, 1, 5]), 0.25)
    }

    /// A longer pair that still moves in all three directions near the end: a total of 10 over 18 steps.
    func test_greedy_on_longer_series() {
        XCTAssertEqual(greedy([4, 8, 1, 0, 9, 7, 4, 8, 2, 3, 3, 5], [4, 4, 5, 5, 0, 9, 4, 7, 8, 8, 3, 5]), 10.0 / 18.0)
    }

    /// The first pair, then the single value against the whole other series: 1 + (1 + 2) over 3 steps.
    func test_greedy_compares_a_single_value_with_the_whole_series() {
        XCTAssertEqual(greedy([1], [0, 3]), 4.0 / 3.0)
    }

    func test_unconstrained_averages_the_cost_along_the_path() {
        XCTAssertEqual(unconstrained([0, 10, 20], [1, 11, 21]), 1)
    }

    /// 1 + 1 over two steps, and 0 + 1 + 2 over three. DTW.hs:40 starts counting at one and gets less: do not copy that.
    func test_constrained_averages_the_cost_along_the_path() {
        XCTAssertEqual(constrained([0, 0], [1, 1], window: 1), 1)
        XCTAssertEqual(constrained([1, 2, 3], [1], window: 2), 1)
    }

    /// Two paths cost 1 here. The shorter one counts, as in DTW.hs:26: 1 over two steps.
    func test_the_shorter_of_two_equally_cheap_paths_counts() {
        XCTAssertEqual(unconstrained([0, 0], [0, 1]), 0.5)
        XCTAssertEqual(constrained([0, 0], [0, 1], window: 1), 0.5)
    }

    /// Only a warp of two positions lines these up; a window of one leaves a cost.
    func test_constrained_does_not_look_beyond_its_window() {
        XCTAssertEqual(constrained([0, 0, 0, 7], [0, 7, 7, 7], window: 2), 0)
        XCTAssertGreaterThan(constrained([0, 0, 0, 7], [0, 7, 7, 7], window: 1), 0)
    }

    /// Only for coverage: the type has nothing but static functions.
    func test_can_be_instantiated() {
        XCTAssertNotNil(DTW())
    }
}
