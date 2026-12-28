import Combine
import Foundation

/// The screens the backpack can show. Each one is a button in the app.
enum PanelMode: String, CaseIterable, Identifiable {
    case speed, song, both, text, gif, qr
    var id: String { rawValue }

    var name: String {
        switch self {
        case .speed: return "Speed"
        case .song: return "Song"
        case .both: return "Speed + song"
        case .text: return "Text"
        case .gif: return "GIF"
        case .qr: return "QR code"
        }
    }

    var showsSong: Bool { self == .song || self == .both }
}

enum SongSource: String, CaseIterable, Identifiable {
    case spotify = "Spotify"
    case lastFm = "Last.fm"
    var id: String { rawValue }
}

/// What the panel should show right now.
enum PanelContent: Equatable {
    case solid(RGB)
    case picture(Frame, Ink)
    /// The GIF stored on the backpack, which the backpack plays by itself.
    case storedClip
}

enum UploadState: Equatable {
    case none
    case preparing
    case sending(Double)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .preparing, .sending: return true
        case .none, .failed: return false
        }
    }
}

/// Runs the backpack: takes the sensors and the song, draws the picture, and
/// keeps sending it for as long as the backpack is connected.
@MainActor
final class HUDModel: ObservableObject {
    static let defaultLink = "https://linktr.ee/joeii.saki"
    private static let hudBrightness = 15
    // Full brightness washes the code out in a phone camera.
    private static let qrBrightness = 6

    let link = PanelLink()
    let sensors = RideSensors()
    let spotify = Spotify()

    @Published var mode: PanelMode {
        didSet {
            save(mode.rawValue, "mode")
            shownSince = now
            if mode.showsSong != oldValue.showsSong { restartSongs() }
        }
    }
    @Published var ink: Ink { didSet { save(ink.saved, "ink") } }
    @Published var brakeLight: Bool { didSet { save(brakeLight, "brakeLight") } }
    @Published var source: SongSource { didSet { save(source.rawValue, "source"); restartSongs() } }
    @Published var text: String { didSet { save(text, "text"); shownSince = now } }
    @Published var clientID: String { didSet { save(clientID, "spotifyClientID") } }
    @Published var lastFmUser: String { didSet { save(lastFmUser, "lastFmUser") } }
    @Published var lastFmKey: String { didSet { save(lastFmKey, "lastFmKey") } }
    @Published var qrLink: String { didSet { save(qrLink, "qrLink"); updateQR() } }

    @Published private(set) var clip: PanelClip?
    @Published private(set) var upload: UploadState = .none
    @Published private(set) var song: Song?
    @Published private(set) var songStatus = ""
    @Published private(set) var signInProblem: String?
    @Published private(set) var qrProblem: String?
    @Published private(set) var panelProblem: String?
    @Published private(set) var disconnecting = false

    private var brake = BrakeDetector()
    private var speed: (mph: Double, at: TimeInterval)?
    private var flashUntil: TimeInterval = 0
    private(set) var qrFrame: Frame?
    /// Scrolling starts over when the screen, text, or song changes.
    private var shownSince: TimeInterval = 0
    private var savedSlot: UInt8?
    private var panelTask: Task<Void, Never>?
    private var songTask: Task<Void, Never>?
    private var watchState: AnyCancellable?

    // What the panel is showing, so unchanged parts are not sent again.
    private var sentStrips: [[UInt8]?] = Array(repeating: nil, count: Frame.strips)
    private var sentColor: RGB?
    private var sentInk: Ink?
    private var sentBrightness: Int?
    /// True while the app draws, false while the stored GIF plays, nil when unknown.
    private var isDrawing: Bool?
    private var refreshAt: TimeInterval = 0

