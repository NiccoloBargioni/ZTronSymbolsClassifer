import Foundation

/// Something the classifier can learn and recognise. Samples are shared between threads, so they must be `Sendable`.
public protocol Sample: Sendable {
    /// How far apart the two samples are. Zero means equal.
    static func distance(_ a: any Sample, _ b: any Sample) -> Double
    /// A value that is never larger than `distance(a, b)`. Nothing in this package calls it.
    static func distanceLowerBound(_ a: any Sample, _ b: any Sample) -> Double
    /// Whether the sample holds nothing to compare, like a drawing without points. The classifier neither learns from such a sample nor classifies one.
    var isEmpty: Bool { get }
}

public extension Sample {
    /// Zero, which is a lower bound of every distance (Classifier.hs:26).
    static func distanceLowerBound(_ a: any Sample, _ b: any Sample) -> Double {
        return 0
    }

    var isEmpty: Bool {
        return false
    }
}

/// How well an unknown sample matches one class: the mean distance to the two nearest samples of the class.
///
/// **A lower score is better**, and `classify` returns the best match first. Among scores that are numbers, `max()` finds the worst one.
public struct Score<ID: Hashable>: Comparable {
    public let identifier: ID
    public let score: Double

    public init(identifier: ID, score: Double) {
        self.identifier = identifier
        self.score = score
    }

    /// Scores compare by value only, as in Classifier.hs:36-40: the scores of two classes with the same value are equal.
    /// A score that is not a number is, like `Double.nan`, neither equal to nor ordered with any score, itself included. `classify` puts such scores last.
    public static func == (lhs: Score, rhs: Score) -> Bool {
        return lhs.score == rhs.score
    }

    public static func < (lhs: Score, rhs: Score) -> Bool {
        return lhs.score < rhs.score
    }

    // `Comparable` would derive these from `<`, which makes `<=` and `>=` hold for a score that is not a number.
    public static func <= (lhs: Score, rhs: Score) -> Bool {
        return lhs.score <= rhs.score
    }

    public static func >= (lhs: Score, rhs: Score) -> Bool {
        return lhs.score >= rhs.score
    }

