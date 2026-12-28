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
    static func speed(_ mph: Double?) -> Frame {
        var frame = Frame()
        let digits = speedText(mph)
        let scale = digits.count < 3 ? 4 : 3
        frame.draw(digits, x: (size - width(of: digits, scale: scale)) / 2, y: 26 - 7 * scale / 2, scale: scale)
        frame.draw("MPH", x: (size - width(of: "MPH", scale: 2)) / 2, y: 45, scale: 2)
        return frame
    }

    /// Each line stays inside one 16-row strip, so scrolling sends little.
    static func song(title: String, artist: String, time: TimeInterval) -> Frame {
        var frame = Frame()
        frame.marquee(title, y: 17, scale: 2, time: time)
        frame.marquee(artist, y: 38, scale: 1, time: time)
        return frame
    }

    static func speedAndSong(_ mph: Double?, line: String, time: TimeInterval) -> Frame {
        var frame = Frame()
        let digits = speedText(mph)
        frame.draw(digits, x: (size - width(of: digits, scale: 3)) / 2, y: 4, scale: 3)
        frame.draw("MPH", x: (size - width(of: "MPH")) / 2, y: 30)
        frame.fill(x: 4, y: 42, width: 56, height: 1)
        frame.marquee(line, y: 50, scale: 1, time: time)
        return frame
    }

    /// Short text is as big as it can be. Long text scrolls.
    static func text(_ text: String, time: TimeInterval) -> Frame {
        var frame = Frame()
        let line = printable(text)
        let scale = [4, 3, 2].first { width(of: line, scale: $0) <= size - 2 } ?? 3
        frame.marquee(text, y: (size - 7 * scale) / 2, scale: scale, time: time)
        return frame
    }

    /// Centers a line that fits, and scrolls one that does not.
    private mutating func marquee(_ text: String, y: Int, scale: Int, time: TimeInterval) {
        let line = Frame.printable(text)
        let width = Frame.width(of: line, scale: scale)
        if width <= Frame.size - 2 {
            draw(line, x: (Frame.size - width) / 2, y: y, scale: scale)
            return
        }
        let travel = width + Frame.size
        let step = Int(max(0, time) * Double(6 + 6 * scale)) % travel
        draw(line, x: Frame.size - 1 - step, y: y, scale: scale)
    }

    private static func speedText(_ mph: Double?) -> String {
        mph.map { String(min(999, Int($0.rounded()))) } ?? "--"
    }

    /// The font has capitals and no accents, so Beyoncé is drawn as BEYONCE.
    private static func printable(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\n", with: " ")
            .uppercased()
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
