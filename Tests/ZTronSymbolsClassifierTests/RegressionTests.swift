import Foundation
import CoreGraphics
import Testing
@testable import ZTronSymbolsClassifier

/// Classifier.hs:26 gives every sample type a lower bound of 0, unless it defines a better one.
private struct SampleWithoutLowerBound: Sample {
    static func distance(_ a: any Sample, _ b: any Sample) -> Double { 1 }
}

/// An identifier that counts how often it is compared with another.
private struct CountedIdentifier: Hashable {
    static let comparisons = Counter()
    let value: Int

    static func == (lhs: Self, rhs: Self) -> Bool {
        comparisons.increment()
        return lhs.value == rhs.value
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(value)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() { lock.withLock { count += 1 } }
    func reset() { lock.withLock { count = 0 } }
    var value: Int { lock.withLock { count } }
}

/// Lets a few threads wait for each other, for a second at most.
final class Meeting: @unchecked Sendable {
    private let condition = NSCondition()
    private var expected = 0
    private var arrived = 0
    private var missed = false

    func reset(expecting count: Int) {
        condition.lock(); defer { condition.unlock() }
        (expected, arrived, missed) = (count, 0, false)
    }

    func arrive() {
        condition.lock(); defer { condition.unlock() }
        arrived += 1
        condition.broadcast()
        let deadline = Date(timeIntervalSinceNow: 1)
        while arrived < expected {
            if !condition.wait(until: deadline) {
                missed = missed || arrived < expected
                return
            }
        }
    }

    var allMet: Bool {
        condition.lock(); defer { condition.unlock() }
        return !missed && arrived >= expected
    }
}

/// A sample whose distance waits at a meeting until every expected thread is inside a distance as well.
private struct RendezvousSample: Sample {
    static let meeting = Meeting()

    static func distance(_ a: any Sample, _ b: any Sample) -> Double {
        meeting.arrive()
        return 0
    }
}

/// A sample class whose distance compares its subclasses alike.
class BaseClassSample: Sample, @unchecked Sendable {
    let value: Double

    init(value: Double) {
        self.value = value
    }

    static func distance(_ a: any Sample, _ b: any Sample) -> Double {
        return abs((a as! BaseClassSample).value - (b as! BaseClassSample).value)
    }
}

final class SubclassSample: BaseClassSample, @unchecked Sendable { }
final class OtherSubclassSample: BaseClassSample, @unchecked Sendable { }

/// Strokes.hs:152-162 as written, to compare with. It loops forever where a whole step cannot move a point, so it only gets strokes where that cannot happen.
private func originalRedistribute(_ points: Stroke, step: Double) -> Stroke {
    guard points.count > 1 else { return points }
    var result: Stroke = [points[0]]
    var rest = points
    var first = 0
    var left = step

    while rest.count - first > 1 {
        let (p, q) = (rest[first], rest[first + 1])
        let direction = q - p
        let distance = direction.norm()
        if distance < left {
            left -= distance
            first += 1
        } else {
            let inserted = p + (left / distance) * direction
            result.append(inserted)
            rest[first] = inserted
            left = step
        }
    }

    result.append(rest[first])
    return result
}

/// Counts the comparisons, and those made on the main thread.
private struct ThreadNotingSample: Sample {
    static let comparisons = Counter()
    static let comparisonsOnTheMainThread = Counter()
    let value: Double

    static func distance(_ a: any Sample, _ b: any Sample) -> Double {
        comparisons.increment()
        if Thread.isMainThread {
            comparisonsOnTheMainThread.increment()
        }
        return abs((a as! Self).value - (b as! Self).value)
    }
}

@MainActor private final class Recognizer {
    let classifier = Classifier<String>(samplelimit: 5)

    func rank(_ drawing: StrokeSample) async -> [Score<String>] {
        let classifier = self.classifier
        return await Task.detached { classifier.classify(sampleType: StrokeSample.self, unknown: drawing) }.value
    }
}

/// One or more tests for each finding of ADVERSARIAL_REVIEW.md that a test can show. Each failed before its fix.
/// Each test expects the correct result: the original's where it has the function and is right, otherwise the one that follows from the definition.
@Suite struct RegressionTests {
    private let fifteenDegrees = Double.pi / 12

    private func distance(_ a: Double, _ b: Double) -> Double { abs(a - b) }

    // MARK: - Stroke preprocessing

    /// Strokes.hs:180 measures the turn from the last point it kept, so small turns add up.
    @Test func dominantAddsUpSmallTurns() {
        let curve = polyline(headings: [0, 12, 24, 36, 48])
        #expect(curve.dominant(fifteenDegrees) == [curve[0], curve[2], curve[4], curve[5]])
    }

    @Test func parenthesesKeepTheirCurve() {
        let sanitized = [arc(from: 225, to: 135), arc(from: -45, to: 45)].sanitize()
        #expect(sanitized[0].count > 2)
        #expect(sanitized[1].count > 2)
    }

    /// Webserver.hs:34-41 smooths the raw points, fits them into the box, and only then reduces them to ten.
    /// Smoothing lowers the peak, so the place of `aspectRefit` matters too.
    @Test func sanitizeSmoothsBeforeItReducesTheStroke() {
        let peak = (0...16).map { CGPoint(x: Double($0), y: 24 - 3 * abs(Double($0) - 8)) }
        let expected = peak.unduplicate().smooth().aspectRefit(in: unitSquare).redistribute(10).unduplicate().dominant(fifteenDegrees)
        #expect(isClose([peak].sanitize()[0], expected))
    }

    /// Strokes.hs:117 puts a source without any extent in the middle of the target.
    @Test func aspectFitPutsAPointInTheMiddle() {
        let fitted = Stroke().aspectFit(source: CGRect(x: 3, y: 4, width: 0, height: 0), target: unitSquare)
        #expect(fitted == CGRect(x: 0.5, y: 0.5, width: 0, height: 0))
    }

    /// Strokes.hs:152-163 places the points as far apart as asked, and keeps the last point.
    /// Around 1e16 neighbouring numbers are 2 apart, so a step of 0.5 cannot move a point. The walk goes on with the next point instead of looping forever.
    /// Strokes.hs:157 puts a point even where only a rounding remainder of the step is left, and starts a whole step from there.
    /// Skipping such a corner straightened the rest of the stroke. Points on a grid, such as pixels, ran into it often.
    @Test func redistributeByStepFollowsTheOriginal() {
        let sixths = (0...6).map { CGPoint(x: Double($0) / 6, y: 0) }
        #expect(sixths.redistribute(step: 0.5) == originalRedistribute(sixths, step: 0.5))
        #expect(sixths.redistribute(step: 0.5).count == 4)

        let tenths = (0...10).map { CGPoint(x: Double($0) / 10, y: 0) }
        #expect(tenths.redistribute(step: 0.4) == originalRedistribute(tenths, step: 0.4))
        #expect(tenths.redistribute(step: 0.4).count == 4)

        var generator = SplitMix64(seed: 11)
        var differences: [Stroke] = []
        for _ in 0..<20_000 {
            let grid = [1.0, 6, 10][Int.random(in: 0..<3, using: &generator)]
            let points = (0..<Int.random(in: 2...9, using: &generator)).map { _ in
                CGPoint(x: Double(Int.random(in: 0...5, using: &generator)) / grid, y: Double(Int.random(in: 0...5, using: &generator)) / grid)
            }
            let step = [0.1, 0.25, 0.4, 0.5, 1][Int.random(in: 0..<5, using: &generator)] / grid * 3
            if points.redistribute(step: step) != originalRedistribute(points, step: step) {
                differences.append(points)
            }
        }
        #expect(differences.isEmpty, "\(differences.count) strokes differ, the first: \(differences.first ?? [])")
    }

