import SwiftUI

public extension Classifier {
    private final func flattenSamples<T: Sample>(
        _ samples: [ID: [T]]
    ) -> [SampleWithLabel<ID>] {
        var planarListOfSamples = [SampleWithLabel<ID>].init()
        for identifier in samples.keys {
            if let listOfExamplesForIdentifier = samples[identifier] {
                planarListOfSamples.append(contentsOf: listOfExamplesForIdentifier.map({ example in
                    return .init(sample: example, label: identifier)
                }))
            }
        }
        
        return planarListOfSamples
    }
    
    
    private final func distributeSamplesInFolds<T: Sample>(
        _ samples: [ID: [T]],
        k numberOfFolds: Int
    ) -> [Set<Int>] {
        let planarListOfSamples = self.flattenSamples(samples)
        assert(numberOfFolds < planarListOfSamples.count)
        
        let numberOfLeftOutSamples = planarListOfSamples.count % numberOfFolds
        
        var allFolds: [Set<Int>] = [Set<Int>].init(repeating: [], count: numberOfFolds)
        for i in 0..<numberOfFolds {
            allFolds[i] = Set<Int>.init()
        }
        
        var planarListOfIndicesForExamples: [Int] = Array(0..<planarListOfSamples.count)
        planarListOfIndicesForExamples.shuffle()
        
        
        var shuffledFoldsIndices = Array(0..<numberOfFolds)
        shuffledFoldsIndices.shuffle()
        
        for i in 0..<numberOfLeftOutSamples {
            let firstRemainingSample = planarListOfIndicesForExamples.removeFirst()
            allFolds[shuffledFoldsIndices[i % numberOfFolds]].insert(firstRemainingSample)
        }
        
        assert(planarListOfIndicesForExamples.count % numberOfFolds == 0)
        assert(planarListOfIndicesForExamples.count == self.countSamplesInDictionary(samples) - numberOfLeftOutSamples)
        
        // MARK: DISTRIBUTING EXAMPLES EVENLY IN THE K FOLDS
        planarListOfIndicesForExamples.shuffle()
        for i in 0..<planarListOfIndicesForExamples.count {
            allFolds[i % numberOfFolds].insert(planarListOfIndicesForExamples[i])
        }
        
        return allFolds
    }
    
