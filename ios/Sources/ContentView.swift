import SwiftUI

struct ContentView: View {
    @ObservedObject var model: HUDModel
    @ObservedObject var link: PanelLink
    @ObservedObject var sensors: RideSensors
    @State private var showSetup = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PanelPreview(model: model)
                        .frame(maxWidth: 260)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                    Picker("Show", selection: $model.mode) {
                        ForEach(PanelMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    connection
                } footer: {
                    if let problem = link.problem ?? model.panelProblem ?? sensors.problem {
                        Text(problem).foregroundStyle(.orange)
                    } else if link.state == .ready {
                        Text("You can lock your phone now. Don't swipe the app closed, because that stops the panel.")
                    }
                }

                Section("Song") {
                    Picker("Source", selection: $model.source) {
                        ForEach(SongSource.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if model.source == .text {
                        TextField("Text to scroll", text: $model.text)
                    } else {
                        if let song = model.song { Text(song) }
                        if !model.songStatus.isEmpty {
                            Text(model.songStatus).foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Brake light") {
                    Toggle("Flash red when I slow down", isOn: $model.brakeLight)
                    Button("Test brake light") { model.testBrake() }
                    Button("Flash green") { model.flashGreen() }
                }
            }
            .navigationTitle("Backpack")
            .toolbar {
                Button("Setup") { showSetup = true }
            }
            .sheet(isPresented: $showSetup) {
                SetupView(model: model, spotify: model.spotify)
                    .preferredColorScheme(.dark)
            }
        }
    }

    @ViewBuilder private var connection: some View {
        switch link.state {
        case .idle:
            Button("Connect backpack") { link.scan() }
        case .scanning:
            ForEach(link.found) { item in
                Button(item.name) { model.connect(item) }
            }
            HStack {
                ProgressView()
                Text(link.found.isEmpty ? "Looking for a YS backpack" : "Tap your backpack")
                    .foregroundStyle(.secondary)
            }
            Button("Cancel") { link.stopScan() }
        case .connecting:
            waiting("Connecting to \(link.name)")
        case .reconnecting:
            waiting("Lost \(link.name). Reconnecting")
        case .ready:
            LabeledContent(link.name, value: "Live")
            disconnectButton("Disconnect")
        }
    }

    @ViewBuilder private func waiting(_ message: String) -> some View {
        HStack {
            ProgressView()
            Text(message).foregroundStyle(.secondary)
        }
        disconnectButton("Cancel")
    }

    private func disconnectButton(_ title: String) -> some View {
        Button(title, role: .destructive) { Task { await model.disconnect() } }
            .disabled(model.disconnecting)
    }
}

/// The same picture the panel gets.
struct PanelPreview: View {
    let model: HUDModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { timeline in
            Canvas { context, size in
                _ = timeline.date
                let dot = size.width / CGFloat(Frame.size)
                switch model.content {
                case .solid(let color):
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(color)))
                case .picture(let frame):
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                    var lit = Path()
                    for y in 0..<Frame.size {
                        for x in 0..<Frame.size where frame[x, y] {
                            lit.addRect(CGRect(x: CGFloat(x) * dot, y: CGFloat(y) * dot,
                                               width: dot * 0.9, height: dot * 0.9))
                        }
                    }
                    context.fill(lit, with: .color(Color(RGB.hudGreen)))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Backpack panel preview")
    }
}
