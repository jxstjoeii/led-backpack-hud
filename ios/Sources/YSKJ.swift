import CryptoKit
import Foundation

/// Packet format for the YSKJ / LOY panel. A port of yskj.js.
/// Service FFF0, write FFF2, notify FFF1.
struct PacketBuilder {
    enum Kind: UInt8 {
        case command = 2
        case query = 3
    }

    private(set) var sno: UInt16 = 0

    mutating func reset() { sno = 0 }

    /// AA 55 FF FF | length u16le | sno u16le | C1 | kind | payload | sum u16le
    mutating func wrap(_ payload: [UInt8], _ kind: Kind = .command) -> Packet {
        sno &+= 1
        let length = 4 + payload.count + 2
        var bytes: [UInt8] = [0xaa, 0x55, 0xff, 0xff]
        bytes += YSKJ.u16(length)
        bytes += YSKJ.u16(Int(sno))
        bytes += [0xc1, kind.rawValue]
        bytes += payload
        let sum = bytes.reduce(0) { ($0 + Int($1)) & 0xffff }
        bytes += YSKJ.u16(sum)
        return Packet(sno: sno, data: Data(bytes))
    }
}

struct Packet {
    let sno: UInt16
    let data: Data
}

struct PanelReply {
    let sno: UInt16
    let payload: [UInt8]

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 10, bytes[0] == 0xaa, bytes[1] == 0x55 else { return nil }
        let end = min(bytes.count, 4 + (Int(bytes[4]) | Int(bytes[5]) << 8))
        sno = UInt16(bytes[6]) | UInt16(bytes[7]) << 8
        payload = end > 10 ? Array(bytes[10..<end]) : []
    }

    /// Slot of the stored program that is playing, 0...59.
    var playingSlot: UInt8? {
        guard payload.count >= 4, payload[0] == 0x36 else { return nil }
        var at = 2
        var length = Int(payload[1])
        if length == 0x81 {
            length = Int(payload[2])
            at = 3
        } else if length >= 128 {
            return nil
        }
        guard length >= 2, payload.count >= at + 2 else { return nil }
        guard payload[at] <= 2, payload[at + 1] <= 59 else { return nil }
        return payload[at + 1]
    }
}

struct RGB: Equatable {
    var r: UInt8
    var g: UInt8
    var b: UInt8

    static let hudGreen = RGB(r: 0, g: 255, b: 102)
    static let flashGreen = RGB(r: 0, g: 255, b: 60)
    static let brakeBright = RGB(r: 255, g: 0, b: 0)
    static let brakeDim = RGB(r: 12, g: 0, b: 0)
}

enum YSKJ {
    static let powerOn: [UInt8] = [0x04, 0x02, 0x00, 0x01]
    static let paramDev: [UInt8] = [0x0a, 0x00, 0x1b, 0x00, 0x04, 0x00, 0x06, 0x00]
    static let playQuery: [UInt8] = [0x36, 0x00]
    /// Takes the panel from the stored clip. drawCommit gives it back.
    static let drawBegin: [UInt8] = [0x30, 0x01, 0x90]
    static let drawCommit: [UInt8] = [0x30, 0x01, 0x65]

    static func brightness(_ level: Int) -> [UInt8] {
        [0x06, 0x02, 0x00, UInt8(max(0, min(15, level)))]
    }

    static func playSingle(_ slot: UInt8) -> [UInt8] {
        var payload: [UInt8] = [0x36, 0x3e, 0x01, slot, 0x00]
        payload += Array(1...59)
        return payload
    }

    static func fill(_ color: RGB) -> [UInt8] {
        var payload: [UInt8] = [0x32, 0x0d, 0x01, color.r, color.g, color.b, 0x00]
        for edge in [0, 0, Frame.size - 1, Frame.size - 1] { payload += u16(edge) }
        return payload
    }

    static let deleteAll: [UInt8] = [0x08, 0x02, 0x00, 0xff]
    /// The slot an uploaded GIF is stored in.
    static let gifSlot: UInt8 = 0

