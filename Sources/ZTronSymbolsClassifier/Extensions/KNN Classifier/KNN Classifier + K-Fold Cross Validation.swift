import Foundation

public extension Classifier {
    /// Estimates how well each class is recognised, by k-fold cross-validation.
    ///
    /// The samples are dealt to `k` folds in turn, class after class, so that the folds differ in size by one sample at most, and so do the shares of each class in them.
    /// Each fold is then classified by a new classifier with the same `samplelimit`, trained with the samples of all other folds in the order of `trainingSet`:
    /// of a class with more samples than that, it keeps the last ones. This classifier is neither used nor changed.
    ///
    /// The work blocks the calling thread until it is done. In async code, `kFoldCrossValidateInBackground` leaves the caller free and can be cancelled.
    ///
    /// The generator decides which sample goes to which fold. A generator in the same state deals the same folds,
    /// as long as the identifiers are `Comparable`. Otherwise the order of the classes in `trainingSet` plays a part too.
    ///
    /// - Parameters:
    ///   - foldsCount: The number of folds, at least 1. With one fold nothing is left to train with, so every metric is NaN.
    ///     With as many folds as samples, or more, each sample has a fold of its own (leave-one-out), numbered from 0.
    ///   - trainingSet: The samples of each class, in the form `classify` expects them. Drawings go through `sanitize()` first.
    ///   - generator: The source of randomness for the folds.
    ///   - action: Called for each classified sample with the sample, its real class, the predicted class and the index of its fold.
    /// - Returns: For each class, the mean precision and the mean recall over the folds in which they are defined, or NaN if no fold defines them.
    final func kFoldCrossValidate<T: Sample>(
        k foldsCount: Int,
        from trainingSet: [ID: [T]],
        using generator: inout some RandomNumberGenerator,
        _ action: ((T, ID, ID, Int) -> Void)? = nil
    ) -> [ID: KNNClassifierMetrics] {
        let (classes, samples, folds) = Self.deal(trainingSet, k: foldsCount, using: &generator)
        return self.evaluate(classes: classes, samples: samples, folds: folds, action: action, isCancelled: { false })!
    }

    /// `kFoldCrossValidate(k:from:using:_:)` with the system's random number generator, so every run deals other folds and can give other numbers.
    final func kFoldCrossValidate<T: Sample>(
        k foldsCount: Int,
        from trainingSet: [ID: [T]],
        _ action: ((T, ID, ID, Int) -> Void)? = nil
    ) -> [ID: KNNClassifierMetrics] {
        var generator = SystemGenerator()
        return self.kFoldCrossValidate(k: foldsCount, from: trainingSet, using: &generator, action)
    }


    final class ContingencyMatrix {
        private var correctlyClassifiedAsId: [ID: Int] = [:]
        private var misclassifiedAsId: [ID: Int] = [:]
        private var misclassifiedAsNonId: [ID: Int] = [:]

        public init() {  }

        public final func incrementCorrectlyClassified(`for` id: ID) {
            self.correctlyClassifiedAsId[id, default: 0] += 1
        }

        /// It was another class and was predicted to be `id`.
        public final func incrementIncorrectlyClassifiedAsId(`for` id: ID) {
            self.misclassifiedAsId[id, default: 0] += 1
        }

        /// It was `id` and was predicted to be another class.
        public final func incrementIncorrectlyClassifiedAsNonId(`for` id: ID) {
            self.misclassifiedAsNonId[id, default: 0] += 1
        }


        /// The tests correctly classified as `id`, divided by all tests classified as `id`.
        ///
        /// This metric represents the reliability of the classifier when it predicts the class `id`, but can be artificially raised by predicting `id` conservatively.
        /// - Note: The returned value is in `[0, 1]`, or NaN if no test was classified as `id`.
        public final func getPrecision(`for` id: ID) -> Double {
            let truePositives = self.correctlyClassifiedAsId[id] ?? 0
            let falsePositives = self.misclassifiedAsId[id] ?? 0

            let denominator = truePositives + falsePositives
            if denominator <= 0 {
                return .nan
            }

            return Double(truePositives) / Double(denominator)
        }


