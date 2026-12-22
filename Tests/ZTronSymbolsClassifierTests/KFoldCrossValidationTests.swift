import XCTest
@testable import ZTronSymbolsClassifier

/// Counts how often samples are compared.
private struct CountingSample: Sample {
    nonisolated(unsafe) static var comparisons = 0
    static func distance(_ a: any Sample, _ b: any Sample) -> Double { comparisons += 1; return 0 }
    static func distanceLowerBound(_ a: any Sample, _ b: any Sample) -> Double { 0 }
}

/// Samples are assigned to folds at random, so every expectation here holds for any assignment.
final class KFoldCrossValidationTests: XCTestCase {
    private typealias Confusion = Classifier<String>.ContingencyMatrix

    private func numbers(_ values: Double...) -> [NumberSample] {
        return values.map(NumberSample.init)
    }

    // MARK: - contingency matrix

    func test_precision_and_recall_count_the_right_mistakes() {
        let confusion = Confusion()
        for _ in 0..<3 { confusion.incrementCorrectlyClassified(for: "a") }
        for _ in 0..<2 { confusion.incrementIncorrectlyClassifiedAsId(for: "a") }
        for _ in 0..<5 { confusion.incrementIncorrectlyClassifiedAsNonId(for: "a") }

        XCTAssertEqual(confusion.getPrecision(for: "a"), 3.0 / 5.0)
        XCTAssertEqual(confusion.getRecall(for: "a"), 3.0 / 8.0)
    }

    func test_precision_and_recall_without_a_single_hit_are_zero() {
        let confusion = Confusion()
        confusion.incrementIncorrectlyClassifiedAsId(for: "a")
        confusion.incrementIncorrectlyClassifiedAsNonId(for: "a")

        XCTAssertEqual(confusion.getPrecision(for: "a"), 0)
        XCTAssertEqual(confusion.getRecall(for: "a"), 0)
    }

    func test_precision_and_recall_without_data_are_not_a_number() {
        XCTAssertTrue(Confusion().getPrecision(for: "a").isNaN)
        XCTAssertTrue(Confusion().getRecall(for: "a").isNaN)
    }

    // MARK: - cross validation

    func test_well_separated_classes_get_perfect_metrics() {
        let metrics = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 4, from: [
            "low": numbers(0, 1, 2, 3, 4, 5),
            "high": numbers(100, 101, 102, 103, 104, 105),
        ])

        XCTAssertEqual(Set(metrics.keys), ["low", "high"])
        for metric in metrics.values {
            XCTAssertEqual(metric.getMeanPrecision(), 1)
            XCTAssertEqual(metric.getMeanRecall(), 1)
        }
    }

    func test_every_sample_is_tested_once_in_folds_of_almost_equal_size() {
        var tested: [(value: Double, real: String, predicted: String, fold: Int)] = []
        _ = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 4, from: [
            "low": numbers(0, 1, 2, 3, 4, 5, 6),
            "high": numbers(100, 101, 102, 103, 104, 105, 106),
        ]) { sample, real, predicted, fold in
            tested.append((sample.value, real, predicted, fold))
        }

        XCTAssertEqual(tested.map(\.value).sorted(), [0, 1, 2, 3, 4, 5, 6, 100, 101, 102, 103, 104, 105, 106])
        XCTAssertTrue(tested.allSatisfy { $0.real == ($0.value < 50 ? "low" : "high") && $0.predicted == $0.real })

        let foldSizes = Dictionary(grouping: tested, by: \.fold).mapValues(\.count)
        XCTAssertEqual(foldSizes.keys.sorted(), [0, 1, 2, 3])
        XCTAssertEqual(foldSizes.values.sorted(), [3, 3, 4, 4])
    }

    /// The lone "rare" sample is always tested without another "rare" sample to learn from, so it is taken for "common".
    /// Its fold holds two "common" samples: precision 2/3 there and 1 in the other fold.
    func test_metrics_average_over_the_folds_that_define_them() throws {
        var predictions: [String: Set<String>] = [:]
        let metrics = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 2, from: [
            "common": numbers(0, 0, 0, 0, 0),
            "rare": numbers(0.01),
        ]) { _, real, predicted, _ in predictions[real, default: []].insert(predicted) }
        let common = try XCTUnwrap(metrics["common"])
        let rare = try XCTUnwrap(metrics["rare"])

        XCTAssertEqual(predictions, ["common": ["common"], "rare": ["common"]])
        XCTAssertEqual(common.getMeanPrecision(), 5.0 / 6.0, accuracy: 1e-12)
        XCTAssertEqual(common.getMeanRecall(), 1)
        XCTAssertTrue(rare.getMeanPrecision().isNaN)
        XCTAssertEqual(rare.getMeanRecall(), 0)
    }

    /// Each class has one sample, so there is never another one to recognise it by. Remembering an earlier fold would show up here.
    /// A class can only be predicted, always wrongly, in the one fold that trained with it.
    func test_folds_learn_nothing_from_each_other() {
        let loners = Dictionary(uniqueKeysWithValues: (0..<6).map { ("\($0)", numbers(Double($0))) })
        let metrics = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 2, from: loners).values

        XCTAssertEqual(metrics.map { $0.getMeanRecall() }, [0, 0, 0, 0, 0, 0])
        XCTAssertTrue(metrics.allSatisfy { $0.getMeanPrecision() == 0 || $0.getMeanPrecision().isNaN })
        XCTAssertTrue(metrics.contains { $0.getMeanPrecision() == 0 })
    }

    /// With room for one sample per class, each of the 20 samples is compared with one "a" and one "b" at most.
    func test_folds_respect_the_sample_limit() {
        CountingSample.comparisons = 0
        let ten = Array(repeating: CountingSample(), count: 10)
        _ = Classifier<String>(samplelimit: 1).kFoldCrossValidate(k: 2, from: ["a": ten, "b": ten])
        XCTAssertLessThanOrEqual(CountingSample.comparisons, 40)
    }

    func test_nothing_to_test_gives_undefined_metrics() throws {
        let classifier = Classifier<String>(samplelimit: 50)
        let metrics = classifier.kFoldCrossValidate(k: 3, from: ["a": [NumberSample]()])

        XCTAssertTrue(try XCTUnwrap(metrics["a"]).getMeanPrecision().isNaN)
        XCTAssertTrue(try XCTUnwrap(metrics["a"]).getMeanRecall().isNaN)
        XCTAssertTrue(classifier.kFoldCrossValidate(k: 3, from: [String: [NumberSample]]()).isEmpty)

        let withEmptyClass = classifier.kFoldCrossValidate(k: 2, from: ["a": numbers(0, 1, 2), "b": []])
        XCTAssertTrue(try XCTUnwrap(withEmptyClass["b"]).getMeanRecall().isNaN)
    }

    /// One fold means that everything is tested and nothing is left to train with.
    func test_a_single_fold_makes_no_predictions() throws {
        let metrics = Classifier<String>(samplelimit: 50).kFoldCrossValidate(k: 1, from: ["a": numbers(0, 1)]) { _, _, _, _ in
            XCTFail("there is no training data to predict from")
        }

        XCTAssertTrue(try XCTUnwrap(metrics["a"]).getMeanPrecision().isNaN)
        XCTAssertTrue(try XCTUnwrap(metrics["a"]).getMeanRecall().isNaN)
    }
}