    init() {
        let saved = UserDefaults.standard
        mode = PanelMode(rawValue: saved.string(forKey: "mode") ?? "") ?? .both
        ink = Ink(saved: saved.string(forKey: "ink"))
        brakeLight = saved.object(forKey: "brakeLight") as? Bool ?? true
        source = SongSource(rawValue: saved.string(forKey: "source") ?? "") ?? .spotify
        text = saved.string(forKey: "text") ?? ""
        clientID = saved.string(forKey: "spotifyClientID") ?? ""
        lastFmUser = saved.string(forKey: "lastFmUser") ?? ""
        lastFmKey = saved.string(forKey: "lastFmKey") ?? ""
        qrLink = saved.string(forKey: "qrLink") ?? ""

        clip = (try? Data(contentsOf: Self.clipFile)).flatMap(PanelClip.make)
        updateQR()
        restartSongs()
        sensors.onSpeed = { [weak self] in self?.gotSpeed($0) }
        sensors.onMotion = { [weak self] magnitude in
            guard let self, self.brakeLight else { return }
            self.brake.addMotion(magnitude, at: self.now)
        }
        link.onReady = { [weak self] in self?.startPanel() }
        watchState = link.$state.sink { [weak self] state in
            if state == .idle { self?.sensors.stop() }
        }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    // MARK: Buttons

    func connect(_ item: PanelLink.Found) {
        panelProblem = nil
        savedSlot = nil
        // GPS has to start while the app is on screen. iOS refuses later.
        sensors.start()
        link.connect(item)
    }

    func disconnect() async {
        guard !disconnecting else { return }
        disconnecting = true
        panelTask?.cancel()
        await panelTask?.value
        panelTask = nil
        if link.state == .ready {
            _ = try? await link.ask(YSKJ.drawCommit)
            if let savedSlot { _ = try? await link.ask(YSKJ.playSingle(savedSlot)) }
        }
        link.disconnect()
        disconnecting = false
    }

    func testBrake() { brake.hold(at: now) }
    func flashGreen() { flashUntil = now + 1.2 }

    // MARK: GIF

    private static var clipFile: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("panel.gif")
    }

    /// Replaces every animation stored on the backpack with this one.
    func upload(_ data: Data) async {
        guard !upload.isBusy else { return }
        guard link.state == .ready else {
            upload = .failed("Connect the backpack first.")
            return
        }
        upload = .preparing
        guard let next = await Task.detached(operation: { PanelClip.make(from: data) }).value else {
            upload = .failed("That file is not a GIF or picture.")
            return
        }
        panelTask?.cancel()
        await panelTask?.value
        panelTask = nil
        do {
            isDrawing = nil
            try await link.ask(YSKJ.drawCommit)
            try await link.ask(YSKJ.deleteAll)
            let payloads = YSKJ.gifProgram(next.gif, timestamp: UInt32(Date().timeIntervalSince1970))
            for (index, payload) in payloads.enumerated() {
                try await link.ask(payload)
                upload = .sending(Double(index + 1) / Double(payloads.count))
            }
            savedSlot = YSKJ.gifSlot
            clip = next
            try? next.gif.write(to: Self.clipFile)
            upload = .none
        } catch {
            upload = .failed("The GIF did not finish sending. Stay close to the backpack and choose it again.")
        }
        if link.state == .ready { startPanel() }
    }

    func reportUnreadableFile() { upload = .failed("That file could not be opened.") }

    func signInToSpotify() async {
        signInProblem = nil
        do {
            try await spotify.signIn(clientID: clientID.trimmingCharacters(in: .whitespaces))
            restartSongs()
        } catch {
            signInProblem = error.localizedDescription
        }
    }

    func signOutOfSpotify() {
        spotify.signOut()
        restartSongs()
    }

    // MARK: Picture

    var content: PanelContent {
        let time = now
        if brake.isOn(at: time) {
            return .solid(Int(time / 0.22) % 2 == 0 ? .brakeBright : .brakeDim)
        }
        if time < flashUntil { return .solid(.flashGreen) }
        let shown = time - shownSince
        switch mode {
        case .speed: return .picture(.speed(mph), ink)
        case .song: return .picture(.song(title: song?.title ?? "NO SONG", artist: song?.artist ?? "", time: shown), ink)
        case .both: return .picture(.speedAndSong(mph, line: song?.line ?? "NO SONG", time: shown), ink)
        case .text: return .picture(.text(text.isEmpty ? "HELLO" : text, time: shown), ink)
        case .gif: return .storedClip
        case .qr: return .picture(qrFrame ?? .text("LINK TOO LONG", time: shown), .solid(.hudGreen))
        }
    }

    /// Nil when there is no speed from the last five seconds.
    private var mph: Double? { speed.flatMap { now - $0.at < 5 ? $0.mph : nil } }

    private func updateQR() {
        let custom = qrLink.trimmingCharacters(in: .whitespacesAndNewlines)
        qrFrame = QRCode.grid(for: custom.isEmpty ? Self.defaultLink : custom).flatMap(Frame.qr)
        qrProblem = qrFrame == nil ? "That link is too long for the panel. Use a shorter one." : nil
    }