    /// Tests if every sample is represented in the folds grouping
    @discardableResult private final func testSamplesDistributionInFolds(
        listOfFolds: [Set<Int>],
        numberOfSamples: Int
    ) -> Bool {
        guard numberOfSamples > 0 else { return true }
        
        var allIndices: [Int] = .init()
        
        for fold in listOfFolds {
            fold.forEach { indexOfExample in
                allIndices.append(indexOfExample)
            }
        }
        
        allIndices.sort()
        
        assert(allIndices.count == numberOfSamples)
        return allIndices[0] == 0 && allIndices[allIndices.count - 1] == allIndices.count - 1
    }

    
    /// If (numberOfSamples mod k) != 0, the remaining floor(numberOfSamples mod k) values will be distributed in the other folds,
    /// therefore the number of folds is always floor(numberOfSamples/k)
    final func kFoldCrossValidate<T: Sample>(
        k foldsCount: Int,
        from trainingSet: [ID: [T]]
    ) -> [ID: KNNClassifierMetrics] {
        assert(foldsCount > 0)
        let numberOfSamples = self.countSamplesInDictionary(trainingSet)
        
        // MARK: - DISTRIBUTING EXTRA SAMPLES
        guard numberOfSamples > 0 else {
            var metrics: [ID: KNNClassifierMetrics] = [:]
            for `class` in trainingSet.keys {
                metrics[`class`] = .init(meanPrecision: .nan, meanRecall: .nan)
            }
            
            return metrics
        }
        
        let allFolds = self.distributeSamplesInFolds(trainingSet, k: foldsCount)
        let flattenedSamples = self.flattenSamples(trainingSet)
        
        var sumOfPrecisions: [ID: Double] = [:]
        var sumOfRecalls: [ID: Double] = [:]
        
        var countOfFinitePrecisions: [ID: Int] = [:]
        var countOfFiniteRecalls: [ID: Int] = [:]
        
        #if DEBUG
        // Assert that every sample is repreesented
        assert(self.testSamplesDistributionInFolds(
            listOfFolds: allFolds,
            numberOfSamples: flattenedSamples.count
        ))
        #endif
        
        // Each iteration `i` uses the fold `i` to test the set and all the remaining `n-k` examples to train
        for i in 0..<foldsCount {
            self.clearAllEntries()
            
            // MARK: - TRAIN THE SET WITH ALL THAT DOESN'T BELONGS TO FOLD i
            for j in 0..<flattenedSamples.count {
                if !allFolds[i].contains(j) {
                    let exampleMetadata = flattenedSamples[j]
                    self.train(identifier: exampleMetadata.getLabel(), sample: exampleMetadata.getSample())
                }
            }
            
            let contingencyForI = ContingencyMatrix()
            // MARK: - TEST SET WITH ALL THAT BELONGS TO FOLD i
            for j in allFolds[i] {
                let matchingExampleMetadata = flattenedSamples[j]
                let result = self.classify(sampleType: T.self, unknown: matchingExampleMetadata.getSample())
                
                if let bestPrediction = result.first {
                    let predictedLabel = bestPrediction.identifier
                    let realLabel = matchingExampleMetadata.getLabel()

                    if predictedLabel == realLabel {
                        contingencyForI.incrementCorrectlyClassified(for: realLabel)
                    } else {
                        contingencyForI.incrementIncorrectlyClassifiedAsId(for: predictedLabel)
                        contingencyForI.incrementIncorrectlyClassifiedAsNonId(for: realLabel)
                    }
                }
            }
            
            // MARK: - UPDATE THE SUMS OF PRECISIONS AND RECALLS FOR EACH CLASS
            for `class` in trainingSet.keys {
                if sumOfPrecisions[`class`] == nil {
                    sumOfPrecisions[`class`] = 0
                }
                
                if contingencyForI.getPrecision(for: `class`).isFinite {
                    sumOfPrecisions[`class`]? += contingencyForI.getPrecision(for: `class`)
                    
                    if countOfFinitePrecisions[`class`] == nil {
                        countOfFinitePrecisions[`class`] = 0
                    }
                    
                    countOfFinitePrecisions[`class`]? += 1
                }
                
                if sumOfRecalls[`class`] == nil {
                    sumOfRecalls[`class`] = 0
                }
                
                if contingencyForI.getRecall(for: `class`).isFinite {
                    sumOfRecalls[`class`]? += contingencyForI.getRecall(for: `class`)
                    
                    if countOfFiniteRecalls[`class`] == nil {
                        countOfFiniteRecalls[`class`] = 0
                    }
                    
                    countOfFiniteRecalls[`class`]? += 1
                }
            }
        }
        
        // MARK: - UPDATE THE COMPUTED METRICS
        var metrics: [ID: KNNClassifierMetrics] = [:]
        for `class` in trainingSet.keys {
            var meanPrecision: Double = .nan
            var meanRecall: Double = .nan
            
            if let sumOfPrecisionsForClass = sumOfPrecisions[`class`] {
                if let countOfFinitePrecisions = countOfFinitePrecisions[`class`] {
                    if countOfFinitePrecisions > 0 {
                        meanPrecision = sumOfPrecisionsForClass / Double(countOfFinitePrecisions)
                    }
                }
            }
            
            if let sumOfRecallsForClass = sumOfRecalls[`class`] {
                if let countOfFiniteRecalls = countOfFiniteRecalls[`class`] {
                    if countOfFiniteRecalls > 0 {
                        meanRecall = sumOfRecallsForClass / Double(countOfFiniteRecalls)
                    }
                }
            }
            
            metrics[`class`] = .init(meanPrecision: meanPrecision, meanRecall: meanRecall)
        }
        
        return metrics
    }
    
    
    final class ContingencyMatrix {
        private var correctlyClassifiedAsId: [ID: Int] = [:]
        private var misclassifiedAsId: [ID: Int] = [:]
        private var misclassifiedAsNonId: [ID: Int] = [:]
        
        public init() {  }
        
        public final func incrementCorrectlyClassified(`for` id: ID) {
            if self.correctlyClassifiedAsId[id] == nil {
                self.correctlyClassifiedAsId[id] = 1
            } else {
                self.correctlyClassifiedAsId[id]?+=1
            }
        }
        
