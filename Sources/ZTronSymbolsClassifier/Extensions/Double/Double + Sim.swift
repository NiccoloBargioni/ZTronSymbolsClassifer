import Foundation

extension Double: Sim {
    static let EPS: Double = 1e-10
    
    static func ~~(_ lhs: Double, _ rhs: Double) -> Bool {
        return abs(lhs - rhs) < Double.EPS
    }
}

extension Range where Bound: FloatingPoint {
    internal func clamp(_ t: Bound) -> Bound {
        if t <= self.lowerBound { return lowerBound }
        if t >= self.upperBound { return upperBound }
        else { return t }
    }
}