    /// The bracket from (3, 2) over (2, 1), (4, 2) and (0, 2) to (2, 0) keeps its two corners, instead of becoming a straight line.
    @Test func sanitizeKeepsTheCornersOfABracket() throws {
        let bracket = try #require([stroke((3, 2), (2, 1), (4, 2), (0, 2), (2, 0))].sanitize().first)
        let corners = stroke((0.75, 1), (0.75, 5.0 / 6), (0.25, 5.0 / 6), (0.25, 0))

        #expect(bracket.count == corners.count, "\(bracket)")
        #expect(zip(bracket, corners).allSatisfy { $0.euclideanDistance(to: $1) < 1e-9 }, "\(bracket)")
    }

    @Test(.timeLimit(.minutes(1))) func redistributeEndsWhenTheStepIsTooSmallToMove() {
        let far = stroke((1e16, 0), (1e16 + 8, 0))
        #expect(far.redistribute(step: 0.5) == far)
    }

    @Test func redistributeByStepKeepsTheStep() {
        let points = stroke((0, 0), (6, 0)).redistribute(step: 2.5).unduplicate()
        #expect(isClose(points, stroke((0, 0), (2.5, 0), (5, 0), (6, 0))))
    }

    /// Strokes.hs:151-163 walks along the stroke once. A pencil reports about 240 points a second, so 300 points take about a second to draw.
    /// The old walk was cubic in the points: 300 took seconds in a debug build, but a release build was fast enough to pass. 1,000 points catch it in both.
    /// The limit leaves room for a machine twenty times slower than needed.
    @Test func sanitizeKeepsUpWithLongStrokes() throws {
        var pointsKept = 0
        for count in [300, 1_000] {
            let long = arc(from: 0, to: 720, count: count)
            let elapsed = try (0..<3).map { _ in try ContinuousClock().measure { pointsKept += try #require([long].sanitize().first).count } }.min()!
            try #require(elapsed < .milliseconds(50), "\(count) points took \(elapsed)")
        }
        #expect(pointsKept > 0)
    }

    /// Webserver.hs:41 keeps the first ten strokes before it looks at a single point, so a huge eleventh stroke costs nothing.
    /// The lazy `prefix(10)` of a filtered collection had to find where the prefix ends, and so filtered all points of the eleventh stroke.
    @Test func sanitizeNeverLooksAtStrokesAfterTheTenth() {
        let tenLines = (1...10).map { stroke((0, 0), (Double($0), 12)) }
        #expect((tenLines + [stroke((3, 4))]).sanitize() == tenLines.sanitize())

        let huge = arc(from: 0, to: 720, count: 1_000_000)
        let drawing = tenLines + [huge]
        let clock = ContinuousClock()
        var (pointsSeen, strokesKept) = (0, 0)
        let lookingOnce = (0..<3).map { _ in clock.measure { pointsSeen += huge.filter { $0.x.isFinite && $0.y.isFinite }.count } }.min()!
        let sanitizing = (0..<5).map { _ in clock.measure { strokesKept += drawing.sanitize().count } }.min()!

        #expect(pointsSeen == 3 * huge.count && strokesKept == 5 * 10)
        #expect(sanitizing < lookingOnce / 10, "Sanitizing took \(sanitizing), looking at the points of the eleventh stroke once \(lookingOnce)")
    }

    /// 0.2 + (0.9 - 0.2) rounds to 0.8999999999999999, so a box made of an origin and a size can miss the far corner.
    @Test func boundingBoxContainsEveryPoint() {
        let points = stroke((0.2, 0.2), (0.9, 0.9))
        let box = points.boundingBox()
        #expect(points.allSatisfy { box.minX <= $0.x && $0.x <= box.maxX && box.minY <= $0.y && $0.y <= box.maxY })
    }

    /// The same rounding moved the far corner of this stroke to 1.0000000000000002.
    @Test func refitStaysInsideTheTarget() {
        #expect(stroke((0.18, 0.18), (0.68, 0.68)).refit(unitSquare) == stroke((0, 0), (1, 1)))
    }

    /// Strokes.hs:141 compares every point with the last one kept, so small steps add up.
    @Test func unduplicateComparesWithTheLastPointKept() {
        #expect(stroke((0, 0), (0.6e-10, 0), (1.2e-10, 0)).unduplicate() == stroke((0, 0), (1.2e-10, 0)))
    }

    // MARK: - Dynamic time warping

    /// DTW.hs:49-50 counts the pair it stopped at twice, whichever series ends first. The port does so for one of them only.
    @Test func greedyTimeWarpingTreatsBothSeriesAlike() {
        #expect(DTW.greedyDynamicTimeWarping([0, 1], [0, 1, 5], measure: distance) == 1)
        #expect(DTW.greedyDynamicTimeWarping([0, 1, 5], [0, 1], measure: distance) == 1)
    }

    /// DTW.hs:26 counts the steps of the cheapest path, and line 18 divides by them: 3 over three steps, and 1 over four.
    @Test func unconstrainedTimeWarpingDividesByThePathLength() {
        #expect(DTW.unconstrainedDynamicTimeWarping([0, 0, 0], [1], measure: distance) == 1)
        #expect(DTW.unconstrainedDynamicTimeWarping([0, 0, 1], [0, 1, 0], measure: distance) == 0.25)
    }

    /// 4 over four steps, and 1 over four. DTW.hs:40 starts counting at one and gets 0.8 and 0.2: do not copy that.
    @Test func constrainedTimeWarpingDividesByThePathLength() {
        #expect(DTW.constrainedDynamicTimeWarping([0, 0, 0, 0], [1, 1, 1, 1], windowSize: 1, measure: distance) == 1)
        #expect(DTW.constrainedDynamicTimeWarping([0, 0, 1], [0, 1, 0], windowSize: 1, measure: distance) == 0.25)
    }

    /// `measure` is only called during the call, so a closure parameter can be passed on as it is.
    @Test func timeWarpingTakesAMeasureThatDoesNotEscape() {
        func total(_ measure: (Double, Double) -> Double) -> Double {
            return DTW.greedyDynamicTimeWarping([0, 1], [0, 2], measure: measure)
                + DTW.constrainedDynamicTimeWarping([0, 1], [0, 2], windowSize: 1, measure: measure)
                + DTW.unconstrainedDynamicTimeWarping([0, 1], [0, 2], measure: measure)
        }
        #expect(total { abs($0 - $1) } == 1.75)
    }

    // MARK: - Lower bounding

    /// LB.hs:20 makes an exception for the origin only, so a point straight above the pivot comes after those on its right.
    @Test func pointsAboveThePivotSortBetweenTheSides() {
        #expect(CGPoint.compare(CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 3)) == -1)
    }

    /// LB.hs:31 sorts the nearer of two points in the same direction first.
    @Test func pointsInOneDirectionSortNearestFirst() {
        let near = CGPoint(x: 1, y: 1)
        let far = CGPoint(x: 2, y: 2)
        #expect(CGPoint.compare(near, far) == -1)
        #expect(CGPoint.compare(far, near) == 1)
    }

    /// LB.hs:32 moves the sorted points back to where they were.
    @Test func convexHullStaysWhereThePointsAre() {
        let points = stroke((13, 23), (11, 25), (16, 24), (10, 20), (13, 26), (15, 21))
        #expect(points.grahamConvexHull() == stroke((10, 20), (15, 21), (16, 24), (13, 26), (11, 25)))
    }

    /// LB.hs:26 skips the hull only when there are fewer than four points.
    @Test func convexHullDropsAnInteriorPointAmongFour() {
        #expect(stroke((0, 0), (6, 1), (2, 2), (1, 6)).grahamConvexHull() == stroke((0, 0), (6, 1), (1, 6)))
    }

    @Test func convexHullOfASquareIsTheSquare() {
        let square = stroke((0, 0), (4, 0), (4, 4), (0, 4))
        #expect((square + stroke((2, 2))).grahamConvexHull() == square)
    }

    /// LB.hs:26-27 returns every corner once, also when the outline ends where it began.
    @Test func convexHullHasEveryCornerOnce() {
        let square = stroke((0, 0), (4, 0), (4, 4), (0, 4))
        #expect((square + stroke((0, 0))).grahamConvexHull() == square)
    }

    /// LB.hs:91-96 looks only at edges that have the point on their outside. That is right for the square only: the triangle runs clockwise.
    @Test func pointInsideAHullIsAtDistanceZero() {
        #expect(CGPoint.pointHullDistance(CGPoint(x: 1, y: 2), theHull: stroke((0, 0), (4, 0), (4, 4), (0, 4))) == 0)
        #expect(CGPoint.pointHullDistance(CGPoint(x: 1, y: 1), theHull: stroke((0, 0), (0, 4), (4, 0))) == 0)
    }

    /// For the edge between two equal points, `pointLineSegmentDistance` divides 0 by 0. The points are 5 away.
    @Test func hullOfEqualPointsIsOnePoint() {
        #expect(CGPoint.pointHullDistance(.zero, theHull: stroke((3, 4), (3, 4))) == 5)
    }

    /// Squared distances between corners are compared with plain distances to edges, and the root is taken of both.
    @Test func hullDistanceComparesPlainDistances() {
        let square = stroke((0, 0), (1, 0), (1, 1), (0, 1))
        #expect([CGPoint].distance(stroke((5, 0), (6, 0), (6, 1), (5, 1)), square) == 4)
        #expect([CGPoint].distance(stroke((1.25, 0.5), (2, 0), (2, 1)), square) == 0.25)
    }

    /// Hulls run counterclockwise, but the edges are compared as if they ran clockwise. The nearest corners are never visited together.
    @Test func hullDistanceFindsTheNearestCorners() {
        let square = stroke((0, 0), (1, 0), (1, 1), (0, 1))
        #expect([CGPoint].distance(stroke((-1.5, 0.5), (-1, 0), (-0.5, 0)), square) == 0.5)
    }

    /// The top of the first square and the bottom of the second are 1 apart. Of two parallel edges, only one end each is looked at.
    @Test func hullDistanceFindsParallelEdges() {
        let square = stroke((0, 0), (2, 0), (2, 2), (0, 2))
        #expect([CGPoint].distance(square, stroke((-1, 3), (1, 3), (1, 5), (-1, 5))) == 1)
    }

    /// The moved square covers a corner of the first one, the bar only crosses its edges, and the small square lies inside it.
    @Test func overlappingHullsAreAtDistanceZero() {
        let square = stroke((0, 0), (4, 0), (4, 4), (0, 4))
        let moved = stroke((2, 2), (6, 2), (6, 6), (2, 6))
        let bar = stroke((1, -1), (3, -1), (3, 5), (1, 5))
        let small = stroke((1, 1), (2, 1), (2, 2), (1, 2))
        #expect([CGPoint].distance(square, moved) == 0)
        #expect([moved, bar, small].allSatisfy { [CGPoint].distance(square, $0) == 0 && [CGPoint].distance($0, square) == 0 })
    }

    /// Too few points, too few strokes, and a valid pair whose nearest strokes are the ignored last ones.
    @Test func lowerBoundNeverExceedsTheDistance() {
        let short = StrokeSample(strokes: [stroke((0, 0), (1, 0), (1, 1))])
        let twoStrokes = StrokeSample(strokes: [stroke((0, 0), (1, 0)), stroke((1, 1), (0, 1))])
        let left = StrokeSample(strokes: [stroke((0, 0), (0, 1)), stroke((0.5, 0), (0.5, 1)), stroke((1, 0), (1, 1))])
        let right = StrokeSample(strokes: [stroke((1, 0), (1, 1)), stroke((0.5, 0), (0.5, 1)), stroke((1, 0), (1, 1))])

        for (a, b) in [(short, short), (twoStrokes, twoStrokes), (left, right)] {
            #expect(StrokeSample.distanceLowerBound(a, b) <= StrokeSample.distance(a, b))
        }
    }

    /// A point at the pivot's height with y = -0.0 got the direction -infinity and was sorted last, so the scan could drop an outer point.
    @Test func convexHullIgnoresTheSignOfZero() {
        let positive = [CGPoint(x: 0, y: 0), CGPoint(x: 0.6, y: 0.6), CGPoint(x: 0.5, y: 1), CGPoint(x: 1, y: 0)]
        let negative = [CGPoint(x: 0, y: 0), CGPoint(x: 0.6, y: 0.6), CGPoint(x: 0.5, y: 1), CGPoint(x: 1, y: -0.0)]

        #expect(negative.grahamConvexHull() == positive.grahamConvexHull())
        #expect(CGPoint.pointHullDistance(CGPoint(x: 0.5, y: 1), theHull: negative.grahamConvexHull()) == 0)
    }

    /// An edge shorter than about 1e-162 has a squared length of 0, so the projection on it was 0 / 0 and its distance NaN, which `min` passed over.
    @Test func hullDistanceCopesWithEdgesTooShortToSquare() {
        let tiny = [CGPoint(x: 0, y: 0), CGPoint(x: 1e-200, y: 0)]
        #expect(CGPoint.pointHullDistance(CGPoint(x: 0, y: 5), theHull: tiny) == 5)
        #expect(CGPoint.pointLineSegmentDistance(CGPoint(x: 0, y: 5), theSegmentA: tiny[0], theSegmentB: tiny[1]) == 5)
    }

    /// Both defects above let the bound exceed the distance of drawings that were not sanitized.
    @Test func lowerBoundNeverExceedsTheDistanceOfOddDrawings() {
        let negativeZero = StrokeSample(strokes: [stroke((0, 0), (0.6, 0.6)) + [CGPoint(x: 1, y: -0.0)] + Array(repeating: CGPoint(x: 0.5, y: 1), count: 100)])
        let top = StrokeSample(strokes: [stroke((0.5, 1))])
        #expect(StrokeSample.distanceLowerBound(negativeZero, top) <= StrokeSample.distance(negativeZero, top))

        let tinyLow = StrokeSample(strokes: [stroke((0, 0), (1e-200, 0))])
        let tinyHigh = StrokeSample(strokes: [stroke((0, 5), (1e-200, 5))])
        #expect(StrokeSample.distanceLowerBound(tinyLow, tinyHigh) <= StrokeSample.distance(tinyLow, tinyHigh))
    }

    /// The hulls were measured with squares of coordinates, which lose their precision below about 1e-154 and overflow above about 1e154:
    /// the bound of two points 1.57e-162 apart was 2.22e-162, and of two points 1e155 apart infinite. It must hold at every scale.
    /// The tolerance is the rounding of the mean in `distance`: a millionth of a millionth, or a few of the smallest steps of `Double` for distances that small.
    @Test func lowerBoundHoldsAtEveryScale() {
        func holds(_ a: StrokeSample, _ b: StrokeSample) -> Bool {
            let (bound, distance) = (StrokeSample.distanceLowerBound(a, b), StrokeSample.distance(a, b))
            return bound >= 0 && bound <= distance * (1 + 1e-12) + 4 * Double.leastNonzeroMagnitude
        }

        let origin = StrokeSample(strokes: [stroke((0, 0))])
        // Drawings with no coordinate other than zero have no scale to take out.
        #expect(StrokeSample.distanceLowerBound(origin, StrokeSample(strokes: [stroke((0, 0), (-0.0, 0))])) == 0)
        for far in [1.5721607509378357e-162, 1e155, 5e-324, 1e-300, 1e300, Double.greatestFiniteMagnitude / 2] {
            let point = StrokeSample(strokes: [stroke((far, 0))])
            #expect(holds(origin, point), "\(far): bound \(StrokeSample.distanceLowerBound(origin, point)), distance \(StrokeSample.distance(origin, point))")
        }

        var generator = SplitMix64(seed: 17)
        var failures: [Double] = []
        for _ in 0..<2_000 {
            let scale = pow(10.0, Double.random(in: -320...300, using: &generator))
            func drawing() -> StrokeSample {
                StrokeSample(strokes: (0..<Int.random(in: 1...3, using: &generator)).map { _ in
                    (0..<Int.random(in: 1...6, using: &generator)).map { _ in
                        CGPoint(x: scale * Double.random(in: -1...1, using: &generator), y: scale * Double.random(in: -1...1, using: &generator))
                    }
                })
            }
            if !holds(drawing(), drawing()) {
                failures.append(scale)
            }
        }
        #expect(failures.isEmpty, "\(failures.count) of 2,000 pairs, at scales from \(failures.min() ?? 0) to \(failures.max() ?? 0)")

        // Along an axis the Manhattan distance equals the straight one, so the bound has no room to spare.
        var farFailures: [Double] = []
        for _ in 0..<2_000 {
            let far = pow(10.0, Double.random(in: -320...300, using: &generator))
            let angle = Double.random(in: 0...(2 * .pi), using: &generator)
            for point in [stroke((far, 0)), stroke((0, -far)), stroke((far * cos(angle), far * sin(angle)))] where !holds(origin, StrokeSample(strokes: [point])) {
                farFailures.append(far)
            }
        }
        #expect(farFailures.isEmpty, "\(farFailures.count) single points, from \(farFailures.min() ?? 0) to \(farFailures.max() ?? 0) away")
    }

    /// The bound holds for pairs of drawings with any number of strokes and points, sanitized or not.
    @Test func lowerBoundNeverExceedsTheDistanceOfRandomDrawings() {
        var generator = SplitMix64(seed: 13)
        func drawing() -> StrokeSample {
            let strokes = (0..<Int.random(in: 1...4, using: &generator)).map { _ in
                (0..<Int.random(in: 1...12, using: &generator)).map { _ in
                    CGPoint(x: Double.random(in: -3...3, using: &generator), y: Double.random(in: -3...3, using: &generator))
                }
            }
            return StrokeSample(strokes: Bool.random(using: &generator) ? strokes.sanitize() : strokes)
        }
        for _ in 0..<500 {
            let (a, b) = (drawing(), drawing())
            let bound = StrokeSample.distanceLowerBound(a, b)
            #expect(bound >= 0 && bound <= StrokeSample.distance(a, b) + 1e-12)
        }
    }

    @Test func sampleTypesNeedNoLowerBoundOfTheirOwn() {
        #expect(SampleWithoutLowerBound.distanceLowerBound(SampleWithoutLowerBound(), SampleWithoutLowerBound()) == 0)
    }

    // MARK: - Classifier

    /// Clearing skipped the lock that `train` and `classify` take. It crashed now and then, and the thread sanitizer reported it on every run.
    /// Without the sanitizer this test rarely notices a race, so run it with: `swift test --sanitize=thread --filter clearingWhileOthersTrainIsSafe`
    @Test func clearingWhileOthersTrainIsSafe() {
        let classifier = Classifier<Int>(samplelimit: 5)
        DispatchQueue.concurrentPerform(iterations: 2_000) { i in
            if i % 10 == 0 {
                classifier.removeAllSamples()
            } else {
                classifier.train(identifier: i % 7, sample: NumberSample(value: Double(i)))
            }
        }
        #expect(classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 0)).count <= 7)
    }

    /// A generator in the same state deals the same folds, so a run can be repeated, whatever order the dictionary lists its classes in.
    /// The two dictionaries are built in opposite orders, with different capacities, so that they list their classes differently.
    @Test func crossValidationCanBeRepeated() {
        func trainingSet(backwards: Bool) -> [String: [NumberSample]] {
            var trainingSet: [String: [NumberSample]] = [:]
            if backwards {
                trainingSet.reserveCapacity(100)
            }
            for c in backwards ? Array((0..<12).reversed()) : Array(0..<12) {
                trainingSet["\(c)"] = (0..<3).map { NumberSample(value: Double(10 * c + $0)) }
            }
            return trainingSet
        }

        func run(_ trainingSet: [String: [NumberSample]], seed: UInt64) -> [String] {
            var generator = SplitMix64(seed: seed)
            var tests: [String] = []
            _ = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 3, from: trainingSet, using: &generator) { sample, _, _, fold in
                tests.append("\(sample.value) in fold \(fold)")
            }
            return tests
        }

        let (forwards, backwards) = (trainingSet(backwards: false), trainingSet(backwards: true))
        #expect(Array(forwards.keys) != Array(backwards.keys), "Both dictionaries list their classes alike, so this run shows nothing")
        #expect(run(forwards, seed: 7) == run(backwards, seed: 7))
        #expect(run(forwards, seed: 7) != run(forwards, seed: 8))
    }

    /// From the main actor, cross-validation in async code compares no sample on the main thread, so the app stays responsive.
    @MainActor @Test func crossValidationInAsyncCodeLeavesTheMainActorFree() async throws {
        let trainingSet = ["low": (0..<4).map { ThreadNotingSample(value: Double($0)) }, "high": (10..<14).map { ThreadNotingSample(value: Double($0)) }]
        let metrics = try await Classifier<String>(samplelimit: 50).kFoldCrossValidateInBackground(k: 2, from: trainingSet)

        #expect(metrics.values.allSatisfy { $0.getMeanRecall() == 1 })
        #expect(ThreadNotingSample.comparisons.value > 0)
        #expect(ThreadNotingSample.comparisonsOnTheMainThread.value == 0)
    }

    /// Cancelling the task stops the cross-validation before the next sample. The first classified sample waits for the cancellation, so the work cannot end before it.
    @Test func crossValidationStopsWhenItsTaskIsCancelled() async {
        let trainingSet = ["low": (0..<50).map { NumberSample(value: Double($0)) }, "high": (100..<150).map { NumberSample(value: Double($0)) }]
        let classified = Counter()
        let (firstClassified, signal) = AsyncStream.makeStream(of: Void.self)

        let job = Task {
            try await Classifier<String>(samplelimit: 50).kFoldCrossValidateInBackground(k: 5, from: trainingSet) { _, _, _, _ in
                classified.increment()
                guard classified.value == 1 else { return }
                signal.yield()
                let deadline = Date(timeIntervalSinceNow: 2)
                while !Task.isCancelled && Date() < deadline { usleep(1_000) }
            }
        }

        var iterator = firstClassified.makeAsyncIterator()
        _ = await iterator.next()
        job.cancel()

        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(classified.value == 1)
    }

    /// Sample 1 is missing and sample 2 is in both folds. The count, the first and the last number are still right.
    /// The system's generator holds nothing, so ThreadSanitizer took every `inout` use of one for the same place in memory,
    /// and reported calls on two threads as a race. Run with `swift test --sanitize=thread` to see the difference.
    @Test func crossValidationWithTheSystemGeneratorRunsOnManyThreads() async throws {
        let classifier = Classifier<String>(samplelimit: 50)
        let trainingSet = ["low": [NumberSample(value: 0), NumberSample(value: 1)], "high": [NumberSample(value: 10), NumberSample(value: 11)]]
        let perfect = Counter()

        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            for _ in 0..<30 where classifier.kFoldCrossValidate(k: 2, from: trainingSet)["low"]?.getMeanRecall() == 1 {
                perfect.increment()
            }
        }
        #expect(perfect.value == 120)

        async let first = classifier.kFoldCrossValidateInBackground(k: 2, from: trainingSet)
        async let second = classifier.kFoldCrossValidateInBackground(k: 2, from: trainingSet)
        let results = try await [first, second]
        #expect(results.allSatisfy { $0["high"]?.getMeanRecall() == 1 })
    }

