import UIKit

/// Mood faces in the pixel style of the Real AI face (32×32 grid, same eyes),
/// only the mouth and the colour change: 5 = Spitze … 1 = sehr schlecht.
enum MoodFace {
    static let names = [5: "Spitze", 4: "Gut", 3: "Okay", 2: "Schlecht", 1: "Sehr schlecht"]

    static func color(_ level: Int) -> UIColor {
        switch level {
        case 5: return UIColor(red: 34 / 255, green: 177 / 255, blue: 76 / 255, alpha: 1)    // the Real AI green
        case 4: return UIColor(red: 150 / 255, green: 205 / 255, blue: 60 / 255, alpha: 1)
        case 3: return UIColor(red: 245 / 255, green: 200 / 255, blue: 45 / 255, alpha: 1)
        case 2: return UIColor(red: 245 / 255, green: 130 / 255, blue: 40 / 255, alpha: 1)
        default: return UIColor(red: 230 / 255, green: 60 / 255, blue: 60 / 255, alpha: 1)
        }
    }

    /// (row, first column, last column) on the 32×32 grid
    private static let eyes: [(Int, Int, Int)] = (6...9).flatMap { [($0, 10, 13), ($0, 18, 21)] }

    private static func mouth(_ level: Int) -> [(Int, Int, Int)] {
        switch level {
        case 5: return [(15, 5, 6), (15, 25, 26), (16, 6, 7), (16, 24, 25), (17, 7, 24), (18, 9, 22)]
        case 4: return [(16, 5, 6), (16, 25, 26), (17, 6, 25), (18, 8, 23)]
        case 3: return [(17, 5, 26), (18, 6, 25)]
        case 2: return [(17, 8, 23), (18, 6, 25), (19, 5, 6), (19, 25, 26)]
        default: return [(16, 9, 22), (17, 7, 24), (18, 6, 7), (18, 24, 25), (19, 5, 6), (19, 25, 26)]
        }
    }

    private static var cache: [String: UIImage] = [:]

    /// The whole 32×32 face as a template image (its colour comes from the image view's tint),
    /// for the face in the middle of the chat.
    static func full(level: Int, size: CGFloat) -> UIImage {
        let l = max(1, min(5, level))
        let key = "full-\(l)-\(size)"
        if let img = cache[key] { return img }
        let px = size / 32
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        let img = renderer.image { ctx in
            UIColor.white.setFill()
            for (row, from, to) in eyes + mouth(l) {
                ctx.fill(CGRect(x: CGFloat(from) * px, y: CGFloat(row) * px, width: CGFloat(to - from + 1) * px, height: px))
            }
        }.withRenderingMode(.alwaysTemplate)
        cache[key] = img
        return img
    }

    /// Only the part with eyes and mouth (columns 4…27, rows 5…20 of the grid), so it reads well when small.
    /// `size` is the width; the height is 2/3 of it.
    static func image(level: Int, size: CGFloat) -> UIImage {
        let l = max(1, min(5, level))
        let key = "\(l)-\(size)"
        if let img = cache[key] { return img }
        let px = size / 24
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: px * 16))
        let img = renderer.image { ctx in
            color(l).setFill()
            for (row, from, to) in eyes + mouth(l) {
                ctx.fill(CGRect(x: CGFloat(from - 4) * px, y: CGFloat(row - 5) * px,
                                width: CGFloat(to - from + 1) * px, height: px))
            }
        }.withRenderingMode(.alwaysOriginal)
        cache[key] = img
        return img
    }
}
