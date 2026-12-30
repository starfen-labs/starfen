import AppKit
import SwiftUI

/// Starfen's mark, from the official files. It is never redrawn or recolored here.
struct BrandMark: View {
    enum Variant: String {
        /// The mark in its own two colors.
        case gradient = "starfen-512"
        case white = "starfen-white-512"
        case black = "starfen-black-512"
    }

    var variant: Variant = .gradient
    var size: CGFloat = 20

    var body: some View {
        if let image = Self.image(variant) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }

    private static var loaded: [Variant: NSImage] = [:]

    static func image(_ variant: Variant) -> NSImage? {
        if let image = loaded[variant] { return image }
        let image = Bundled.file("\(variant.rawValue).png", from: "brand").flatMap(NSImage.init(contentsOf:))
        loaded[variant] = image
        return image
    }
}