        /// The tests correctly classified as `id`, divided by all tests of class `id`: those classified as `id` and those classified as another class.
        ///
        /// This metric represents the reliability of the classifier in identifying all tests of class `id`, but can be artificially raised by predicting `id` liberally.
        /// - Note: The returned value is in `[0, 1]`, or NaN if no test of class `id` was classified.
        public final func getRecall(`for` id: ID) -> Double {
            let truePositives = self.correctlyClassifiedAsId[id] ?? 0
            let falseNegatives = self.misclassifiedAsNonId[id] ?? 0

            let denominator = truePositives + falseNegatives
            if denominator <= 0 {
                return .nan
            }

            return Double(truePositives) / Double(denominator)
        }
    }


    struct KNNClassifierMetrics: Sendable {
        private let meanPrecision: Double
        private let meanRecall: Double

        public init(meanPrecision: Double, meanRecall: Double) {
            self.meanPrecision = meanPrecision
            self.meanRecall = meanRecall
        }

        public func getMeanPrecision() -> Double {
            return self.meanPrecision
        }

        public func getMeanRecall() -> Double {
            return self.meanRecall
        }
    }
}


public extension Classifier where ID: Sendable {
    /// `kFoldCrossValidate(k:from:using:_:)` for async code. The work runs in a task of its own, away from the caller's actor,
    /// and cancelling the calling task stops it before the next sample with `CancellationError`.
    final func kFoldCrossValidateInBackground<T: Sample>(
        k foldsCount: Int,
        from trainingSet: [ID: [T]],
        using generator: inout some RandomNumberGenerator,
        _ action: (@Sendable (T, ID, ID, Int) -> Void)? = nil
    ) async throws -> [ID: KNNClassifierMetrics] {
        try Task.checkCancellation()
        let (classes, samples, folds) = Self.deal(trainingSet, k: foldsCount, using: &generator)

        let work = Task.detached(priority: Task.currentPriority) {
            guard let metrics = self.evaluate(classes: classes, samples: samples, folds: folds, action: action, isCancelled: { Task.isCancelled }) else {
                throw CancellationError()
            }
            return metrics
        }

        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// `kFoldCrossValidateInBackground(k:from:using:_:)` with the system's random number generator, so every run deals other folds and can give other numbers.
    final func kFoldCrossValidateInBackground<T: Sample>(
        k foldsCount: Int,
        from trainingSet: [ID: [T]],
        _ action: (@Sendable (T, ID, ID, Int) -> Void)? = nil
    ) async throws -> [ID: KNNClassifierMetrics] {
        var generator = SystemGenerator()
        return try await self.kFoldCrossValidateInBackground(k: foldsCount, from: trainingSet, using: &generator, action)
    }
}


/// The system's random number generator, in a variable that takes up memory. `SystemRandomNumberGenerator` stores nothing, so a variable of it
/// has no address of its own, and ThreadSanitizer took two of them, passed `inout` on two threads at once, for a race.
struct SystemGenerator: RandomNumberGenerator {
    private var draws: UInt64 = 0

    mutating func next() -> UInt64 {
        draws &+= 1
        return UInt64.random(in: .min ... .max)
    }
}


internal extension Classifier {
    /// Deals the samples to `k` folds: class after class, each class in an order of the generator's choice, to the folds in turn.
    /// The turn goes on from one class to the next, so the folds differ in size by one sample at most.
    ///
    /// - Parameter classSizes: How many samples each class has. The samples are numbered class after class, starting at 0.
    /// - Returns: The numbers of the samples in each fold. There are no more folds than samples: more would stay empty.
    static func folds(classSizes: [Int], k foldsCount: Int, using generator: inout some RandomNumberGenerator) -> [[Int]] {
        guard foldsCount > 0 else { fatalError("Cross-validation needs at least one fold, not \(foldsCount).") }
        let usedFolds = min(foldsCount, classSizes.reduce(0, +))
        let turn = Array(0..<usedFolds).shuffled(using: &generator)
        var folds = [[Int]](repeating: [], count: usedFolds)
        var dealt = 0

        for size in classSizes {
            for sample in Array(dealt..<dealt + size).shuffled(using: &generator) {
                folds[turn[dealt % usedFolds]].append(sample)
                dealt += 1
            }
        }

        return folds
    }

