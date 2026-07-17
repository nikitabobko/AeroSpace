import Foundation

extension CGRect {
    func withYAxisFlipped(mainMonitorHeight: CGFloat) -> Rect {
        let rect = toRect()
        return rect.copy(\.topLeftY, mainMonitorHeight - rect.topLeftY)
    }
}

extension CGPoint {
    var withYAxisFlipped: CGPoint {
        consuming get {
            self.y = mainMonitorInfo.height - self.y
            return self
        }
    }
}
