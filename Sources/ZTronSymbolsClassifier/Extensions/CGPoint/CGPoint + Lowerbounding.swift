import Foundation

typealias ConvexHull = [CGPoint]

 extension CGPoint {
    static func isConvex(_ lhs: CGPoint, _ chs: CGPoint, _ rhs: CGPoint) -> Bool {
        return (chs.x - lhs.x) * (rhs.y - lhs.y) - (chs.y - lhs.y) * (rhs.x - lhs.x) > 0
    }
     
    /// x / y, which falls as the direction turns counterclockwise from the right to the left. Only the origin itself has no direction (LB.hs:20).
    /// A y of -0.0 counts as 0.0. Otherwise a point to the right of the pivot, at its height, gets -infinity and comes last.
    func angle() -> Double {
        guard self.x != 0 || self.y != 0 else { return .infinity }
        return self.x / (self.y == 0 ? 0.0 : self.y)
    }
     
     static func compare(_ lhs: CGPoint, _ rhs: CGPoint) -> Int {
         let lhsAngle = lhs.angle()
         let rhsAngle = rhs.angle()
         
         let lhsNorm = lhs.norm()
         let rhsNorm = rhs.norm()
         
         // Counterclockwise, and the nearer of two points in the same direction first (LB.hs:31).
         if lhsAngle != rhsAngle {
             return rhsAngle < lhsAngle ? -1 : 1
         } else {
             return lhsNorm < rhsNorm ? -1 : 1
         }
     }
     
     /// Whether the two segments cross at a point inside both. Segments that only touch are left to the distance between them, which is zero.
     fileprivate static func cross(_ lhs: (CGPoint, CGPoint), _ rhs: (CGPoint, CGPoint)) -> Bool {
         let lhsStart = CGPoint.turn(rhs.0, rhs.1, lhs.0)
         let lhsEnd = CGPoint.turn(rhs.0, rhs.1, lhs.1)
         let rhsStart = CGPoint.turn(lhs.0, lhs.1, rhs.0)
         let rhsEnd = CGPoint.turn(lhs.0, lhs.1, rhs.1)
         return ((lhsStart > 0 && lhsEnd < 0) || (lhsStart < 0 && lhsEnd > 0)) && ((rhsStart > 0 && rhsEnd < 0) || (rhsStart < 0 && rhsEnd > 0))
     }
     
     static func step(hull: ConvexHull, point: CGPoint) -> ConvexHull {
         var hullCopy = ConvexHull(hull)
         
         if hull.count <= 2 {
             hullCopy.append(point)
         } else {
             if CGPoint.isConvex(hull[hull.count - 2], hull[hull.count - 1], point) {
                 hullCopy.append(point)
             } else {
                 hullCopy[hullCopy.count - 1] = point
             }
         }
         
         return hullCopy
     }
}


extension Array where Element == CGPoint {
    /// Every point once, where it first occurs, like `nub` in LB.hs.
    internal func removingRepeatedPoints() -> [CGPoint] {
        var result: [CGPoint] = []
        for point in self where !result.contains(point) {
            result.append(point)
        }
        return result
    }
    
    func minPoint() -> CGPoint {
        guard let first = self.first else {
            fatalError("Called \(#function) on empty points list")
        }
        
        var minP = first
        
        for point in self {
            if point.y < minP.y || (point.y == minP.y && point.x < minP.x) {
                minP = point
            }
        }
        
        return minP
    }
    
    func sortPoints(relativeTo minP: CGPoint) -> Self {
        var result = [CGPoint].init()
        
        for point in self {
            result.append(
                CGPoint(
                    x: point.x - minP.x,
                    y: point.y - minP.y
                )
            )
        }
        
        result.sort { lhs, rhs in
            return CGPoint.compare(lhs, rhs) < 0
        }
        
        return result
    }
    
    /// The corners of the convex hull, counterclockwise from the lowest point (LB.hs:23-36). Fewer than four points come back as they are, without repeats.
    ///
    /// Like the original, it can keep a corner that later points make concave, so the outline can have a dent. It still encloses every point.
    func grahamConvexHull() -> ConvexHull {
        guard self.count >= 4 else { return self.removingRepeatedPoints() }
        
        let minP = self.minPoint()
        // Sorted around the lowest point, then moved back to where they were (LB.hs:32).
        let sorted = self.sortPoints(relativeTo: minP).map { $0 + minP }
        
        var hull = Self.init()
        
        for point in sorted {
            hull = CGPoint.step(hull: hull, point: point)
        }
        
        // Every corner once. Of repeated points, LB.hs:27 keeps the one that came last.
        return Array(Array(hull.reversed()).removingRepeatedPoints().reversed())
    }
    
    
    /// The shortest distance between the areas that two hulls enclose: zero if they overlap or touch, and infinity if either is empty.
    ///
    /// The original has no such function. A hull of a few points is enough here: the hull of a sanitized drawing has at most a hundred corners.
    static func distance(_ lhs: ConvexHull, _ rhs: ConvexHull) -> Double {
        guard lhs.count > 0 && rhs.count > 0 else { return .infinity }
        
        let lhsCorners = lhs.removingRepeatedPoints()
        let rhsCorners = rhs.removingRepeatedPoints()
        
        // Edges that cross mean an overlap even when no corner lies inside the other hull, as in a plus sign.
        for lhsEdge in lhsCorners.edges() {
            for rhsEdge in rhsCorners.edges() {
                if CGPoint.cross(lhsEdge, rhsEdge) {
                    return .zero
                }
            }
        }
        
        // Otherwise one hull lies inside the other, and one of its corners is at distance zero, or they are apart, and the nearest two points include a corner.
        let fromLHS = lhsCorners.map { CGPoint.pointHullDistance($0, theHull: rhsCorners) }.min() ?? .infinity
        let fromRHS = rhsCorners.map { CGPoint.pointHullDistance($0, theHull: lhsCorners) }.min() ?? .infinity
        return Swift.min(fromLHS, fromRHS)
    }
    
    /// The sides of the outline that runs through these points and back to the first one. One point has none, and two have one.
    private func edges() -> [(CGPoint, CGPoint)] {
        guard self.count > 1 else { return [] }
        guard self.count > 2 else { return [(self[0], self[1])] }
        return (0..<self.count).map { (self[$0], self[($0 + 1) % self.count]) }
    }
}
