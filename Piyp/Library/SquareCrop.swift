import CoreGraphics

extension CGImage {
    /// The square around a face or an animal, a little larger than it, and small enough to keep many of them.
    func square(around bounds: CGRect, margin: Double = 1.3, maximumSide: Double = 200) -> CGImage? {
        let (width, height) = (Double(width), Double(height))
        let side = max(bounds.width * width, bounds.height * height) * margin
        let square = CGRect(
            x: bounds.midX * width - side / 2, y: bounds.midY * height - side / 2, width: side, height: side)
        guard let part = cropping(to: square.integral) else { return nil }
        let scale = min(maximumSide / Double(max(part.width, part.height)), 1)
        let size = CGSize(width: Double(part.width) * scale, height: Double(part.height) * scale)
        // Drawn again, because a cropped image keeps the whole one in memory.
        guard let context = CGContext(
            data: nil, width: max(Int(size.width), 1), height: max(Int(size.height), 1), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage()
    }
}