    /// Stores a 64x64 GIF and plays it. Send deleteAll first, then these in
    /// order, and wait for the panel to answer each one.
    static func gifProgram(_ gif: Data, timestamp: UInt32) -> [[UInt8]] {
        let chunkSize = 180
        let slot = gifSlot
        let bytes = [UInt8](gif)
        let total = max(1, (bytes.count + chunkSize - 1) / chunkSize)
        let page: [UInt8] = [0x09, 0x01, 0x01, 0x0c, 0x01, slot]
        let item: [UInt8] = page + [0x0d, 0x01, 0x00, 0x0e, 0x01, 0x00]

        var program: [UInt8] = [0x08, 0x02, 0x00, slot]
        program += page
        program += [0x1c, 0x06, 0x00, 0x00, 0xff, 0xff, 0x03, 0x00]
        program += [0x0d, 0x01, 0x00, 0x1d, 0x09]
        for edge in [0, 0, Frame.size, Frame.size] { program += u16(edge) }
        program.append(0x00)

        var payloads = [program]
        payloads.append(item + [0x14, 0x03, 0x01, 0x00, 0xff, 0x11, 0x04, 0x00, 0xff, 0xff, 0x0a])
        // The panel wants the last chunk first.
        for index in (0..<total).reversed() {
            let start = index * chunkSize
            let slice = Array(bytes[min(start, bytes.count)..<min(start + chunkSize, bytes.count)])
            var chunk = item
            chunk += [0x12, 0x07]
            for value in [total, index, chunkSize] { chunk += u16(value) }
            chunk += [0x00, 0x13]
            chunk += varLength(slice.count)
            chunk += slice
            payloads.append(chunk)
        }
        payloads.append([0x18, 0x04, 0x02, slot, 0x00, 0xff])
        var id: [UInt8] = [0x35, 0x19, slot]
        id += Array(Insecure.SHA1.hash(data: Data("pro1_gif_\(timestamp)".utf8)))
        id += u16(Int(timestamp & 0xffff))
        id += u16(Int(timestamp >> 16))
        payloads.append(id)
        return payloads
    }

    /// One 64x16 strip: dark pixels in black, then lit pixels in the ink.
    /// A strip fits in a single write on every iPhone.
    static func strip(_ index: Int, of frame: Frame, ink: Ink) -> [[UInt8]] {
        let lit = frame.stripBytes(index)
        let dark = lit.map { ~$0 }
        var payloads: [[UInt8]] = []
        if dark.contains(where: { $0 != 0 }) {
            payloads.append(bitmap(dark, strip: index, color: RGB(r: 0, g: 0, b: 0)))
        }
        switch ink {
        case .solid(let color):
            if lit.contains(where: { $0 != 0 }) { payloads.append(bitmap(lit, strip: index, color: color)) }
        case .rainbow:
            for (band, color) in Ink.bands.enumerated() {
                let mask = bandMasks[band]
                let part = lit.enumerated().map { $0.element & mask[$0.offset % mask.count] }
                if part.contains(where: { $0 != 0 }) { payloads.append(bitmap(part, strip: index, color: color)) }
            }
        }
        return payloads
    }

    /// Which columns belong to each rainbow band, as one row of pixels.
    private static let bandMasks: [[UInt8]] = Ink.bands.indices.map { band in
        var row = [UInt8](repeating: 0, count: Frame.size / 8)
        for x in 0..<Frame.size where Ink.band(at: x) == band { row[x / 8] |= 0x80 >> UInt8(x % 8) }
        return row
    }

    static func u16(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xff), UInt8((value >> 8) & 0xff)]
    }

    private static func bitmap(_ bits: [UInt8], strip: Int, color: RGB) -> [UInt8] {
        let top = strip * Frame.stripHeight
        var inner: [UInt8] = [0x00, color.r, color.g, color.b]
        for edge in [0, top, Frame.size - 1, top + Frame.stripHeight - 1] { inner += u16(edge) }
        inner += bits
        var payload: [UInt8] = [0x32]
        payload += varLength(inner.count)
        payload += inner
        return payload
    }

    private static func varLength(_ count: Int) -> [UInt8] {
        if count < 128 { return [UInt8(count)] }
        if count < 256 { return [0x81, UInt8(count)] }
        return [0x82] + u16(count)
    }
}