    /// With more folds than samples, each sample has a fold of its own, numbered from 0, just as with one fold per sample.
    @Test func crossValidationMakesNoMoreFoldsThanSamples() {
        let classifier = Classifier<String>(samplelimit: 50)
        let trainingSet = ["low": [NumberSample(value: 0), NumberSample(value: 1)], "high": [NumberSample(value: 10), NumberSample(value: 11)]]
        var (manyGenerator, exactGenerator) = (SplitMix64(seed: 5), SplitMix64(seed: 5))
        var (manyFolds, exactFolds) = ([Int](), [Int]())

        _ = classifier.kFoldCrossValidate(k: 1000, from: trainingSet, using: &manyGenerator) { manyFolds.append($3) }
        _ = classifier.kFoldCrossValidate(k: 4, from: trainingSet, using: &exactGenerator) { exactFolds.append($3) }

        #expect(manyFolds.sorted() == [0, 1, 2, 3])
        #expect(manyFolds == exactFolds)
        #expect(Classifier<String>.folds(classSizes: [2, 2], k: 1000, using: &manyGenerator).count == 4)
    }

    @Test func foldCheckNoticesAMissingAndADoubledSample() {
        #expect(!Classifier<String>.foldsHoldEverySampleOnce([[0, 2], [2, 3]], sampleCount: 4))
        #expect(Classifier<String>.foldsHoldEverySampleOnce([[0, 2], [1, 3]], sampleCount: 4))
        #expect(Classifier<String>.foldsHoldEverySampleOnce([[], []], sampleCount: 0))
    }

