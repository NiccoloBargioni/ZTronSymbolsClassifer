import XCTest
@testable import ZTronSymbolsClassifier

/// A sample whose distance changes its sign when the arguments are swapped.
private struct SignedSample: Sample {
    let value: Double
    static func distance(_ a: any Sample, _ b: any Sample) -> Double { (a as! SignedSample).value - (b as! SignedSample).value }
    static func distanceLowerBound(_ a: any Sample, _ b: any Sample) -> Double { 0 }
}

final class ClassifierTests: XCTestCase {
    private func classifier(limit: Int = 50, _ samples: [(String, Double)]) -> Classifier<String> {
        let classifier = Classifier<String>(samplelimit: limit)
        for (identifier, value) in samples {
            classifier.train(identifier: identifier, sample: NumberSample(value: value))
        }
        return classifier
    }

    private func classify(_ value: Double, with classifier: Classifier<String>) -> [Score<String>] {
        return classifier.classify(sampleType: NumberSample.self, unknown: NumberSample(value: value))
    }

    func test_untrained_classifier_has_no_answer() {
        XCTAssertTrue(classify(1, with: classifier([])).isEmpty)
    }

    func test_nearest_class_comes_first() {
        let result = classify(1, with: classifier([("far", 100), ("near", 0), ("middle", 10)]))

        XCTAssertEqual(result.map(\.identifier), ["near", "middle", "far"])
        XCTAssertEqual(result.map(\.score), [1, 9, 99])
    }

    func test_score_is_the_mean_of_the_two_nearest_samples() {
        let result = classify(1, with: classifier([("a", 100), ("a", 4), ("a", 0)]))
        XCTAssertEqual(result.map(\.score), [2])
    }

    /// Classifier.hs:73 measures from the drawing to the stored sample.
    func test_the_drawing_is_the_first_argument_of_the_distance() {
        let classifier = Classifier<String>(samplelimit: 50)
        classifier.train(identifier: "a", sample: SignedSample(value: 3))
        XCTAssertEqual(classifier.classify(sampleType: SignedSample.self, unknown: SignedSample(value: 5)).map(\.score), [2])
    }

    /// Classifier.hs:57 drops the oldest sample once a class is full.
    func test_oldest_sample_makes_room_for_a_new_one() {
        let full = classifier(limit: 2, [("a", 0), ("a", 10), ("a", 20)])
        XCTAssertEqual(classify(0, with: full).map(\.score), [15])
    }

    func test_limit_applies_to_each_class() {
        let full = classifier(limit: 1, [("a", 0), ("b", 5), ("a", 1)])
        XCTAssertEqual(classify(0, with: full).map(\.score), [1, 5])
    }

    func test_clearing_forgets_every_class() {
        let trained = classifier([("a", 0), ("b", 5)])
        trained.removeAllSamples()
        XCTAssertTrue(classify(0, with: trained).isEmpty)
    }

    func test_training_from_several_threads_loses_nothing() {
        let shared = classifier([])
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            shared.train(identifier: "\(i)", sample: NumberSample(value: Double(i)))
        }
        XCTAssertEqual(classify(0, with: shared).map(\.score), (0..<200).map(Double.init))
    }

    func test_scores_sort_by_score_first() {
        XCTAssertLessThan(Score(identifier: "z", score: 1), Score(identifier: "a", score: 2))
        XCTAssertFalse(Score(identifier: "a", score: 1) < Score(identifier: "a", score: 1))
    }
}
