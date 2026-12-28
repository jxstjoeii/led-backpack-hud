import Foundation

/// A 64x64 one-bit picture, stored the way the panel wants it:
/// eight bytes a row, the high bit on the left.
struct Frame: Equatable {
    static let size = 64
    static let stripHeight = 16
    static let strips = size / stripHeight
    private static let rowBytes = size / 8

    private var bytes: [UInt8]

    init(lit: Bool = false) {
        bytes = Array(repeating: lit ? 0xff : 0, count: Frame.rowBytes * Frame.size)
    }

    subscript(x: Int, y: Int) -> Bool {
        get {
            guard Frame.contains(x, y) else { return false }
            return bytes[y * Frame.rowBytes + x / 8] & (0x80 >> UInt8(x % 8)) != 0
        }
        set {
            guard Frame.contains(x, y) else { return }
            let mask: UInt8 = 0x80 >> UInt8(x % 8)
            if newValue {
                bytes[y * Frame.rowBytes + x / 8] |= mask
            } else {
                bytes[y * Frame.rowBytes + x / 8] &= ~mask
            }
        }
    }

    func stripBytes(_ index: Int) -> [UInt8] {
        let count = Frame.rowBytes * Frame.stripHeight
        return Array(bytes[index * count..<(index + 1) * count])
    }

    mutating func fill(x: Int, y: Int, width: Int, height: Int, lit: Bool = true) {
        for row in y..<y + height {
            for column in x..<x + width { self[column, row] = lit }
        }
    }

    mutating func draw(_ text: String, x: Int, y: Int, scale: Int = 1) {
        var left = x
        for character in text {
            if left >= Frame.size { return }
            if left > -6 * scale {
                let rows = Font.glyphs[character] ?? Font.glyphs["?"]!
                for (row, bits) in rows.enumerated() {
                    for column in 0..<5 where (bits >> UInt8(4 - column)) & 1 == 1 {
                        fill(x: left + column * scale, y: y + row * scale, width: scale, height: scale)
                    }
                }
            }
            left += 6 * scale
        }
    }

    static func width(of text: String, scale: Int = 1) -> Int {
        text.isEmpty ? 0 : text.count * 6 * scale - scale
    }

    private static func contains(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && x < size && y >= 0 && y < size
    }
}

extension Frame {
    /// Speed on top, song scrolling along the bottom at 10 pixels a second.
    static func hud(mph: Double?, title: String, scrollTime: TimeInterval) -> Frame {
        var frame = Frame()
        let speed = mph.map { String(min(999, Int($0.rounded()))) } ?? "--"
        frame.draw(speed, x: (size - width(of: speed, scale: 2)) / 2, y: 9, scale: 2)
        frame.draw("MPH", x: (size - width(of: "MPH")) / 2, y: 27)
        frame.fill(x: 4, y: 40, width: 56, height: 1)

        // The font has no accents, so BEYONCÉ is drawn as BEYONCE.
        let line = title.folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .uppercased()
        let travel = width(of: line) + size + 1
        let step = Int(max(0, scrollTime) * 10) % travel
        frame.draw(line, x: size - step, y: 48)
        return frame
    }

    /// Dark squares on a lit field. Nil when the code cannot fit the panel.
    static func qr(_ grid: [[Bool]]) -> Frame? {
        let count = grid.count
        guard count > 0, count <= 62 else { return nil }
        let scale = count <= 29 ? 2 : 1
        let start = (size - count * scale) / 2
        var frame = Frame(lit: true)
        for (row, line) in grid.enumerated() {
            for (column, dark) in line.enumerated() where dark {
                frame.fill(x: start + column * scale, y: start + row * scale,
                           width: scale, height: scale, lit: false)
            }
        }
        return frame
    }
}