    /// Each class is dealt to the folds in turn, and the turn goes on with the next class.
    @Test(arguments: [1, 2, 3, 4, 5]) func foldsTakeEveryClassInTurn(seed: UInt64) {
        var generator = SplitMix64(seed: seed)
        let sizes = [2, 3, 0, 4, 1, 7]
        let folds = Classifier<String>.folds(classSizes: sizes, k: 3, using: &generator)

        #expect(Classifier<String>.foldsHoldEverySampleOnce(folds, sampleCount: 17))
        #expect(folds.map(\.count).sorted() == [5, 6, 6])

        var first = 0
        for size in sizes {
            let samples = first..<first + size
            let perFold = folds.map { fold in fold.filter(samples.contains).count }
            #expect(perFold.allSatisfy { $0 == size / 3 || $0 == (size + 2) / 3 }, "class with \(size) samples: \(perFold)")
            first += size
        }
    }

    /// Classifier.hs:4 exports the samples, so that an app can save them and train a new classifier with them later.
    /// `Comparable` derives `<=`, `>=` and `>` from `<`, so for a score that is not a number `<=` and `>=` held, unlike for `Double.nan`.
    @Test func scoresCompareLikeTheirValues() {
        let (nan, one, two) = (Score(identifier: "nan", score: .nan), Score(identifier: "one", score: 1), Score(identifier: "two", score: 2))
        for (lhs, rhs) in [(nan, one), (one, nan), (nan, nan)] {
            #expect(!(lhs < rhs) && !(lhs > rhs) && !(lhs == rhs), "\(lhs.score) and \(rhs.score)")
            #expect(!(lhs <= rhs) && !(lhs >= rhs), "\(lhs.score) and \(rhs.score)")
        }
        #expect(one < two && one <= two && two > one && two >= one && one != two)
        #expect(one == Score(identifier: "other", score: 1) && one <= Score(identifier: "other", score: 1))
    }

