import Foundation

public protocol Sample {
    static func distance(_ a: any Sample, _ b: any Sample) -> Double
    static func distanceLowerBound(_ a: any Sample, _ b: any Sample) -> Double
}

public struct Score<ID: Hashable>: Comparable {
    public let identifier: ID
    public let score: Double
    
    public init(identifier: ID, score: Double) {
        self.identifier = identifier
        self.score = score
    }
    
    public static func < (lhs: Score, rhs: Score) -> Bool {
        return lhs.score < rhs.score
    }
}

class SampleEntry<ID: Hashable> {
    let identifier: ID
    var samples: [any Sample]
    
    init(identifier: ID, sample: any Sample) {
        self.identifier = identifier
        self.samples = [sample]
    }
}

public final class Classifier<ID: Hashable> {
    let samplelimit: Int
    private var entries: [SampleEntry<ID>]
    private let lock = DispatchQueue(label: "classifier.lock")
    
    public init(samplelimit: Int) {
        self.samplelimit = samplelimit
        self.entries = []
    }
    
    public func train(identifier: ID, sample: any Sample) {
        lock.sync {
            if let entry = entries.first(where: { $0.identifier == identifier }) {
                if entry.samples.count < samplelimit {
                    entry.samples.append(sample)
                } else {
                    entry.samples.removeFirst()
                    entry.samples.append(sample)
                }
            } else {
                let newEntry = SampleEntry(identifier: identifier, sample: sample)
                entries.append(newEntry)
            }
        }
    }
    
