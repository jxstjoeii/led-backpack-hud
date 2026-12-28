import CoreImage
import ImageIO
import XCTest
@testable import BackpackHUD

/// fixtures.json comes from the web page's yskj.js, which the real backpack accepts.
final class PacketTests: XCTestCase {
    private struct Fixtures: Decodable {
        let powerOn, brightness6, paramDev, playQuery, drawBegin, drawCommit, playSingle5, fillRed: String
        let clear, frame, gif: [String]
    }

    func testPacketsMatchTheWebPage() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "fixtures", withExtension: "json"))
        let want = try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url))
        var builder = PacketBuilder()
        func hex(_ payload: [UInt8], _ kind: PacketBuilder.Kind = .command) -> String {
            builder.wrap(payload, kind).data.map { String(format: "%02x", $0) }.joined()
        }
        // Same order as make-fixtures.js, because the packets are numbered.
        XCTAssertEqual(hex(YSKJ.powerOn), want.powerOn)
        XCTAssertEqual(hex(YSKJ.brightness(6)), want.brightness6)
        XCTAssertEqual(hex(YSKJ.paramDev, .query), want.paramDev)
        XCTAssertEqual(hex(YSKJ.playQuery, .query), want.playQuery)
        XCTAssertEqual(hex(YSKJ.drawBegin), want.drawBegin)
        XCTAssertEqual(hex(YSKJ.drawCommit), want.drawCommit)
        XCTAssertEqual(hex(YSKJ.playSingle(5)), want.playSingle5)
        XCTAssertEqual(hex(YSKJ.fill(.brakeBright)), want.fillRed)

        func strips(_ frame: Frame) -> [String] {
            (0..<Frame.strips).flatMap { YSKJ.strip($0, of: frame, ink: .solid(.hudGreen)) }.map { hex($0) }
        }
        XCTAssertEqual(strips(Frame()), want.clear)
        var pattern = Frame()
        for y in 0..<64 { for x in 0..<64 where (x * 7 + y * 13) % 5 == 0 { pattern[x, y] = true } }
        XCTAssertEqual(strips(pattern), want.frame)

        let gif = Data((0..<400).map { UInt8(truncatingIfNeeded: $0 * 31) })
        XCTAssertEqual(YSKJ.gifProgram(gif, timestamp: 1_700_000_000).map { hex($0) }, want.gif)
    }

    func testRainbowCoversEveryPixelOnce() {
        let payloads = YSKJ.strip(0, of: Frame(lit: true), ink: .rainbow)
        XCTAssertEqual(payloads.count, Ink.bands.count)
        // Tag, two length bytes, and 12 bytes of color and position come first.
        let rows = payloads.map { Array($0.dropFirst(15)) }
        for index in 0..<128 { XCTAssertEqual(rows.reduce(0) { $0 + Int($1[index]) }, 0xff) }
        XCTAssertEqual(Array(payloads[0][4...6]), [255, 0, 0])
    }

    func testInkIsRemembered() {
        for ink in [Ink.rainbow] + Ink.presets.map({ .solid($0.color) }) {
            XCTAssertEqual(Ink(saved: ink.saved), ink)
        }
        XCTAssertEqual(Ink(saved: nil), .solid(.hudGreen))
    }

    func testReadsThePlayingSlot() throws {
        var builder = PacketBuilder()
        let packet = builder.wrap([0x36, 0x03, 0x01, 0x07, 0x00], .query)
        let reply = try XCTUnwrap(PanelReply(packet.data))
        XCTAssertEqual(reply.sno, 1)
        XCTAssertEqual(reply.playingSlot, 7)
        XCTAssertNil(PanelReply(Data([1, 2, 3])))
    }

    func testStripFitsOneBluetoothWrite() {
        var builder = PacketBuilder()
        for payload in YSKJ.strip(0, of: .speedAndSong(88, line: "TEST", time: 3), ink: .solid(.hudGreen)) {
            XCTAssertLessThanOrEqual(builder.wrap(payload).data.count, 182)
        }
    }
}

