import Foundation

internal extension Stroke {
    /// Walks along the stroke once and puts a point every `step` along it, as Strokes.hs:151-163 does. Keeps the first and the last point.
    ///
    /// Like the original, it repeats a point where only a rounding remainder of the step was left, and the last two points can be closer than `step`:
    /// call `unduplicate()` afterwards.
    ///
    /// - Parameter step: The distance along the stroke between two consecutive points of the result. Must be positive.
    /// - Complexity: O(n + length / step), where n is the number of points, as long as a step can move a point along both axes. Where the coordinates
    ///   are so large that it cannot move one of them, Strokes.hs never ends. This walk does, but each point it puts moves along the other axis only,
    ///   and there can be many more of them. Sanitized strokes lie in the unit square, where this cannot happen.
    func redistribute(step: Double) -> Stroke {
        // fatalError rather than precondition, whose message a release build leaves out.
        guard step > 0 && step.isFinite else { fatalError("Cannot redistribute with the step \(step)") }
        guard self.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { fatalError("Cannot redistribute a stroke with a point that has no real position") }
        guard self.count > 1 else { return self }

        var result: Stroke = [self[0]]
        var current = self[0]
        var next = 1
        var left = step

        while next < self.count {
            let direction = self[next] - current
            let distance = direction.norm()
            guard distance.isFinite else { fatalError("Cannot redistribute a stroke whose points are too far apart to measure the distance between them") }

            if distance < left {
                left -= distance
                current = self[next]
                next += 1
            } else {
                let inserted = current + (left / distance) * direction

                if inserted == current && left == step {
                    // Not even a whole step moves the point at this precision. Strokes.hs would loop forever: go on with the next point instead.
                    current = self[next]
                    next += 1
                    continue
                }

                // Where only a rounding remainder of the step is left, `inserted` equals `current`. Strokes.hs:157 puts it anyway, and starts a whole step from there.
                result.append(inserted)
                current = inserted
                left = step
            }
        }

        result.append(current)
        return result
    }
}
