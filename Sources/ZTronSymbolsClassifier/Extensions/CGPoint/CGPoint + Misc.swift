import Foundation

extension CGPoint {
    func dot(_ other: CGPoint) -> Double {
        return x * other.x + y * other.y
    }
    
    func norm() -> Double {
        return sqrt(self.dot(self))
    }
    
    func euclideanDistance(to other: CGPoint) -> Double {
        return (self - other).norm()
    }

    func manhattanDistance(to other: CGPoint) -> Double {
        return abs(self.x - other.x) + abs(self.y - other.y)
    }
    
    static func ~~(_ lhs: CGPoint, _ rhs: CGPoint) -> Bool {
        return lhs.euclideanDistance(to: rhs) < Double.EPS
    }
    
    
    fileprivate static func minimumDistancePoint(_ thePoint: CGPoint, theSegmentA: CGPoint, theSegmentB: CGPoint) -> CGPoint {
        let scalar = (thePoint - theSegmentA).dot(theSegmentB - theSegmentA)/pow(theSegmentA.euclideanDistance(to: theSegmentB), 2.0)
        
        // A segment too short to square has the length 0, and the scalar is then 0 / 0. `!(scalar > 0)` takes its first end for NaN too.
        if !(scalar > 0) {
            return theSegmentA
        } else {
            if scalar >= 1 {
                return theSegmentB
            } else {
                return theSegmentA + scalar * (theSegmentB - theSegmentA)
            }
        }
    }
    
    internal static func pointLineSegmentDistance(_ thePoint: CGPoint, theSegmentA: CGPoint, theSegmentB: CGPoint) -> Double {
        return thePoint.euclideanDistance(to: Self.minimumDistancePoint(thePoint, theSegmentA: theSegmentA, theSegmentB: theSegmentB))
    }
 
    /// How far `point` lies to the left of the line through `a` and `b`, seen from `a` towards `b`, times the length of `a → b`:
    /// positive on the left, negative on the right, zero on the line.
    internal static func turn(_ a: CGPoint, _ b: CGPoint, _ point: CGPoint) -> Double {
        return (b.x - a.x) * (point.y - a.y) - (point.x - a.x) * (b.y - a.y)
    }
    
    /// The distance from `thePoint` to the area that `theHull` encloses: zero inside, and the distance to the nearest edge outside.
    ///
    /// The corners may run either way around. Repeated corners do not count (LB.hs:26-27), and a single corner is just a point (LB.hs:90).
    static func pointHullDistance(_ thePoint: CGPoint, theHull: ConvexHull) -> Double {
        guard !theHull.isEmpty else { fatalError("Can't compute distance from an empty convex hull in \(#file):\(#line) in \(#function)") }
        
        let corners = theHull.removingRepeatedPoints()
        guard corners.count > 1 else { return thePoint.euclideanDistance(to: corners[0]) }
        
        var minDistance: Double = .infinity
        // How often the outline winds around the point. It is zero exactly for points outside, whichever way the corners run.
        var winding = 0
        
        for i in 0..<corners.count {
            let currentPoint = corners[i]
            let nextPoint = corners[(i + 1) % corners.count]
            
            minDistance = Swift.min(minDistance, Self.pointLineSegmentDistance(thePoint, theSegmentA: currentPoint, theSegmentB: nextPoint))
            
            if currentPoint.y <= thePoint.y {
                if nextPoint.y > thePoint.y && Self.turn(currentPoint, nextPoint, thePoint) > 0 {
                    winding += 1
                }
            } else {
                if nextPoint.y <= thePoint.y && Self.turn(currentPoint, nextPoint, thePoint) < 0 {
                    winding -= 1
                }
            }
        }
        
        return winding == 0 ? minDistance : 0
    }
    
    static func concatenateStrokes(array: Strokes) -> Stroke {
        var concatenated: Stroke = .init()
        
        for stroke in array {
            for point in stroke {
                concatenated.append(point)
            }
        }
        
        return concatenated
    }
}

internal extension Stroke {
    func toCGString() -> String {
        var theString = "[\n"
        for point in self {
            theString += "CGPoint(x: \(point.x), y: \(point.y)),\n"
        }
        theString += "]\n"
        return theString
    }
}
