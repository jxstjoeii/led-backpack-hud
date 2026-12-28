import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var model: HUDModel
    @ObservedObject var link: PanelLink
    @ObservedObject var sensors: RideSensors
    @State private var showSetup = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                header
                PanelPreview(model: model)
                    .frame(maxWidth: 236)
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(PanelMode.allCases) { ScreenButton(mode: $0, model: model) }
                }
                ScreenOptions(model: model, link: link, openSetup: { showSetup = true })
                brakeLight
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.appBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { ConnectBar(model: model, link: link) }
        .sheet(isPresented: $showSetup) {
            SetupView(model: model, spotify: model.spotify)
                .preferredColorScheme(.dark)
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Backpack").font(.largeTitle.bold())
                Text(status.text)
                    .font(.subheadline)
                    .foregroundStyle(status.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { showSetup = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.card, in: Circle())
            }
            .accessibilityLabel("Setup")
        }
    }

    private var status: (text: String, color: Color) {
        if let problem = link.problem ?? model.panelProblem ?? sensors.problem { return (problem, .orange) }
        switch link.state {
        case .idle: return ("Not connected", .secondary)
        case .scanning: return ("Looking for your backpack", .secondary)
        case .connecting: return ("Connecting to \(link.name)", .secondary)
        case .reconnecting: return ("Lost \(link.name). Reconnecting", .orange)
        case .ready: return ("Live. You can lock your phone.", Color(RGB.hudGreen))
        }
    }

    private var brakeLight: some View {
        VStack(spacing: 14) {
            Toggle(isOn: $model.brakeLight) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Brake light").font(.headline)
                    Text("Flashes red over any screen when you slow down.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .tint(.red)
            Button("Test brake light") { model.testBrake() }
                .buttonStyle(CardButton())
        }
        .card()
    }
}

/// Settings for the screen that is selected.
struct ScreenOptions: View {
    @ObservedObject var model: HUDModel
    @ObservedObject var link: PanelLink
    let openSetup: () -> Void
    @State private var photo: PhotosPickerItem?
    @State private var choosingFile = false
    @FocusState private var typing: Bool

    var body: some View {
        switch model.mode {
        case .speed: InkPicker(ink: $model.ink).card()
        case .song, .both:
            song.card()
            InkPicker(ink: $model.ink).card()
        case .text:
            text.card()
            InkPicker(ink: $model.ink).card()
        case .gif: gif.card()
        case .qr: qr.card()
        }
    }

    private var song: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Song from", selection: $model.source) {
                ForEach(SongSource.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if let song = model.song {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.headline)
                    if !song.artist.isEmpty { Text(song.artist).foregroundStyle(.secondary) }
                }
            }
            if !model.songStatus.isEmpty {
                Text(model.songStatus).font(.subheadline).foregroundStyle(.secondary)
            }
            if model.songNeedsSetup {
                Button("Open Setup", action: openSetup).buttonStyle(CardButton())
            }
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your text").font(.headline)
            TextField("HELLO", text: $model.text)
                .focused($typing)
                .submitLabel(.done)
                .onSubmit { typing = false }
                .field()
            Text("Up to 5 letters stays still. Longer text scrolls.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var gif: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("GIF on the backpack").font(.headline)
                Text("Choosing a new one replaces everything saved on the backpack, including the cat.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            switch model.upload {
            case .preparing:
                ProgressView("Getting it ready")
            case .sending(let part):
                ProgressView("Sending to the backpack", value: part)
            case .none, .failed:
                if case .failed(let problem) = model.upload {
                    Text(problem).font(.subheadline).foregroundStyle(.orange)
                }
                HStack(spacing: 12) {
                    PhotosPicker("From Photos", selection: $photo, matching: .images,
                                 preferredItemEncoding: .current)
                    Button("From Files") { choosingFile = true }
                }
                .buttonStyle(CardButton())
                .disabled(link.state != .ready)
                if link.state != .ready {
                    Text("Connect the backpack to send a GIF.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: photo) { item in
            guard let item else { return }
            photo = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await model.upload(data)
                } else {
                    model.reportUnreadableFile()
                }
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.gif, .image]) { result in
            guard case .success(let url) = result else { return }
            let allowed = url.startAccessingSecurityScopedResource()
            defer { if allowed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                model.reportUnreadableFile()
                return
            }
            Task { await model.upload(data) }
        }
    }

    private var qr: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("QR link").font(.headline)
            TextField(HUDModel.defaultLink, text: $model.qrLink)
                .focused($typing)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { typing = false }
                .field()
            Text(model.qrProblem ?? "Leave it empty to show your Linktree.")
                .font(.subheadline)
                .foregroundStyle(model.qrProblem == nil ? Color.secondary : .orange)
        }
    }
}

/// Always at the bottom: connect, choose a backpack, or disconnect.
struct ConnectBar: View {
    @ObservedObject var model: HUDModel
    @ObservedObject var link: PanelLink

    var body: some View {
        VStack(spacing: 10) {
            switch link.state {
            case .idle:
                Button("Connect backpack") { link.scan() }
                    .buttonStyle(CardButton(fill: Color(RGB.hudGreen), ink: .black))
            case .scanning:
                ForEach(link.found) { item in
                    Button("Connect to \(item.name)") { model.connect(item) }
                        .buttonStyle(CardButton(fill: Color(RGB.hudGreen), ink: .black))
                }
                if link.found.isEmpty { ProgressView().padding(.vertical, 6) }
                Button("Cancel") { link.stopScan() }.buttonStyle(CardButton())
            case .connecting, .reconnecting:
                disconnect("Cancel")
            case .ready:
                disconnect("Disconnect")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func disconnect(_ title: String) -> some View {
        Button(title) { Task { await model.disconnect() } }
            .buttonStyle(CardButton())
            .disabled(model.disconnecting)
    }
}

struct CardButton: ButtonStyle {
    var fill = Color.white.opacity(0.12)
    var ink = Color.white
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(fill, in: RoundedRectangle(cornerRadius: 14))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}

extension Color {
    static let appBackground = Color(red: 0.06, green: 0.065, blue: 0.075)
    static let card = Color(red: 0.115, green: 0.12, blue: 0.135)
}

private extension View {
    func card() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 18))
    }

    func field() -> some View {
        padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }
}
