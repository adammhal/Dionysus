#if canImport(ColorThiefSwift) && !WIDGET_EXTENSION
import ColorThiefSwift
import Foundation
import SwiftUI
import UIKit

extension UIColor {
    var hsbComponents: (h: CGFloat, s: CGFloat, b: CGFloat) {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (h, s, b)
    }
}

class ColorExtractor {
    static func extractPrimaryColors(from image: UIImage, count: Int = 5) -> [UIColor] {
        guard let palette = ColorThief.getPalette(from: image, colorCount: count) else {
            return []
        }

        let filteredColors = palette.filter { color -> Bool in
            let uiColor = color.makeUIColor()
            let hsb = uiColor.hsbComponents
            return hsb.s > 0.2 && hsb.b > 0.2 && hsb.b < 0.95
        }

        let primaryColors = Array(filteredColors.prefix(2)).map { $0.makeUIColor() }
        return primaryColors
    }
}

extension Color {
    func darker(by percentage: Double) -> Color {
        let uiColor = UIColor(self)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0

        if uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            return Color(UIColor(
                red: max(0, red - percentage),
                green: max(0, green - percentage),
                blue: max(0, blue - percentage),
                alpha: alpha
            ))
        }
        return self
    }
}

#endif
