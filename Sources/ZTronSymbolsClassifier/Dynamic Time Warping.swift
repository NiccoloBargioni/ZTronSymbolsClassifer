import Foundation

public class DTW {
    public init() { }


    /// Greedily computes the Dynamic Time Warping of two input time series (DTW.hs:45-58).
    ///
    /// Starting from the first pair, it always takes the cheapest of the three next steps; on a tie it advances the left series first, then both.
    /// Once one series reaches its last value, that value is compared with the rest of the other series, beginning with the pair reached, which therefore counts twice.
    ///
    /// - Parameter lhsSequence: The first time sequence. Must not be empty.
    /// - Parameter rhsSequence: The second time sequence. Must not be empty.
    /// - Parameter measure: The distance between an element of `lhsSequence`, always the first argument, and an element of `rhsSequence`.
    ///   DTW.hs:50 swaps the two once the right series reaches its last value, which makes a difference only for a measure that is not symmetric.
    /// - Returns: The mean of the distances along the path.
    public static func greedyDynamicTimeWarping<T>(_ lhsSequence: [T], _ rhsSequence: [T], measure: (T, T) -> Double) -> Double {
        guard !lhsSequence.isEmpty && !rhsSequence.isEmpty else {
            fatalError("Cannot compare empty series!")
        }

        var currentDistance = measure(lhsSequence[0], rhsSequence[0])
        var length = 1

        var lhsIndex: Int = 0
        var rhsIndex: Int = 0

        // Stops as soon as either series reaches its last value (DTW.hs:49-50).
        while lhsIndex < lhsSequence.count - 1 && rhsIndex < rhsSequence.count - 1 {
            let left = measure(lhsSequence[lhsIndex + 1], rhsSequence[rhsIndex])
            let mid = measure(lhsSequence[lhsIndex + 1], rhsSequence[rhsIndex + 1])
            let right = measure(lhsSequence[lhsIndex], rhsSequence[rhsIndex + 1])

            var min = left
            var moveLHS = 1
            var moveRHS = 0

            if mid < min {
                min = mid
                moveLHS = 1
                moveRHS = 1
            }

            if right < min {
                min = right
                moveLHS = 0
                moveRHS = 1
            }

            currentDistance += min
            length += 1

            lhsIndex += moveLHS;
            rhsIndex += moveRHS;
        }

        while lhsIndex == lhsSequence.count - 1 && rhsIndex < rhsSequence.count {
            currentDistance += measure(lhsSequence[lhsIndex], rhsSequence[rhsIndex])
            rhsIndex += 1
            length += 1
        }

        while rhsIndex == rhsSequence.count - 1 && lhsIndex < lhsSequence.count {
            currentDistance += measure(lhsSequence[lhsIndex], rhsSequence[rhsIndex])
            lhsIndex += 1
            length += 1
        }

        return currentDistance / Double(length)
    }


    /// Computes the constrained Dynamic Time Warping of two input time series (DTW.hs:29-42).
    ///
    /// Only pairs `(i, j)` with `|i - j| <= windowSize` can be on the path.
    ///
    /// - Parameter lhsSequence: The first time sequence. Must not be empty.
    /// - Parameter rhsSequence: The second time sequence. Must not be empty.
    /// - Parameter windowSize: How far the path may move away from the diagonal, to each side. With a negative value no path is possible.
    /// - Parameter measure: This is a function that takes two elements of the input sequences and returns a Double representing the distance between these two elements.
    /// - Returns: The mean of the distances along the cheapest path, or infinity if no path stays within the window.
    public static func constrainedDynamicTimeWarping<T>(_ lhsSequence: [T], _ rhsSequence: [T], windowSize: Int, measure: (T, T) -> Double) -> Double {
        guard !lhsSequence.isEmpty && !rhsSequence.isEmpty else {
            fatalError("Cannot compare empty series!")
        }

        // A window wider than both series allows every path, and any negative one none. Limiting it keeps `i ± window` from overflowing.
        let window = Swift.min(Swift.max(windowSize, -1), Swift.max(lhsSequence.count, rhsSequence.count))

        return Self.cheapestPath(lhsSequence, rhsSequence, measure: measure) { i in
            let first = Swift.max(1, i - window)
            let last = Swift.min(rhsSequence.count, i + window)
            // Rows that the window does not reach stay at infinity (DTW.hs:42).
            return first <= last ? first...last : nil
        }
    }


    /// Computes the unconstrained Dynamic Time Warping of two input time series (DTW.hs:14-27).
    ///
    /// - Parameter lhsSequence: The first time sequence. Must not be empty.
    /// - Parameter rhsSequence: The second time sequence. Must not be empty.
    /// - Parameter measure: This is a function that takes two elements of the input sequences and returns a Double representing the distance between these two elements.
    /// - Returns: The mean of the distances along the cheapest path.
    public static func unconstrainedDynamicTimeWarping<T>(_ lhsSequence: [T], _ rhsSequence: [T], measure: (T, T) -> Double) -> Double {
        guard !lhsSequence.isEmpty && !rhsSequence.isEmpty else {
            fatalError("Cannot compare empty series!")
        }

        return Self.cheapestPath(lhsSequence, rhsSequence, measure: measure) { _ in 1...rhsSequence.count }
    }


    /// The mean cost along the cheapest path from the first pair to the last, through the cells that `columns` allows in each row (1-based).
    ///
    /// Every cell keeps the cost of the cheapest path to it and the number of steps on that path. Of two equally cheap paths, the shorter one counts (DTW.hs:26).
    /// Unlike DTW.hs:40, an empty path has no steps, so that the mean is taken over exactly the pairs on the path.
    private static func cheapestPath<T>(_ lhsSequence: [T], _ rhsSequence: [T], measure: (T, T) -> Double, columns: (Int) -> ClosedRange<Int>?) -> Double {
        let rows = lhsSequence.count + 1
        let width = rhsSequence.count + 1

        var cost = [Double](repeating: .infinity, count: rows * width)
        var steps = [Int](repeating: 0, count: rows * width)
        cost[0] = 0

        for i in 1..<rows {
            guard let allowed = columns(i) else { continue }

            for j in allowed {
                let here = i * width + j
                var cheapest = here - 1

                for predecessor in [here - width - 1, here - width] {
                    if cost[predecessor] < cost[cheapest] || (cost[predecessor] == cost[cheapest] && steps[predecessor] < steps[cheapest]) {
                        cheapest = predecessor
                    }
                }

                cost[here] = measure(lhsSequence[i - 1], rhsSequence[j - 1]) + cost[cheapest]
                steps[here] = steps[cheapest] + 1
            }
        }

        // A last cell that no path reaches keeps an infinite cost and no steps: infinity / 0 is infinity.
        return cost[rows * width - 1] / Double(steps[rows * width - 1])
    }
}
