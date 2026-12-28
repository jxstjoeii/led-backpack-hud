import CoreImage
import CoreImage.CIFilterBuiltins

enum QRCode {
    /// Module grid, true for dark. Uses the strongest error correction that
    /// still allows 2-pixel squares, else the smallest code.
    static func grid(for text: String) -> [[Bool]]? {
        var best: [[Bool]]?
        for level in ["H", "Q", "M", "L"] {
            guard let grid = make(text, level: level) else { continue }
            if grid.count <= 29 { return grid }
            if best == nil || grid.count < best!.count { best = grid }
        }
        return best
    }

    private static func make(_ text: String, level: String) -> [[Bool]]? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = level
        guard let image = filter.outputImage else { return nil }
        // iOS stops GPU work in the background, so this has to use the CPU.
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let width = Int(image.extent.width)
        let height = Int(image.extent.height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        context.render(image, toBitmap: &pixels, rowBytes: width * 4, bounds: image.extent,
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        func dark(_ x: Int, _ y: Int) -> Bool { pixels[(y * width + x) * 4] < 128 }

        // Core Image adds a light border. The corner squares reach the edges
        // of the code, so the dark area is exactly the code.
        let columns = (0..<width).filter { x in (0..<height).contains { dark(x, $0) } }
        let rows = (0..<height).filter { y in (0..<width).contains { dark($0, y) } }
        guard let left = columns.first, let right = columns.last,
              let top = rows.first, let bottom = rows.last,
              right - left == bottom - top else { return nil }
        return (top...bottom).map { y in (left...right).map { dark($0, y) } }
    }
}