final class DrawingTests: XCTestCase {
    private func image(_ frame: Frame) -> CIImage {
        let scale = 8, border = 80
        let side = Frame.size * scale + border * 2
        var pixels = [UInt8](repeating: 20, count: side * side)
        for y in 0..<Frame.size * scale {
            for x in 0..<Frame.size * scale {
                pixels[(y + border) * side + x + border] = frame[x / scale, y / scale] ? 200 : 0
            }
        }
        return CIImage(bitmapData: Data(pixels), bytesPerRow: side, size: CGSize(width: side, height: side),
                       format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    }

    func testQRCodesScan() throws {
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        for link in [HUDModel.defaultLink, "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT"] {
            let grid = try XCTUnwrap(QRCode.grid(for: link))
            XCTAssertEqual(grid.count, 29, link)
            let frame = try XCTUnwrap(Frame.qr(grid))
            let codes = detector.features(in: image(frame)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
            XCTAssertEqual(codes, [link])
        }
        XCTAssertNil(QRCode.grid(for: String(repeating: "x", count: 400)).flatMap(Frame.qr))
    }

    func testAccentsUsePlainLetters() {
        XCTAssertEqual(Frame.song(title: "Beyoncé", artist: "", time: 5), .song(title: "BEYONCE", artist: "", time: 5))
        XCTAssertNotEqual(Frame.speed(0), .speed(nil))
    }

    func testOnlyLongTextScrolls() {
        XCTAssertEqual(Frame.text("HELLO", time: 0), .text("HELLO", time: 3))
        XCTAssertNotEqual(Frame.text("HELLO THERE", time: 1), .text("HELLO THERE", time: 3))
    }

    func testClipFitsThePanel() throws {
        let output = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(output, "com.compuserve.gif" as CFString, 100, nil))
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for index in 0..<100 {
            context.setFillColor(CGColor(red: Double(index) / 100, green: 0.5, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
            CGImageDestinationAddImage(writer, try XCTUnwrap(context.makeImage()), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let clip = try XCTUnwrap(PanelClip.make(from: output as Data))
        XCTAssertLessThanOrEqual(clip.images.count, PanelClip.maxFrames)
        let bytes = [UInt8](clip.gif)
        XCTAssertEqual(Array(bytes[0..<3]), Array("GIF".utf8))
        XCTAssertEqual(Array(bytes[6..<10]), [64, 0, 64, 0])
        XCTAssertNil(PanelClip.make(from: Data("nope".utf8)))
    }
}

final class BrakeTests: XCTestCase {
    private func ride(_ speeds: [Double]) -> Bool {
        var brake = BrakeDetector()
        for (second, mph) in speeds.enumerated() { brake.addSpeed(mph, at: Double(second)) }
        return brake.isOn(at: Double(speeds.count - 1))
    }

    func testSpeed() {
        XCTAssertTrue(ride([15, 15, 15, 9]))
        XCTAssertTrue(ride([12, 12, 0]))
        XCTAssertFalse(ride([15, 15, 14.5, 15]))
        XCTAssertFalse(ride([3, 3, 0]))
        XCTAssertFalse(ride([5, 8, 12, 15]))
    }

    func testTurnsOffAgain() {
        var brake = BrakeDetector()
        brake.hold(at: 10)
        XCTAssertTrue(brake.isOn(at: 12))
        XCTAssertFalse(brake.isOn(at: 12.6))
    }

    func testMotionOnlyCountsWhileRiding() {
        var still = BrakeDetector()
        for step in 0...20 { still.addMotion(8, at: Double(step) * 0.02) }
        XCTAssertFalse(still.isOn(at: 0.4))

        var riding = BrakeDetector()
        riding.addSpeed(12, at: 0)
        for step in 0...20 { riding.addMotion(8, at: 1 + Double(step) * 0.02) }
        XCTAssertTrue(riding.isOn(at: 1.4))
    }
}

final class SongTests: XCTestCase {
    private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testSpotify() throws {
        let track = #"{"item":{"name":"Song","artists":[{"name":"A"},{"name":"B"}]}}"#
        XCTAssertEqual(Spotify.song(from: try json(track))?.line, "A, B - Song")
        let show = #"{"currently_playing":{"name":"Episode","show":{"name":"Show"}}}"#
        XCTAssertEqual(Spotify.song(from: try json(show))?.line, "Show - Episode")
        XCTAssertNil(Spotify.song(from: try json(#"{"item":null}"#)))
    }

    func testLastFm() throws {
        let playing = ##"{"recenttracks":{"track":[{"name":"Song","artist":{"#text":"A"},"@attr":{"nowplaying":"true"}}]}}"##
        XCTAssertEqual(LastFm.song(from: try json(playing))?.line, "A - Song")
        let old = ##"{"recenttracks":{"track":{"name":"Song","artist":{"#text":"A"}}}}"##
        XCTAssertNil(LastFm.song(from: try json(old)))
    }
}