    public static func > (lhs: Score, rhs: Score) -> Bool {
        return lhs.score > rhs.score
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

/// Learns samples of known classes, and ranks the classes by how well they match an unknown sample (Classifier.hs).
///
/// An identifier names a class, so `==` must hold for every identifier and itself, and if `ID` is `Comparable`, `<` must order all identifiers.
/// `Double.nan` does neither: as an identifier it would start a new class each time, and the order of equal scores would depend on the other classes.
public final class Classifier<ID: Hashable> {
    let samplelimit: Int
    /// The classes in the order in which they were first trained.
    private var entries: [SampleEntry<ID>]
    /// Where each class is in `entries`.
    private var entryIndices: [ID: Int]
    private let lock = DispatchQueue(label: "classifier.lock")

    public init(samplelimit: Int) {
        self.samplelimit = samplelimit
        self.entries = []
        self.entryIndices = [:]
    }

    /// Stores the sample for the class. Once the class holds `samplelimit` samples, the oldest one makes room (Classifier.hs:53-57).
    ///
    /// An empty sample is ignored: Webserver.hs:46-50 turns such drawings away. `classify` compares the samples as the type it is given,
    /// so train samples of that type only, or of its subclasses. Only `classify` knows that type, so `train` cannot check it: after a sample
    /// of another type, every `classify` stops with a message, until `removeAllSamples()` takes it out again.
    public func train(identifier: ID, sample: any Sample) {
        guard !sample.isEmpty else { return }

        lock.sync {
            if let index = entryIndices[identifier] {
                let entry = entries[index]
                if entry.samples.count < samplelimit {
                    entry.samples.append(sample)
                } else {
                    entry.samples.removeFirst()
                    entry.samples.append(sample)
                }
            } else {
                entryIndices[identifier] = entries.count
                entries.append(SampleEntry(identifier: identifier, sample: sample))
            }
        }
    }

    /// The samples of every class, oldest first, as `train` stored them, with the classes in the order in which they were first trained.
    /// To restore a classifier, train a new one with them in this order: it then ranks classes with equal scores alike.
    public var trainedSamples: [(identifier: ID, samples: [any Sample])] {
        return lock.sync {
            entries.map { (identifier: $0.identifier, samples: $0.samples) }
        }
    }
    
    /// Forgets every class and every sample.
    public func removeAllSamples() {
        lock.sync {
            self.entries.removeAll()
            self.entryIndices.removeAll()
        }
    }

    /// Ranks every class by how well it matches `unknown`: **the lowest score, the best match, comes first.**
    ///
    /// Classes with equal scores come in the order of their identifiers if `ID` is `Comparable`, and otherwise in the order in which they were first trained.
    /// A class whose score is not a number comes last. An empty sample matches nothing.
    ///
    /// `T.distance` compares the samples, so `unknown` and every trained sample must be a `T`, or of a subclass of `T`.
    public func classify<T: Sample>(sampleType: T.Type, unknown: any Sample) -> [Score<ID>] {
        guard !unknown.isEmpty else { return [] }
        // fatalError rather than precondition, whose message a release build leaves out.
        guard unknown is T else { fatalError("classify(sampleType: \(T.self).self, …) cannot compare an unknown sample of type \(type(of: unknown)).") }

        // A copy of the samples, so that the lock is free while the distances are measured.
        let classes = lock.sync { entries.map { ($0.identifier, $0.samples) } }

        let results = classes.map { (identifier, samples) in
            let distances = samples.map { sample in
                guard sample is T else { fatalError("The classifier holds samples of type \(type(of: sample)), which classify(sampleType: \(T.self).self, …) cannot compare.") }
                return T.distance(unknown, sample)
            }
            // A distance that is not a number says nothing about the class.
            .filter { !$0.isNaN }.sorted()
            let meanMin = distances.isEmpty ? .nan : distances.prefix(2).reduce(0, +) / Double(min(2, distances.count))
            return Score(identifier: identifier, score: meanMin)
        }

        return results.enumerated().sorted { lhs, rhs in
            let (lhsScore, rhsScore) = (lhs.element.score, rhs.element.score)

            if lhsScore.isNaN != rhsScore.isNaN {
                return rhsScore.isNaN
            }

            if lhsScore != rhsScore && !lhsScore.isNaN {
                return lhsScore < rhsScore
            }

            // Classifier.hs:71 sorts a map whose keys are in order, so equal scores come in the order of their identifiers, where they have one.
            if Self.identifier(lhs.element.identifier, precedes: rhs.element.identifier) {
                return true
            }

            if Self.identifier(rhs.element.identifier, precedes: lhs.element.identifier) {
                return false
            }

            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Whether `lhs` comes before `rhs`, if `ID` is `Comparable`. Identifiers of other types have no order, even those that hold comparable values,
    /// like `String?` or `AnyHashable`: comparing some pairs of their values but not others would make the order depend on the other classes.
    internal static func identifier(_ lhs: ID, precedes rhs: ID) -> Bool {
        guard let comparableType = ID.self as? any Comparable.Type else { return false }
        return comparableType.isLess(lhs, rhs)
    }
}


extension Score: Sendable where ID: Sendable { }

/// Every access to the mutable state goes through `lock`, and samples are `Sendable`.
extension Classifier: @unchecked Sendable where ID: Sendable { }


fileprivate extension Comparable {
    /// `lhs < rhs`, for two values of this type.
    static func isLess(_ lhs: Any, _ rhs: Any) -> Bool {
        guard let lhs = lhs as? Self, let rhs = rhs as? Self else { return false }
        return lhs < rhs
    }
}
