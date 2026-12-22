import CoreGraphics

extension CGRect {
    func bottomRight() -> CGPoint {
        return CGPoint.init(
            x: CGRectGetMaxX(self),
            y: CGRectGetMaxY(self)
        )
    }
}
