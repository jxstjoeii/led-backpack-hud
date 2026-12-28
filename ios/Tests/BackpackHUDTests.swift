import CoreImage
import XCTest
@testable import BackpackHUD

/// fixtures.json comes from the web page's yskj.js, which the real backpack accepts.
final class PacketTests: XCTestCase {
    private struct Fixtures: Decodable {
        let powerOn, brightness6, paramDev, playQuery, drawBegin, drawCommit, playSingle5, fillRed: String
        let clear, frame: [String]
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
            (0..<Frame.strips).flatMap { YSKJ.strip($0, of: frame, color: .hudGreen) }.map { hex($0) }
        }
        XCTAssertEqual(strips(Frame()), want.clear)
        var pattern = Frame()
        for y in 0..<64 { for x in 0..<64 where (x * 7 + y * 13) % 5 == 0 { pattern[x, y] = true } }
        XCTAssertEqual(strips(pattern), want.frame)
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
        for payload in YSKJ.strip(0, of: .hud(mph: 88, title: "TEST", scrollTime: 3), color: .hudGreen) {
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
        XCTAssertEqual(Frame.hud(mph: 5, title: "Beyoncé", scrollTime: 5),
                       Frame.hud(mph: 5, title: "BEYONCE", scrollTime: 5))
        XCTAssertNotEqual(Frame.hud(mph: 0, title: "", scrollTime: 0),
                          Frame.hud(mph: nil, title: "", scrollTime: 0))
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
        XCTAssertEqual(Spotify.line(from: try json(track)), "A, B - Song")
        let show = #"{"currently_playing":{"name":"Episode","show":{"name":"Show"}}}"#
        XCTAssertEqual(Spotify.line(from: try json(show)), "Show - Episode")
        XCTAssertNil(Spotify.line(from: try json(#"{"item":null}"#)))
    }

    func testLastFm() throws {
        let playing = ##"{"recenttracks":{"track":[{"name":"Song","artist":{"#text":"A"},"@attr":{"nowplaying":"true"}}]}}"##
        XCTAssertEqual(LastFm.line(from: try json(playing)), "A - Song")
        let old = ##"{"recenttracks":{"track":{"name":"Song","artist":{"#text":"A"}}}}"##
        XCTAssertNil(LastFm.line(from: try json(old)))
    }
}
