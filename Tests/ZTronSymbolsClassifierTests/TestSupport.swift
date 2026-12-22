import XCTest
import CoreGraphics
@testable import ZTronSymbolsClassifier

/// A sample on the number line, so that every distance can be read off by hand.
struct NumberSample: Sample {
    let value: Double

    static func distance(_ a: any Sample, _ b: any Sample) -> Double {
        return abs((a as! NumberSample).value - (b as! NumberSample).value)
    }

    static func distanceLowerBound(_ a: any Sample, _ b: any Sample) -> Double {
        return 0
    }
}

let unitSquare = CGRect(x: 0, y: 0, width: 1, height: 1)

func stroke(_ points: (Double, Double)...) -> Stroke {
    return points.map { CGPoint(x: $0.0, y: $0.1) }
}

/// Unit-length segments, each drawn in the given direction (degrees).
func polyline(headings: [Double]) -> Stroke {
    return headings.reduce(into: [CGPoint.zero]) { points, heading in
        let radians = heading * .pi / 180
        points.append(points.last! + CGPoint(x: cos(radians), y: sin(radians)))
    }
}

/// Points on the unit circle, as a finger would draw them, between two angles (degrees).
func arc(from start: Double, to end: Double, count: Int = 40) -> Stroke {
    return (0..<count).map { i in
        let radians = (start + (end - start) * Double(i) / Double(count - 1)) * .pi / 180
        return CGPoint(x: cos(radians), y: sin(radians))
    }
}

func isClose(_ lhs: Stroke, _ rhs: Stroke, accuracy: Double = 1e-9) -> Bool {
    return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.euclideanDistance(to: $1) <= accuracy }
}

func assertClose(_ actual: Stroke, _ expected: Stroke, accuracy: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(isClose(actual, expected, accuracy: accuracy), "\(actual) is not \(expected)", file: file, line: line)
}

/// A small generator with a seed, so that random inputs are the same on every run (Steele, Lea and Flood, 2014).
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