        public final func incrementIncorrectlyClassifiedAsId(`for` id: ID) {
            if self.misclassifiedAsId[id] == nil {
                self.misclassifiedAsId[id] = 1
            } else {
                self.misclassifiedAsId[id]?+=1
            }
        }
        
        
        /// It was id and was predicted to be non id
        public final func incrementIncorrectlyClassifiedAsNonId(`for` id: ID) {
            if self.misclassifiedAsNonId[id] == nil {
                self.misclassifiedAsNonId[id] = 1
            } else {
                self.misclassifiedAsNonId[id]?+=1
            }
        }
        
        
        /// Returns the number of tests correctly classified as `ID`, divided by the total tests classified by `ID`.
        ///
        /// This metric represents the reliability of the classifier when it preditcs the class `ID`, but can be artificially raised by predicting `ID` conservartively.
        /// - Note: The returned value is normalized in `[0,1]`
        public final func getPrecision(`for` id: ID) -> Double {
            var classifiedAsIDCount: Int = 0
            
            if let falseId = self.misclassifiedAsId[id] {
                classifiedAsIDCount += falseId
            }
            
            if let correctId = self.correctlyClassifiedAsId[id] {
                classifiedAsIDCount += correctId
            }
            
            if classifiedAsIDCount > 0 {
                if let correctId = self.correctlyClassifiedAsId[id] {
                    return Double(correctId) / Double(classifiedAsIDCount)
                } else {
                    // At least one misclassified as `id` but none classified as `id`
                    return .zero
                }
            } else {
                // Never predicted class `id`
                return .nan
            }
        }
        
        
        /// Returns the number of tests correctly classified as `ID`, divided by the sum of total tests classified as non `ID` and tests correctly classified as `ID`.
        ///
        /// This metric represents the reliability of the classifier in correctly identifying all tests of class `ID`, but can be artificially raised by predicting `not ID` conservartively.
        /// - Note: The returned value is normalized in `[0,1]`
        public final func getRecall(`for` id: ID) -> Double {
            var correctlyClassifiedAsIDCount: Int = 0
            
            
            if let correctId = self.correctlyClassifiedAsId[id] {
                correctlyClassifiedAsIDCount += correctId
            }
            
            var misclassifiedAsNonidCount: Int = 0
            self.misclassifiedAsNonId.keys.forEach { misclassifiedID in
                if misclassifiedID != id {
                    if let misclassifiedAsIdCount = self.misclassifiedAsNonId[misclassifiedID] {
                        misclassifiedAsNonidCount += misclassifiedAsIdCount
                    }
                }
            }
            
            if correctlyClassifiedAsIDCount > 0 {
                if let correctId = self.correctlyClassifiedAsId[id] {
                    if misclassifiedAsNonidCount >= 0 {
                        return Double(correctId) / Double(correctId + misclassifiedAsNonidCount)
                    } else {
                        return .nan
                    }
                } else {
                    // Unfeasible path, correctlyClassifiedAsIDCount iff realID[id] != nil
                    return .nan
                }
            } else {
                if misclassifiedAsNonidCount > 0 {
                    return .zero
                } else {
                    // correctlyClassifiedAsIDCount == 0 && misclassifiedAsNonidCount == 0
                    // Classifier never predicted `id`.
                    return .nan
                }
            }
        }
    }
    
    
    struct KNNClassifierMetrics {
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
    
    private struct SampleWithLabel<L: Equatable> {
        private let sample: any Sample
        private let label: L
        
        public init(sample: any Sample, label: L) {
            self.sample = sample
            self.label = label
        }
        
        public static func == (lhs: SampleWithLabel, rhs: SampleWithLabel) -> Bool {
            return type(of: lhs.sample) == type(of: rhs.sample) && lhs.label == rhs.label
        }
        public func getSample() -> any Sample {
            return self.sample
        }
        
        public func getLabel() -> L {
            return self.label
        }
    }
    
    private func countSamplesInDictionary<T: Sample>(
        _ samples: [ID : [T]]
    ) -> Int {
        return samples.values.reduce(0) { partialSamplesCount, listOfSamples in
            return partialSamplesCount + listOfSamples.count
        }
    }
}