    /// `String?` and `AnyHashable` are not `Comparable`, so their classes keep the order in which they were trained. The old check looked into the values:
    /// it sorted two strings but not a string and nil, so the order of two classes depended on where a third one was trained.
    @Test func equalScoresOfIdentifiersWithoutAnOrderKeepTheirTrainingOrder() {
        func ranking<ID: Hashable>(_ identifiers: [ID]) -> [ID] {
            let classifier = Classifier<ID>(samplelimit: 5)
            for identifier in identifiers {
                classifier.train(identifier: identifier, sample: NumberSample(value: 1))
            }
            return classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 0)).map(\.identifier)
        }

        #expect(ranking(["b", "a"] as [String?]) == ["b", "a"])
        #expect(ranking(["b", nil, "a"] as [String?]) == ["b", nil, "a"])
        #expect(ranking([2, 1] as [AnyHashable]) == [2, 1])
        #expect(ranking([2, "x", 1] as [AnyHashable]) == [2, "x", 1])
        #expect(ranking(["b", "c", "a"]) == ["a", "b", "c"])
    }

    /// A classifier trained again from `trainedSamples`, in their order, ranks equal scores as the original one does.
    @Test func aClassifierRestoredFromItsSamplesRanksTiesAlike() {
        struct Opaque: Hashable { let value: Int }
        let original = Classifier<Opaque>(samplelimit: 5)
        for value in 0..<12 {
            original.train(identifier: Opaque(value: value), sample: NumberSample(value: 1))
        }

        let restored = Classifier<Opaque>(samplelimit: 5)
        for (identifier, samples) in original.trainedSamples {
            for sample in samples {
                restored.train(identifier: identifier, sample: sample)
            }
        }

        let ranking = { (classifier: Classifier<Opaque>) in
            classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 0)).map(\.identifier.value)
        }
        #expect(ranking(original) == Array(0..<12))
        #expect(ranking(restored) == ranking(original))
    }

    @Test func aClassifierShowsWhatItLearned() {
        let classifier = Classifier<String>(samplelimit: 2)
        for (identifier, value) in [("a", 1.0), ("b", 2), ("a", 3), ("a", 4)] {
            classifier.train(identifier: identifier, sample: NumberSample(value: value))
        }
        #expect(classifier.trainedSamples.map(\.identifier) == ["a", "b"])
        #expect(classifier.trainedSamples.map { $0.samples.map { ($0 as! NumberSample).value } } == [[3, 4], [2]])

        classifier.removeAllSamples()
        #expect(classifier.trainedSamples.isEmpty)
    }

    /// In Swift 6 mode, the classifier of a main-actor object can do its work in another task.
    @MainActor @Test func aClassifierWorksFromAnotherTask() async {
        let recognizer = Recognizer()
        recognizer.classifier.train(identifier: "line", sample: StrokeSample(strokes: [stroke((0, 0), (1, 1))]))
        let ranking = await recognizer.rank(StrokeSample(strokes: [stroke((0, 0), (1, 1))]))
        #expect(ranking.map(\.identifier) == ["line"])
    }

    @Test func crossValidationLeavesTheClassifierAsItWas() {
        let classifier = Classifier<String>(samplelimit: 50)
        classifier.train(identifier: "mine", sample: NumberSample(value: 42))
        _ = classifier.kFoldCrossValidate(k: 2, from: ["other": [NumberSample(value: 0), NumberSample(value: 1), NumberSample(value: 2)]])

        let known = classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 42)).map(\.identifier)
        #expect(known == ["mine"])
    }

    /// Anyone who used the classifier during the cross-validation, here its own callback, found it half trained with the samples of the folds.
    @Test func crossValidationLeavesTheClassifierAloneWhileItRuns() {
        let classifier = Classifier<String>(samplelimit: 50)
        classifier.train(identifier: "mine", sample: NumberSample(value: 42))
        var answers: Set<[String]> = []
        _ = classifier.kFoldCrossValidate(k: 2, from: ["other": [NumberSample(value: 0), NumberSample(value: 1), NumberSample(value: 2)]]) { _, _, _, _ in
            answers.insert(classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 42)).map(\.identifier))
        }
        #expect(answers == [["mine"]])
    }

    /// Thirty classes with two samples each. The chance that a random split separates all pairs is about one in a hundred million.
    @Test func crossValidationSpreadsEveryClassOverTheFolds() {
        let pairs = Dictionary(uniqueKeysWithValues: (0..<30).map { ("\($0)", [NumberSample(value: Double(10 * $0)), NumberSample(value: Double(10 * $0 + 1))]) })
        let metrics = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 2, from: pairs)
        #expect(metrics.values.allSatisfy { $0.getMeanRecall() == 1 })
    }

    /// Swift expects exactly one of the three to be true. Classifier.hs:36-40 compares scores by value for both equality and order.
    @Test func equalScoresAreEqual() {
        let a = Score(identifier: "a", score: 1)
        let b = Score(identifier: "b", score: 1)
        #expect([a < b, a == b, a > b].filter { $0 }.count == 1)
    }

    /// Classifier.hs:71 sorts a map whose keys are in order, so classes with equal scores come in the order of their identifiers.
    @Test func equalScoresComeInTheOrderOfTheirIdentifiers() {
        let classifier = Classifier<String>(samplelimit: 5)
        for identifier in ["c", "a", "b"] {
            classifier.train(identifier: identifier, sample: NumberSample(value: 1))
        }
        #expect(classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 0)).map(\.identifier) == ["a", "b", "c"])
    }

    /// Identifiers without an order keep the order in which their classes were first trained.
    @Test func equalScoresOfUnorderedIdentifiersComeInTrainingOrder() {
        enum Shape: Hashable { case circle, square, triangle }
        let classifier = Classifier<Shape>(samplelimit: 5)
        for identifier in [Shape.square, .triangle, .circle] {
            classifier.train(identifier: identifier, sample: NumberSample(value: 1))
        }
        #expect(classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 0)).map(\.identifier) == [.square, .triangle, .circle])
    }

    /// NaN is neither smaller nor larger than anything, so sorting by it put this perfect match last.
    @Test func aScoreThatIsNotANumberComesLast() {
        let classifier = Classifier<String>(samplelimit: 5)
        for (identifier, value) in [("far", 5), ("broken", Double.nan), ("exact", 0)] {
            classifier.train(identifier: identifier, sample: NumberSample(value: value))
        }
        #expect(classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 0)).map(\.identifier) == ["exact", "far", "broken"])
    }

    /// A distance that is not a number says nothing about the class, so it does not count in its mean.
    @Test func aDistanceThatIsNotANumberDoesNotSpoilItsClass() {
        let classifier = Classifier<String>(samplelimit: 5)
        for (identifier, value) in [("a", 0), ("a", Double.nan), ("b", 1)] {
            classifier.train(identifier: identifier, sample: NumberSample(value: value))
        }
        #expect(classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: 0)).map(\.score) == [0, 1])
    }

    /// 2,000 samples in 1,000 classes. Searching the classes one by one compares identifiers about 1.5 million times.
    @Test func trainingFindsTheClassWithoutLookingAtTheOthers() {
        CountedIdentifier.comparisons.reset()
        let classifier = Classifier<CountedIdentifier>(samplelimit: 5)
        for i in 0..<2_000 {
            classifier.train(identifier: CountedIdentifier(value: i % 1_000), sample: NumberSample(value: Double(i)))
        }
        #expect(CountedIdentifier.comparisons.value < 10_000)
    }

    /// Two threads classify at once, and each distance waits until both are inside one.
    /// The threads are the test's own: `concurrentPerform` runs its iterations one after the other on a busy machine, and the first then waits alone.
    @Test func classifyingDoesNotKeepOtherCallsWaiting() {
        let classifier = Classifier<String>(samplelimit: 5)
        classifier.train(identifier: "a", sample: RendezvousSample())
        RendezvousSample.meeting.reset(expecting: 2)

        let bothDone = DispatchGroup()
        for _ in 0..<2 {
            bothDone.enter()
            Thread.detachNewThread {
                _ = classifier.classify(sampleType: RendezvousSample.self, unknown: RendezvousSample())
                bothDone.leave()
            }
        }
        bothDone.wait()
        #expect(RendezvousSample.meeting.allMet)
    }
}