    /// If (trainingSet.values.count mod k) != 0, the remaining floor(trainingSet.values.count mod k) values will be distributed in the other folds,
    /// therefore the number of folds is always floor(trainingSet.values.count/k)
    public final func kFoldCrossClassify<T: Sample & Equatable>(
        k foldsCount: Int,
        from trainingSet: [ID: [T]]
    ) -> [ID: KNNClassifierMetrics] {
        assert(foldsCount > 0)
        // MARK: - DISTRIBUTING EXTRA SAMPLES
        guard trainingSet.values.count > 0 else {
            var metrics: [ID: KNNClassifierMetrics] = [:]
            for `class` in trainingSet.keys {
                metrics[`class`] = .init(meanPrecision: .nan, meanRecall: .nan)
            }
            
            return metrics
        }
        
        
        var planarListOfSamples = [SampleWithLabel<ID>].init()
        for identifier in trainingSet.keys {
            if let listOfExamplesForIdentifier = trainingSet[identifier] {
                planarListOfSamples.append(contentsOf: listOfExamplesForIdentifier.map({ example in
                    .init(sample: example, label: identifier)
                }))
            }
        }
        
        assert(foldsCount < planarListOfSamples.count)
        
        let numberOfLeftOutSamples = planarListOfSamples.count % foldsCount
        
        var allFolds: [Set<Int>] = [Set<Int>].init(repeating: [], count: foldsCount)
        for i in 0..<foldsCount {
            allFolds[i] = Set<Int>.init()
        }
        
        var planarListOfIndicesForExamples: [Int] = Array(0..<planarListOfSamples.count)
        planarListOfIndicesForExamples.shuffle()
        
        
        var shuffledFoldsIndices = Array(0..<foldsCount)
        shuffledFoldsIndices.shuffle()
        
        for i in 0..<numberOfLeftOutSamples {
            let firstRemainingSample = planarListOfIndicesForExamples.removeFirst()
            allFolds[shuffledFoldsIndices[i % foldsCount]].insert(firstRemainingSample)
        }
        
        assert(planarListOfIndicesForExamples.count % foldsCount == 0)
        
        // MARK: DISTRIBUTING EXAMPLES EVENLY IN THE K FOLDS
        planarListOfIndicesForExamples.shuffle()
        for i in 0..<planarListOfIndicesForExamples.count {
            allFolds[i % foldsCount].insert(planarListOfIndicesForExamples[i])
        }
        
        var sumOfPrecisions: [ID: Double] = [:]
        var sumOfRecalls: [ID: Double] = [:]
        
        var countOfFinitePrecisions: [ID: Int] = [:]
        var countOfFiniteRecalls: [ID: Int] = [:]
        
        // Each iteration `i` uses the fold `i` to test the set and all the remaining `n-k` examples to train
        for i in 0..<foldsCount {
            self.clearAllEntries()

            // MARK: - TRAIN THE SET WITH ALL THAT DOESN'T BELONGS TO FOLD i
            for j in 0..<planarListOfSamples.count {
                if !allFolds[i].contains(j) {
                    let exampleMetadata = planarListOfSamples[j]
                    self.train(identifier: exampleMetadata.getLabel(), sample: exampleMetadata.getSample())
                }
            }
            
            let contingencyForI = ContingencyMatrix()
            // MARK: - TEST SET WITH ALL THAT BELONGS TO FOLD i
            for j in allFolds[i] {
                let matchingExampleMetadata = planarListOfSamples[j]
                let result = self.classify(sampleType: T.self, unknown: matchingExampleMetadata.getSample())
                
                if let bestPrediction = result.first {
                    if bestPrediction.identifier == matchingExampleMetadata.getLabel() {
                        contingencyForI.incrementCorrectlyClassified(for: bestPrediction.identifier)
                    } else {
                        contingencyForI.incrementIncorrectlyClassified(for: matchingExampleMetadata.getLabel())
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
    
    
    
    public func classify<T: Sample>(sampleType: T.Type, unknown: any Sample) -> [Score<ID>] {
        return lock.sync {
            var results: [Score<ID>] = []
            
            for entry in entries {
                let distances = entry.samples.map { T.distance(unknown, $0) }.sorted()
                let meanMin = distances.prefix(2).reduce(0, +) / Double(min(2, distances.count))
                results.append(Score(identifier: entry.identifier, score: meanMin))
            }
            
            return results.sorted()
        }
    }
    
    private final func clearAllEntries() -> Void {
        self.entries.removeAll()
    }
    
    public final class ContingencyMatrix {
        private var realID: [ID: Int] = [:]
        private var falseID: [ID: Int] = [:]
        
        public init() {  }
        
        public final func incrementCorrectlyClassified(`for` id: ID) {
            if self.realID[id] == nil {
                self.realID[id] = 1
            } else {
                self.realID[id]?+=1
            }
        }
        
        public final func incrementIncorrectlyClassified(`for` id: ID) {
            if self.falseID[id] == nil {
                self.falseID[id] = 1
            } else {
                self.falseID[id]?+=1
            }
        }
        
        /// Returns the number of tests correctly classified as `ID`, divided by the total tests classified by `ID`.
        ///
        /// This metric represents the reliability of the classifier when it preditcs the class `ID`, but can be artificially raised by predicting `ID` conservartively.
        /// - Note: The returned value is normalized in `[0,1]`
        public final func getPrecision(`for` id: ID) -> Double {
            var classifiedAsIDCount: Int = 0
            
            if let falseId = self.falseID[id] {
                classifiedAsIDCount += falseId
            }
            
            if let correctId = self.realID[id] {
                classifiedAsIDCount += correctId
            }
            
            if classifiedAsIDCount > 0 {
                if let correctId = self.realID[id] {
                    return Double(correctId) / Double(classifiedAsIDCount)
                } else {
                    return .nan
                }
            } else {
                return .nan
            }
        }
        
        
        /// Returns the number of tests correctly classified as `ID`, divided by the sum of total tests classified as non `ID` and tests correctly classified as `ID`.
        ///
        /// This metric represents the reliability of the classifier in correctly identifying all tests of class `ID`, but can be artificially raised by predicting `not ID` conservartively.
        /// - Note: The returned value is normalized in `[0,1]`
        public final func getRecall(`for` id: ID) -> Double {
            var correctlyClassifiedAsIDCount: Int = 0
        
            
            if let correctId = self.realID[id] {
                correctlyClassifiedAsIDCount += correctId
            }
            
            var misclassifiedAsNonidCount: Int = 0
            self.falseID.keys.forEach { misclassifiedID in
                if misclassifiedID != id {
                    if let misclassifiedAsIdCount = self.falseID[misclassifiedID] {
                        misclassifiedAsNonidCount += misclassifiedAsIdCount
                    }
                }
            }
            
            if correctlyClassifiedAsIDCount > 0 {
                if let correctId = self.realID[id] {
                    if misclassifiedAsNonidCount > 0 {
                        return Double(correctId) / Double(correctId + misclassifiedAsNonidCount)
                    } else {
                        return .nan
                    }
                } else {
                    return .nan
                }
            } else {
                return .nan
            }
        }
    }
    
    
    public struct KNNClassifierMetrics {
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
}


fileprivate extension Dictionary where Value: Equatable {
    func findFirstKey(forValue val: Value) -> Key? {
        return first(where: { $1 == val })?.key
    }
}

