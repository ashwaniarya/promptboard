import CoreGraphics

public enum OverlayPlacement {
    public static func origin(anchor: CGRect, panelSize: CGSize, visibleFrame: CGRect, gap: CGFloat) -> CGPoint {
        let x = min(
            max(anchor.minX, visibleFrame.minX),
            max(visibleFrame.minX, visibleFrame.maxX - panelSize.width)
        )
        let below = anchor.minY - gap - panelSize.height
        let above = anchor.maxY + gap
        let fitsBelow = below >= visibleFrame.minY
        let fitsAbove = above + panelSize.height <= visibleFrame.maxY
        let candidate = (!fitsBelow && fitsAbove) ? above : below
        let y = min(max(candidate, visibleFrame.minY), visibleFrame.maxY - panelSize.height)
        return CGPoint(x: x, y: y)
    }
}
