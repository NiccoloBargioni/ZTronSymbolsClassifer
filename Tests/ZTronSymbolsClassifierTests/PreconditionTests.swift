// Exit tests run in a child process and need Swift 6.2. The check for a sanitizer below asks the dynamic linker of macOS, so this file is for macOS only.
#if os(macOS) && compiler(>=6.2)
import Foundation
import CoreGraphics
import Testing
@testable import ZTronSymbolsClassifier

/// A child process dies on its trap before it can write its coverage, unless `%c` makes it write continuously.
/// Child processes inherit this environment, and `swift test` merges every .profraw file in the folder.
let keepCoverageOfTrappedProcesses: Void = {
    guard let profile = ProcessInfo.processInfo.environment["LLVM_PROFILE_FILE"], !profile.contains("%c") else { return }
    let folder = URL(fileURLWithPath: profile).deletingLastPathComponent().path
    setenv("LLVM_PROFILE_FILE", "\(folder)/ExitTests-%p%c.profraw", 1)
}()

/// With a sanitizer switched on, a child process stops before it reaches any test code. The exit tests are skipped then.
let childProcessesRunTests = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__sanitizer_print_stack_trace") == nil

/// Calls that end the process, each at a check with a message of its own.
@Suite(.enabled(if: childProcessesRunTests)) struct PreconditionTests {
    init() { keepCoverageOfTrappedProcesses }

    /// Points 2e308 apart have finite coordinates, but the distance between them is infinite. The walk used to append NaN points forever.
    @Test func redistributeRefusesPointsTooFarApartToMeasure() async {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            alarm(1) // A walk that never ends is stopped after a second, without the message.
            _ = [CGPoint(x: -1e308, y: 0), CGPoint(x: 1e308, y: 0)].redistribute(step: 1)
        }
        let standardError = String(decoding: result.map(\.standardErrorContent) ?? [], as: UTF8.self)
        #expect(standardError.contains("too far apart"))
    }

    @Test func greedyTimeWarpingNeedsTwoSeries() async {
        await #expect(processExitsWith: .failure) {
            _ = DTW.greedyDynamicTimeWarping([], [1.0]) { abs($0 - $1) }
        }
        await #expect(processExitsWith: .failure) {
            _ = DTW.greedyDynamicTimeWarping([1.0], []) { abs($0 - $1) }
        }
    }

    @Test func emptyStrokeHasNoBoundingBox() async {
        await #expect(processExitsWith: .failure) {
            _ = Stroke().boundingBox()
        }
    }

    @Test func refitNeedsARealRect() async {
        await #expect(processExitsWith: .failure) {
            _ = [CGPoint.zero].refit(CGRect(x: Double.nan, y: 0, width: 1, height: 1))
        }
    }

    /// Strokes.hs:153 refuses a step that is not positive. A point without a real position would never be passed.
    /// The messages must reach a release build too, where `precondition` stops without one.
    @Test func redistributeNeedsAPositiveStepAndRealPoints() async {
        let zero = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = stroke((0, 0), (1, 0)).redistribute(step: 0)
        }
        let negative = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = stroke((0, 0), (1, 0)).redistribute(step: -1)
        }
        let notANumber = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = stroke((0, 0), (1, 0)).redistribute(step: .nan)
        }
        let unrealPoint = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = stroke((0, 0), (Double.nan, 0)).redistribute(step: 1)
        }
        for result in [zero, negative, notANumber] {
            #expect(String(decoding: result.map(\.standardErrorContent) ?? [], as: UTF8.self).contains("Cannot redistribute with the step"))
        }
        #expect(String(decoding: unrealPoint.map(\.standardErrorContent) ?? [], as: UTF8.self).contains("no real position"))
    }

    /// `deal` checks the number of folds first, so only a direct call reaches the same check in `folds`.
    @Test func foldsNeedAtLeastOneFold() async {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var generator = SplitMix64(seed: 1)
            _ = Classifier<String>.folds(classSizes: [2], k: 0, using: &generator)
        }
        #expect(String(decoding: result.map(\.standardErrorContent) ?? [], as: UTF8.self).contains("at least one fold"))
    }

    @Test func emptyListHasNoMinPoint() async {
        await #expect(processExitsWith: .failure) {
            _ = [CGPoint]().minPoint()
        }
    }

    @Test func distanceToAnEmptyHullIsUndefined() async {
        await #expect(processExitsWith: .failure) {
            _ = CGPoint.pointHullDistance(.zero, theHull: [])
        }
    }

    @Test func strokeSamplesOnlyCompareWithStrokeSamples() async {
        await #expect(processExitsWith: .failure) {
            _ = StrokeSample.distance(NumberSample(value: 0), StrokeSample(strokes: [[.zero]]))
        }
        await #expect(processExitsWith: .failure) {
            _ = StrokeSample.distance(StrokeSample(strokes: [[.zero]]), NumberSample(value: 0))
        }
        await #expect(processExitsWith: .failure) {
            _ = StrokeSample.distanceLowerBound(NumberSample(value: 0), StrokeSample(strokes: [[.zero]]))
        }
        await #expect(processExitsWith: .failure) {
            _ = StrokeSample.distanceLowerBound(StrokeSample(strokes: [[.zero]]), NumberSample(value: 0))
        }
    }
}
#endif
