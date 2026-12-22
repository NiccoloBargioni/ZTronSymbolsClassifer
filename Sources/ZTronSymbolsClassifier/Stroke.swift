import Foundation

public typealias Stroke = [CGPoint]
public typealias Strokes = [Stroke]


extension Stroke {
    /// The smallest and the largest coordinates of the points in this stroke.
    ///
    /// - Complexity: Time: O(self.count)
    private func extremes() -> (min: CGPoint, max: CGPoint) {
        guard let first = self.first else { fatalError("Empty stroke has no bounding box") }
        
        return self.reduce((first, first)) { (current, point) in
            let (minPoint, maxPoint) = current
            return (
                CGPoint(x: Swift.min(minPoint.x, point.x), y: Swift.min(minPoint.y, point.y)),
                CGPoint(x: Swift.max(maxPoint.x, point.x), y: Swift.max(maxPoint.y, point.y))
            )
        }
    }
    
    /// Computes the smallest rectangle that contains all the points in this stroke.
    ///
    /// - Complexity: Time: O(self.count)
    func boundingBox() -> CGRect {
        let (minPoint, maxPoint) = self.extremes()
        
        // `origin + size` can round to less than the largest coordinate. Widen the box by as little as it takes to contain every point.
        var width = maxPoint.x - minPoint.x
        while minPoint.x + width < maxPoint.x { width = width.nextUp }
        
        var height = maxPoint.y - minPoint.y
        while minPoint.y + height < maxPoint.y { height = height.nextUp }
        
        return CGRect(origin: minPoint, size: .init(width: width, height: height))
    }
    
    /// Refit, i.e. scale and translate `self`, so that it fits inside `rect`. To be used for normalisation purposes.
    ///
    /// - Parameter rect: The rectangle to fit this stroke in.
    ///
    /// - Complexity: Time: O(self.count), Space: O(1)
    func refit(_ rect: CGRect) -> Stroke {
        // Strokes.hs:91 refuses a rect whose second corner lies before the first. `CGRect` would quietly turn a negative size around.
        guard rect.size.width >= 0 && rect.size.height >= 0 && rect.origin.x.isFinite && rect.origin.y.isFinite else {
            fatalError("Invalid rect dimensions: \(rect)")
        }
        guard !self.isEmpty else { return [] }
        
        // The exact extremes, not the bounding box: its far corner can be off by a rounding error.
        let (bbMin, bbMax) = self.extremes()
        
        let bbWidth = bbMax.x - bbMin.x
        let bbHeight = bbMax.y - bbMin.y
        let targetWidth = rect.size.width
        let targetHeight = rect.size.height
        
        // Without an extent along an axis, the stroke goes to the middle of the rect along that axis (Strokes.hs:101-112).
        // Dividing first maps the extremes exactly onto the edges of the rect: (x - min) / width is never more than 1.
        return self.map { point in
            CGPoint(
                x: rect.origin.x + (bbWidth == 0 ? 0.5 * targetWidth : (point.x - bbMin.x) / bbWidth * targetWidth),
                y: rect.origin.y + (bbHeight == 0 ? 0.5 * targetHeight : (point.y - bbMin.y) / bbHeight * targetHeight)
            )
        }
    }
    
    /// Computes the total stroke length, defined as the sum of the length of vectors joining two consecutive points in the stroke. A stroke that contains less than two points is defined to be of length zero.
    func strokeLength() -> Double {
        guard self.count > 1 else { return 0 }
        return zip(self, self.dropFirst()).reduce(0) { $0 + $1.0.euclideanDistance(to: $1.1) }
    }
        
    /// Redistribute the points along the stroke using linear interpolation to ensure that it's made of `num` points, evenly spaced, in a way that it preserves the stroke's first and last point (Strokes.hs:168-176).
    ///
    /// Rounding can add a copy of the last point: call `unduplicate()` afterwards.
    ///
    /// - Complexity: O(self.count + num)
    func redistribute(_ num: Int) -> Stroke {
        guard let first = self.first else { return [] }
        // A single point stays as it is (Strokes.hs:171).
        guard self.count > 1 else { return self }
        guard num > 1 else { return num == 1 ? [first] : [] }

        // Points that all lie on one spot are a single point as well. The original stops here instead.
        let length = self.strokeLength()
        guard length > 0 else { return [first] }

        // `num` points have `num - 1` gaps between them.
        return self.redistribute(step: length / Double(num - 1))
    }
    
    /// fit the first rect maximally and centered into the second rect keeping the aspect ratio
    func aspectFit(source: CGRect, target: CGRect) -> CGRect {
        // A source without any extent goes to the middle of the target (Strokes.hs:117).
        guard source.width != 0 || source.height != 0 else {
            return CGRect(origin: CGPoint(x: target.midX, y: target.midY), size: .zero)
        }

        let sourceRatio = source.width / source.height;
        let targetRatio = target.width / target.height;
        
        let sourceWider = sourceRatio > targetRatio;
        
        let scaleFactor = sourceWider ? target.width / source.width : target.height / source.height;
        
        let offset: CGPoint = sourceWider ? CGPoint(
            x: 0,
            y: (target.height - scaleFactor * source.height) / 2.0
        ) : CGPoint(
            x: (target.width - scaleFactor * source.width) / 2.0,
            y: 0
        )

        let newOrigin = target.origin + offset
        return CGRect(
            origin: newOrigin,
            size: .init(
                width: source.width * scaleFactor,
                height: source.height * scaleFactor
            )
        )
    }
    
