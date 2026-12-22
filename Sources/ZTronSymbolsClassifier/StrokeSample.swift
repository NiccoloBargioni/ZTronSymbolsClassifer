import Foundation

/// A drawing that the classifier can learn and recognise.
///
/// Make it from the result of `Strokes.sanitize()`, to train as well as to classify, and sanitize each drawing only once.
/// The distance between two samples is meant for sanitized drawings: raw strokes are accepted, but they get wrong answers.
public final class StrokeSample: Sample, Sendable {
    private let strokes: Strokes
    
    public init(strokes: Strokes) {
        self.strokes = strokes
    }
    
    /// A drawing without strokes, or with strokes that have no points, holds nothing to compare.
    public var isEmpty: Bool {
        return self.strokes.allSatisfy { $0.isEmpty }
    }
    
    public func getStrokes() -> Strokes {
        var strokesCopy = Strokes.init()
        
        for stroke in self.strokes {
            strokesCopy.append(Stroke.init())
            for point in stroke {
                strokesCopy[strokesCopy.count - 1].append(
                    CGPoint(
                        x: point.x,
                        y: point.y
                    )
                )
            }
        }
        
        return strokesCopy
    }
    
    
    public static func distance(_ a: any Sample, _ b: any Sample) -> Double {
        guard let lhsStroke = a as? StrokeSample else { fatalError("Expected first parameter of type \(String(describing: StrokeSample.self)). \(type(of: a)) found instead.") }
        guard let rhsStroke = b as? StrokeSample else { fatalError("Expected second parameter of type \(String(describing: StrokeSample.self)). \(type(of: b)) found instead.") }
        
        let concatenatedLHS = CGPoint.concatenateStrokes(array: lhsStroke.strokes)
        let concatenatedRHS = CGPoint.concatenateStrokes(array: rhsStroke.strokes)
        
        return DTW.greedyDynamicTimeWarping(concatenatedLHS, concatenatedRHS) { lhs, rhs in
            return lhs.manhattanDistance(to: rhs)
        }
    }
    
    /// The distance between the hulls around all points of each drawing, which is never larger than `distance(a, b)` for drawings with finite coordinates.
    ///
    /// `distance` is a mean of Manhattan distances between a point of one drawing and a point of the other. None of these is shorter than the
    /// straight distance between the two points, and none of those is shorter than the distance between the hulls that contain them.
    /// Only rounding can take the mean below the bound: by a millionth of a millionth of it at most, or by a few of the smallest steps of `Double`
    /// for distances that small. Sanitized drawings nearly always overlap, so the bound is nearly always zero.
    public static func distanceLowerBound(_ a: any Sample, _ b: any Sample) -> Double {
        guard let lhsStroke = a as? StrokeSample else { fatalError("Expected first parameter of type \(String(describing: StrokeSample.self)). \(type(of: a)) found instead.") }
        guard let rhsStroke = b as? StrokeSample else { fatalError("Expected second parameter of type \(String(describing: StrokeSample.self)). \(type(of: b)) found instead.") }

        let concatenatedLHS = CGPoint.concatenateStrokes(array: lhsStroke.strokes)
        let concatenatedRHS = CGPoint.concatenateStrokes(array: rhsStroke.strokes)
        
        // Empty drawings have no distance at all; zero is the only safe bound.
        guard !concatenatedLHS.isEmpty && !concatenatedRHS.isEmpty else { return .zero }

        // The hulls are measured with squares of coordinates, which lose their precision below about 1e-154 and overflow above about 1e154.
        // Scaling both drawings by a power of two is exact and scales the bound alike, so they are measured with their largest coordinate near 1.
        let exponent = (concatenatedLHS + concatenatedRHS).lazy
            .flatMap { [$0.x, $0.y] }
            .filter { $0.isFinite && $0 != 0 }
            .map(\.exponent)
            .max() ?? 0

        func scaled(_ points: Stroke) -> Stroke {
            return points.map { CGPoint(x: CGFloat(sign: .plus, exponent: -exponent, significand: $0.x), y: CGFloat(sign: .plus, exponent: -exponent, significand: $0.y)) }
        }

        let bound = [CGPoint].distance(scaled(concatenatedLHS).grahamConvexHull(), scaled(concatenatedRHS).grahamConvexHull())
        return Double(sign: .plus, exponent: exponent, significand: bound)
    }
}