#if os(macOS) && compiler(>=6.2)
/// The same for calls that used to crash, or to go on where they should stop. Each runs in a process of its own.
@Suite(.enabled(if: childProcessesRunTests)) struct CrashRegressionTests {
    init() { keepCoverageOfTrappedProcesses }

    /// Strokes.hs:171 and 117 turn a dot into the single point (0.5, 0.5).
    /// Coordinates near ±1e308 are finite, but the width of their stroke, or the sums that smooth it, are not. Such strokes used to stop at `refit`.
    @Test func sanitizeCopesWithHugeCoordinates() async {
        await #expect(processExitsWith: .success) {
            let line = [stroke((-1e308, 0), (1e308, 0))].sanitize()
            #expect(line.map(\.count) == [2])
            #expect(zip(line.joined(), stroke((0, 0.5), (1, 0.5))).allSatisfy { $0.euclideanDistance(to: $1) < 1e-15 })
            let bend = [stroke((1e308, 0), (1.5e308, 0), (1.7e308, 1))].sanitize()
            #expect(bend.count == 1)
            #expect(bend.joined().allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })

            // Scaled by a power of two, a stroke keeps its shape exactly. The steps of `sanitize` round differently at another scale, though,
            // so the results are only as close as rounding allows.
            var generator = SplitMix64(seed: 23)
            var differences: [Strokes] = []
            for _ in 0..<500 {
                let small = (0..<Int.random(in: 2...12, using: &generator)).map { _ in
                    CGPoint(x: Double.random(in: -2...2, using: &generator), y: Double.random(in: -2...2, using: &generator))
                }
                for power in [1021, 1022] {
                    let huge = small.map { CGPoint(x: Double(sign: .plus, exponent: power, significand: $0.x), y: Double(sign: .plus, exponent: power, significand: $0.y)) }
                    let (expected, actual) = ([small].sanitize(), [huge].sanitize())
                    if expected.map(\.count) != actual.map(\.count) || !zip(expected.joined(), actual.joined()).allSatisfy({ $0.euclideanDistance(to: $1) < 1e-12 }) {
                        differences.append([small])
                    }
                }
            }
            #expect(differences.isEmpty, "\(differences.count) of 1,000 differ")
        }
    }

    /// After a division by 4, a stroke could still be 6e307 wide, and 1 / 6e307 is a subnormal number with too few digits: the stroke came out
    /// 1.0000000000000002 wide. Every sanitized point must lie in the unit square, whatever finite coordinates the drawing has.
    @Test func sanitizeStaysInsideTheUnitSquare() async {
        await #expect(processExitsWith: .success) {
            let inside = { (strokes: Strokes) in strokes.joined().allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) } }
            let wide = [stroke((1.7976931348623157e308, 0.1), (0, -5e-324), (-2.4057999009640513e-26, -0.2638050215828591),
                               (-1.7976931348623157e308, 0), (-1.1083741432119408e307, -1.201290751767322), (0, 0.7882358770805102))]
            #expect(inside(wide.sanitize()), "\(wide.sanitize())")

            let extremes: [Double] = [.greatestFiniteMagnitude, -.greatestFiniteMagnitude, .greatestFiniteMagnitude / 3, -.greatestFiniteMagnitude / 3,
                                      0x1p1021, 0x1p1021.nextUp, -0x1p1022, 0x1p1022.nextDown, 1e16, 1e16 + 2, .leastNonzeroMagnitude, -0.0, 0, 1]
            var generator = SplitMix64(seed: 29)
            func coordinate() -> Double {
                if Bool.random(using: &generator) {
                    return extremes[Int.random(in: 0..<extremes.count, using: &generator)]
                }
                return Double.random(in: -1...1, using: &generator) * pow(10, Double.random(in: -320...308, using: &generator))
            }

            var outside: [Strokes] = []
            for _ in 0..<5_000 {
                let drawing = [(0..<Int.random(in: 2...8, using: &generator)).map { _ in CGPoint(x: coordinate(), y: coordinate()) }]
                if !inside(drawing.sanitize()) {
                    outside.append(drawing)
                }
            }
            #expect(outside.isEmpty, "\(outside.count) of 5,000 drawings, the first: \(outside.first ?? [])")
        }
    }

    @Test func sanitizeTurnsADotIntoTheCentre() async {
        await #expect(processExitsWith: .success) {
            #expect([stroke((3, 4))].sanitize() == [stroke((0.5, 0.5))])
            #expect([stroke((3, 4), (3, 4), (3, 4))].sanitize() == [stroke((0.5, 0.5))])
        }
    }

    /// Going back and forth nine times puts all ten resampled points on one spot. The port lacks the case for that in Strokes.hs:117.
    @Test func sanitizeCopesWithAFlickeringPoint() async {
        await #expect(processExitsWith: .success) {
            let sanitized = [(0...18).map { CGPoint(x: Double($0 % 2), y: 0) }].sanitize()
            #expect(sanitized.count == 1 && !sanitized[0].isEmpty)
            #expect(sanitized.joined().allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        }
    }

    /// Webserver.hs:47-50 turns away drawings without strokes and strokes without points.
    @Test func sanitizeLeavesOutEmptyStrokes() async {
        await #expect(processExitsWith: .success) {
            let line = stroke((0, 0), (4, 3))
            #expect([Stroke()].sanitize() == [])
            #expect([Stroke(), line, Stroke()].sanitize() == [line].sanitize())
        }
    }


    /// JSON has no NaN or infinity, so the original never sees them. Such a point says nothing about the shape: leave it out.
    @Test func sanitizeLeavesOutPointsWithoutARealPosition() async {
        await #expect(processExitsWith: .success) {
            let clean = stroke((0, 0), (2, 1), (4, 0))
            for bad in [Double.nan, .infinity, -.infinity] {
                let damaged = [clean[0], CGPoint(x: bad, y: 1), clean[1], CGPoint(x: 1, y: bad), clean[2]]
                #expect([damaged].sanitize() == [clean].sanitize())
                #expect([[CGPoint(x: bad, y: bad)], clean].sanitize() == [clean].sanitize())
            }
        }
    }

    @Test func classifyingAnEmptyDrawingFindsNothing() async {
        await #expect(processExitsWith: .success) {
            let classifier = Classifier<String>(samplelimit: 50)
            classifier.train(identifier: "line", sample: StrokeSample(strokes: [stroke((0, 0), (1, 1))]))
            for empty in [Strokes(), [Stroke()], [Stroke(), Stroke()]] {
                #expect(classifier.classify(sampleType: StrokeSample.self, unknown: StrokeSample(strokes: empty)).isEmpty)
            }
        }
    }

    /// Empty samples must not count at all: neither in the average of a class nor as a class of their own.
    @Test func emptyTrainingSamplesAreIgnored() async {
        await #expect(processExitsWith: .success) {
            let classifier = Classifier<String>(samplelimit: 50)
            classifier.train(identifier: "line", sample: StrokeSample(strokes: [stroke((0, 0), (1, 1))]))
            classifier.train(identifier: "line", sample: StrokeSample(strokes: [Stroke()]))
            classifier.train(identifier: "blank", sample: StrokeSample(strokes: []))
            classifier.train(identifier: "other", sample: StrokeSample(strokes: [stroke((0, 1), (1, 0))]))
            let ranking = classifier.classify(sampleType: StrokeSample.self, unknown: StrokeSample(strokes: [stroke((0, 0), (1, 0.9))]))
            #expect(ranking.map(\.identifier) == ["line", "other"])
        }
    }

    /// `classify` compares the samples as its `sampleType`. A stored sample of another type used to crash in the distance, with a message that blamed the wrong parameter.
    @Test func classifyingRefusesASampleOfAnotherType() async {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let classifier = Classifier<String>(samplelimit: 50)
            classifier.train(identifier: "line", sample: StrokeSample(strokes: [stroke((0, 0), (1, 1))]))
            classifier.train(identifier: "number", sample: NumberSample(value: 1))
            _ = classifier.classify(sampleType: StrokeSample.self, unknown: StrokeSample(strokes: [stroke((0, 0), (1, 1))]))
        }
        let standardError = String(decoding: result.map(\.standardErrorContent) ?? [], as: UTF8.self)
        #expect(standardError.contains("holds samples of type NumberSample") && standardError.contains("StrokeSample"))
    }

    /// An unknown sample of another type used to stop in the distance of `sampleType`, with whatever message that has: for `NumberSample`, a failed cast.
    @Test func classifyingRefusesAnUnknownSampleOfAnotherType() async {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let classifier = Classifier<String>(samplelimit: 50)
            classifier.train(identifier: "one", sample: NumberSample(value: 1))
            _ = classifier.classify(sampleType: NumberSample.self, unknown: StrokeSample(strokes: [stroke((0, 0), (1, 1))]))
        }
        let standardError = String(decoding: result.map(\.standardErrorContent) ?? [], as: UTF8.self)
        #expect(standardError.contains("cannot compare an unknown sample of type StrokeSample"), "\(standardError.suffix(300))")
    }

    /// The distance of a class compares its subclasses too. Checking the type in `train` stopped at the second subclass, in cross-validation as well.
    @Test func samplesOfOneClassHierarchyCanBeMixed() async {
        await #expect(processExitsWith: .success) {
            let classifier = Classifier<String>(samplelimit: 5)
            classifier.train(identifier: "low", sample: SubclassSample(value: 0))
            classifier.train(identifier: "low", sample: BaseClassSample(value: 1))
            classifier.train(identifier: "high", sample: OtherSubclassSample(value: 10))
            #expect(classifier.classify(sampleType: BaseClassSample.self, unknown: SubclassSample(value: 2)).map(\.identifier) == ["low", "high"])

            let metrics = Classifier<String>(samplelimit: 5).kFoldCrossValidate(k: 2, from: [
                "low": [BaseClassSample(value: 0), SubclassSample(value: 1), OtherSubclassSample(value: 2), BaseClassSample(value: 3)],
                "high": [SubclassSample(value: 10), BaseClassSample(value: 11), OtherSubclassSample(value: 12), SubclassSample(value: 13)],
            ])
            #expect(metrics.values.allSatisfy { $0.getMeanRecall() == 1 })
        }
    }

    @Test func aWrongSecondParameterIsCalledTheSecond() async {
        let results = [
            await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = StrokeSample.distance(StrokeSample(strokes: [[.zero]]), NumberSample(value: 0))
            },
            await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = StrokeSample.distanceLowerBound(StrokeSample(strokes: [[.zero]]), NumberSample(value: 0))
            },
        ]
        for result in results {
            let standardError = String(decoding: result.map(\.standardErrorContent) ?? [], as: UTF8.self)
            #expect(standardError.contains("second parameter"))
        }
    }

    /// DTW.hs:39 leaves cells outside the window at infinity. A window without a limit allows every path.
    /// A negative window leaves no path at all.
    @Test func constrainedTimeWarpingAcceptsEveryWindow() async {
        await #expect(processExitsWith: .success) {
            #expect(DTW.constrainedDynamicTimeWarping([1, 2, 3, 4], [1], windowSize: 1) { abs($0 - $1) } == .infinity)
            #expect(DTW.constrainedDynamicTimeWarping([1, 2], [1, 2], windowSize: .max) { abs($0 - $1) } == 0)
            #expect(DTW.constrainedDynamicTimeWarping([1, 2], [1, 2], windowSize: .min) { abs($0 - $1) } == .infinity)
            #expect(DTW.constrainedDynamicTimeWarping([1, 2], [1, 2], windowSize: -1) { abs($0 - $1) } == .infinity)
        }
    }

    /// DTW.hs:16-17, 31-32 and 46-47 stop with a message of their own. Two empty series used to overflow the stack.
    @Test func timeWarpingRefusesEmptySeriesWithAMessage() async {
        let message = "Cannot compare empty series"
        let results = [
            await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = DTW.greedyDynamicTimeWarping([Double](), []) { abs($0 - $1) }
            },
            await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = DTW.unconstrainedDynamicTimeWarping([], [1.0]) { abs($0 - $1) }
            },
            await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = DTW.unconstrainedDynamicTimeWarping([1.0], []) { abs($0 - $1) }
            },
            await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = DTW.constrainedDynamicTimeWarping([], [1.0], windowSize: 1) { abs($0 - $1) }
            },
            await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = DTW.constrainedDynamicTimeWarping([1.0], [], windowSize: 1) { abs($0 - $1) }
            },
        ]
        for result in results {
            let standardError = String(decoding: result.map(\.standardErrorContent) ?? [], as: UTF8.self)
            #expect(standardError.contains(message))
        }
    }

    @Test func lowerBoundCopesWithASingleStroke() async {
        await #expect(processExitsWith: .success) {
            let sample = StrokeSample(strokes: [stroke((0, 0), (1, 0), (1, 1), (0, 1))])
            #expect(StrokeSample.distanceLowerBound(sample, sample) == 0)
        }
    }

    /// As many folds as samples test each sample against all others. A debug build used to stop at an assertion.
    @Test func crossValidationAllowsOneFoldPerSample() async {
        await #expect(processExitsWith: .success) {
            let metrics = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 4, from: [
                "low": [NumberSample(value: 0), NumberSample(value: 1)],
                "high": [NumberSample(value: 10), NumberSample(value: 11)],
            ])
            #expect(metrics.values.allSatisfy { $0.getMeanPrecision() == 1 && $0.getMeanRecall() == 1 })
        }
    }

    /// Folds beyond the number of samples stayed empty, but each was made, shuffled and given a classifier: `k: .max` asked for more memory than there is.
    @Test func crossValidationCopesWithAnyNumberOfFolds() async {
        await #expect(processExitsWith: .success) {
            let trainingSet = [
                "low": [NumberSample(value: 0), NumberSample(value: 1)],
                "high": [NumberSample(value: 10), NumberSample(value: 11), NumberSample(value: 12)],
            ]
            var (manyGenerator, exactGenerator) = (SplitMix64(seed: 3), SplitMix64(seed: 3))
            var (manyFolds, exactFolds) = ([Int](), [Int]())

            let many = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: .max, from: trainingSet, using: &manyGenerator) { manyFolds.append($3) }
            let exact = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 5, from: trainingSet, using: &exactGenerator) { exactFolds.append($3) }

            #expect(manyFolds == exactFolds)
            #expect(many.mapValues { [$0.getMeanPrecision(), $0.getMeanRecall()] } == exact.mapValues { [$0.getMeanPrecision(), $0.getMeanRecall()] })
        }
    }

    @Test func crossValidationNeedsAtLeastOneFold() async {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 0, from: ["a": [NumberSample(value: 0), NumberSample(value: 1)]])
        }
        let standardError = String(decoding: result.map(\.standardErrorContent) ?? [], as: UTF8.self)
        #expect(standardError.contains("at least one fold"))
    }

    /// Strokes.hs:91 stops at a rect whose second corner lies before the first in either direction.
    @Test func refitRefusesARectWithANegativeSize() async {
        await #expect(processExitsWith: .failure) {
            _ = stroke((0, 0), (1, 1)).refit(CGRect(x: 0, y: 0, width: -1, height: 1))
        }
        await #expect(processExitsWith: .failure) {
            _ = stroke((0, 0), (1, 1)).refit(CGRect(x: 0, y: 0, width: 1, height: -1))
        }
    }
}
#endif