    func aspectRefit(in rect: CGRect) -> Stroke {
        return self.refit(self.aspectFit(source: self.boundingBox(), target: rect))
    }
    
    
    func unduplicate() -> Stroke {
        guard !self.isEmpty else { return self }
        
        var result: [CGPoint] = [self[0]]
        
        // Each point is compared with the last one kept, so that small steps add up (Strokes.hs:141).
        for i in 1..<self.count {
            if self[i] /~ result[result.count - 1] {
                result.append(self[i])
            }
        }
        
        return result
    }
    
    
    func smooth() -> Stroke {
        guard self.count >= 3 else { return self }
        var smoothed: Stroke = .init()
        
        smoothed.append(self[0])
        
        for i in 0..<(self.count - 2) {
            smoothed.append(
                CGPoint(
                    x: (self[i].x + self[i+1].x + self[i+2].x)/3.0,
                    y: (self[i].y + self[i+1].y + self[i+2].y)/3.0
                )
            )
        }
        
        smoothed.append(self[self.count - 1])
        
        return smoothed
    }
    

    private func angle(_ x: CGPoint, _ y: CGPoint, _ z: CGPoint) -> Double {
        let v = CGPoint(x: y.x - x.x, y: y.y - x.y)
        let w = CGPoint(x: z.x - y.x, y: z.y - y.y)
        
        let dotProduct = v.dot(w)
        let normProduct = v.norm() * w.norm()
        
        return acos((-1.0..<1.0).clamp(dotProduct / normProduct))
    }
    
    /// Simplifies the stroke by removing points that don't significatively contribute to the shape of the stroke, based on an angle threshold.
    func dominant(_ alpha: Double) -> Stroke {
        guard self.count > 2 else { return self }
        
        var result: Stroke = [self[0]]

        // Each turn is measured from the last point kept, so that small turns add up (Strokes.hs:180).
        for i in 1..<(self.count - 1) {
            if !(angle(result[result.count - 1], self[i], self[i + 1]) < alpha) {
                result.append(self[i])
            }
        }

        result.append(self[self.count - 1])
        return result
    }
}


internal extension Stroke {
    /// Divides the coordinates by 8 if one is larger than 2^1021. A larger stroke can be wider than 2^1022, and then `aspectFit` scales it by
    /// a subnormal number, which has too few digits to keep it inside the unit square; wider than 2^1024, its width or the sums in `smooth()` overflow.
    ///
    /// Dividing by a power of two keeps the shape exactly, and `aspectRefit` takes the scale out again. The result differs from that of the larger stroke
    /// only by rounding, and where `unduplicate` takes points that are now closer than its limit for one point.
    func scaledDownIfHuge() -> Stroke {
        let largest = self.reduce(0.0) { Swift.max($0, abs($1.x), abs($1.y)) }
        guard largest > 0x1p1021 else { return self }
        return self.map { CGPoint(x: $0.x / 8, y: $0.y / 8) }
    }
}


public extension Strokes {
    /// Prepares a drawing for the classifier, as the original's web server does (Webserver.hs:34-41).
    ///
    /// **Every drawing must go through `sanitize()` exactly once** before it becomes a `StrokeSample`: the drawings you train with
    /// and the drawings you classify. The classifier compares sanitized drawings. It accepts raw ones, but their answers are wrong.
    /// A second `sanitize()` smooths the drawing again and changes it.
    ///
    /// - Only the first ten strokes that have points are kept. Points with a coordinate that is NaN or infinite are dropped.
    /// - Each stroke on its own is smoothed, scaled into the unit square with its aspect ratio kept, given ten evenly spaced points,
    ///   and reduced to the points where it turns by 15° or more.
    ///
    /// - Returns: At most ten strokes of at most ten points each, inside the unit square. No strokes at all means there was nothing to draw.
    func sanitize() -> Strokes {
        var sanitized: Strokes = .init()
        let alpha = 2 * Double.pi * 15 / 360.0;

        // Points without a real position carry no information, and neither do strokes without points.
        // Only the first ten strokes count, so the loop stops before it looks at another one. A lazy `prefix(10)` would filter the eleventh to find the end.
        var usableStrokes: Strokes = []
        for stroke in self {
            guard usableStrokes.count < 10 else { break }
            let realPoints = stroke.filter { $0.x.isFinite && $0.y.isFinite }
            if !realPoints.isEmpty {
                usableStrokes.append(realPoints)
            }
        }

        // The steps of Webserver.hs:34-41: smooth the raw points, fit them into the unit square, and only then spread ten points along the stroke.
        // Smoothing can move neighbouring points onto one spot, which `redistribute` and `aspectRefit` cannot handle, so the second `unduplicate` is not in the original.
        for usableStroke in usableStrokes {
            let processedStroke =
                usableStroke
                    .scaledDownIfHuge()
                    .unduplicate()
                    .smooth()
                    .unduplicate()
                    .aspectRefit(
                        in: .init(
                            origin: .zero,
                            size: .init(
                                width: 1.0,
                                height: 1.0
                            )
                        )
                    )
                    .redistribute(10)
                    .unduplicate()
                    .dominant(alpha)

            sanitized.append(processedStroke)
        }

        return sanitized
    }
}