    /// Whether the folds hold every one of `sampleCount` samples exactly once.
    static func foldsHoldEverySampleOnce(_ folds: [[Int]], sampleCount: Int) -> Bool {
        return folds.flatMap { $0 }.sorted() == Array(0..<sampleCount)
    }
}


private extension Classifier {
    /// The classes, the samples of all classes in one list, class after class, and the folds dealt from that list.
    static func deal<T: Sample>(
        _ trainingSet: [ID: [T]],
        k foldsCount: Int,
        using generator: inout some RandomNumberGenerator
    ) -> (classes: [ID], samples: [(sample: T, label: ID)], folds: [[Int]]) {
        guard foldsCount > 0 else { fatalError("Cross-validation needs at least one fold, not \(foldsCount).") }

        // In the order of their identifiers, if these have one, so that a generator in a given state always deals the same folds.
        let classes = trainingSet.keys.sorted { Self.identifier($0, precedes: $1) }
        let samples = classes.flatMap { label in trainingSet[label]!.map { (sample: $0, label: label) } }
        let folds = Self.folds(classSizes: classes.map { trainingSet[$0]!.count }, k: foldsCount, using: &generator)
        assert(Self.foldsHoldEverySampleOnce(folds, sampleCount: samples.count))

        return (classes, samples, folds)
    }

    /// Classifies each fold with a new classifier that learned the samples of all other folds.
    /// Returns nil if `isCancelled` says so before the work is done.
    final func evaluate<T: Sample>(
        classes: [ID],
        samples: [(sample: T, label: ID)],
        folds: [[Int]],
        action: ((T, ID, ID, Int) -> Void)?,
        isCancelled: () -> Bool
    ) -> [ID: KNNClassifierMetrics]? {
        var precisions: [ID: [Double]] = [:]
        var recalls: [ID: [Double]] = [:]

        for (i, fold) in folds.enumerated() {
            let tested = Set(fold)
            let classifier = Classifier(samplelimit: self.samplelimit)
            for (index, (sample, label)) in samples.enumerated() where !tested.contains(index) {
                classifier.train(identifier: label, sample: sample)
            }

            let contingency = ContingencyMatrix()
            for index in fold {
                if isCancelled() {
                    return nil
                }

                let (sample, realLabel) = samples[index]
                guard let predictedLabel = classifier.classify(sampleType: T.self, unknown: sample).first?.identifier else { continue }

                if predictedLabel == realLabel {
                    contingency.incrementCorrectlyClassified(for: realLabel)
                } else {
                    contingency.incrementIncorrectlyClassifiedAsId(for: predictedLabel)
                    contingency.incrementIncorrectlyClassifiedAsNonId(for: realLabel)
                }

                action?(sample, realLabel, predictedLabel, i)
            }

            for label in classes {
                let precision = contingency.getPrecision(for: label)
                if precision.isFinite {
                    precisions[label, default: []].append(precision)
                }

                let recall = contingency.getRecall(for: label)
                if recall.isFinite {
                    recalls[label, default: []].append(recall)
                }
            }
        }

        return Dictionary(uniqueKeysWithValues: classes.map { label in
            (label, KNNClassifierMetrics(meanPrecision: Self.mean(precisions[label]), meanRecall: Self.mean(recalls[label])))
        })
    }

    /// The mean of the values, or NaN if there are none.
    static func mean(_ values: [Double]?) -> Double {
        guard let values, !values.isEmpty else { return .nan }
        return values.reduce(0, +) / Double(values.count)
    }
}