    private func gotSpeed(_ mph: Double?) {
        guard let mph else { return }
        speed = (mph, now)
        if brakeLight { brake.addSpeed(mph, at: now) }
    }

    // MARK: Panel

    private func startPanel() {
        guard !disconnecting, !upload.isBusy else { return }
        panelTask?.cancel()
        panelTask = Task { [weak self] in
            while !Task.isCancelled, let self, self.link.state == .ready {
                do {
                    try await self.takePanel()
                    self.panelProblem = nil
                    while !Task.isCancelled {
                        try await self.sendContent()
                        try await Task.sleep(nanoseconds: 40_000_000)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard self.link.state == .ready else { return }
                    self.panelProblem = error.localizedDescription + " Trying again."
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }
    }

    /// Wakes the panel, notes which clip was playing, and starts live drawing.
    private func takePanel() async throws {
        try await link.ask(YSKJ.powerOn)
        _ = try? await link.ask(YSKJ.paramDev, .query)
        if savedSlot == nil {
            savedSlot = (try? await link.ask(YSKJ.playQuery, .query))?.playingSlot
        }
        isDrawing = nil
        sentBrightness = nil
        forgetPicture()
    }

    private func forgetPicture() {
        sentStrips = Array(repeating: nil, count: Frame.strips)
        sentColor = nil
    }

    private func sendContent() async throws {
        let content = self.content
        try await setDrawing(content != .storedClip)
        // Send everything again now and then, in case the panel missed a packet.
        if now >= refreshAt {
            forgetPicture()
            sentBrightness = nil
            refreshAt = now + 3
        }
        var isQR = false
        if case .picture = content { isQR = mode == .qr }
        let brightness = isQR ? Self.qrBrightness : Self.hudBrightness
        if brightness != sentBrightness {
            try await link.send(YSKJ.brightness(brightness))
            sentBrightness = brightness
        }
        switch content {
        case .solid(let color):
            guard color != sentColor else { return }
            forgetPicture()
            try await link.send(YSKJ.fill(color))
            sentColor = color
        case .picture(let frame, let ink):
            sentColor = nil
            if ink != sentInk { forgetPicture() }
            sentInk = ink
            for index in 0..<Frame.strips where sentStrips[index] != frame.stripBytes(index) {
                for payload in YSKJ.strip(index, of: frame, ink: ink) {
                    try await link.send(payload)
                }
                sentStrips[index] = frame.stripBytes(index)
            }
        case .storedClip:
            break
        }
    }

    /// Switches between the app drawing and the backpack playing its own GIF.
    private func setDrawing(_ wanted: Bool) async throws {
        guard wanted != isDrawing else { return }
        if wanted {
            try await link.ask(YSKJ.drawBegin)
        } else {
            try await link.ask(YSKJ.drawCommit)
            if let savedSlot { try await link.ask(YSKJ.playSingle(savedSlot)) }
        }
        isDrawing = wanted
        forgetPicture()
    }

    // MARK: Songs

    var songNeedsSetup: Bool {
        source == .spotify ? !spotify.signedIn : lastFmUser.isEmpty || lastFmKey.isEmpty
    }

    func restartSongs() {
        songTask?.cancel()
        song = nil
        songStatus = ""
        guard mode.showsSong else { return }
        songTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = await self?.checkSong(), !Task.isCancelled else { return }
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
        }
    }

    /// Returns the seconds to wait before the next check, or nil to stop.
    private func checkSong() async -> TimeInterval? {
        let source = self.source
        if source == .spotify, songNeedsSetup {
            songStatus = "Sign in to Spotify to show your song."
            return nil
        }
        if songNeedsSetup {
            songStatus = "Add your Last.fm account to show your song."
            return nil
        }
        do {
            let answer = source == .spotify
                ? try await spotify.nowPlaying(clientID: clientID.trimmingCharacters(in: .whitespaces))
                : try await LastFm.nowPlaying(user: lastFmUser, key: lastFmKey)
            guard !Task.isCancelled else { return nil }
            switch answer {
            case .song(let next):
                if next != song {
                    song = next
                    shownSince = now
                }
                songStatus = ""
                return 5
            case .nothing:
                song = nil
                songStatus = "Nothing is playing."
                return 10
            case .wait(let seconds):
                return max(1, seconds)
            }
        } catch {
            guard !Task.isCancelled else { return nil }
            // Keep the last song through a dead spot.
            songStatus = error.localizedDescription
            return 10
        }
    }
}
