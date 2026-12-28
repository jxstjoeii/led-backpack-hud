import SwiftUI

/// Draws a panel picture as round LEDs.
struct LEDs: View {
    let frame: Frame
    var ink: Ink = .solid(.hudGreen)

    var body: some View {
        Canvas { context, size in
            let dot = size.width / CGFloat(Frame.size)
            // Gaps between tiny dots only make a small picture dim.
            let gap: CGFloat = dot < 2 ? 0 : 0.06
            var lit = Array(repeating: Path(), count: Ink.bands.count)
            for y in 0..<Frame.size {
                for x in 0..<Frame.size where frame[x, y] {
                    let spot = CGRect(x: (CGFloat(x) + gap) * dot, y: (CGFloat(y) + gap) * dot,
                                              width: dot * (1 - 2 * gap), height: dot * (1 - 2 * gap))
                    if gap == 0 { lit[Ink.band(at: x)].addRect(spot) } else { lit[Ink.band(at: x)].addEllipse(in: spot) }
                }
            }
            for (band, path) in lit.enumerated() {
                switch ink {
                case .solid(let color): context.fill(path, with: .color(Color(color)))
                case .rainbow: context.fill(path, with: .color(Color(Ink.bands[band])))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The picture the backpack is showing, live.
struct PanelPreview: View {
    let model: HUDModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.08)) { timeline in
            picture(at: timeline.date)
        }
        .aspectRatio(1, contentMode: .fit)
        .padding(10)
        .background(.black, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.14)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Backpack preview: \(model.mode.name)")
    }

    @ViewBuilder private func picture(at date: Date) -> some View {
        switch model.content {
        case .solid(let color):
            LEDs(frame: Frame(lit: true), ink: .solid(color))
        case .picture(let frame, let ink):
            LEDs(frame: frame, ink: ink)
        case .storedClip:
            StoredClip(clip: model.clip, date: date)
        }
    }
}

/// The GIF sent from this phone. The app cannot read back one that was
/// already on the backpack, so that shows as a play symbol.
struct StoredClip: View {
    let clip: PanelClip?
    var date = Date(timeIntervalSinceReferenceDate: 0)

    var body: some View {
        Group {
            if let clip {
                Image(decorative: clip.image(at: date.timeIntervalSinceReferenceDate), scale: 1)
                    .interpolation(.none)
                    .resizable()
            } else {
                LEDs(frame: Self.playSymbol)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private static let playSymbol: Frame = {
        var frame = Frame()
        for row in 0..<32 {
            frame.fill(x: 20, y: 16 + row, width: 2 * min(row, 31 - row) + 2, height: 1)
        }
        return frame
    }()
}

/// One screen the backpack can show, drawn as it will look.
struct ScreenButton: View {
    let mode: PanelMode
    @ObservedObject var model: HUDModel

    private var selected: Bool { model.mode == mode }

    var body: some View {
        Button {
            model.mode = mode
        } label: {
            VStack(spacing: 8) {
                thumbnail
                    .frame(height: 68)
                    .opacity(selected ? 1 : 0.65)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(.black, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(selected ? Color(RGB.hudGreen) : .white.opacity(0.14),
                                          lineWidth: selected ? 2.5 : 1)
                    )
                Text(mode.name)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var thumbnail: some View {
        switch mode {
        case .speed: LEDs(frame: .speed(24), ink: model.ink)
        case .song: LEDs(frame: .song(title: "SONG", artist: "ARTIST", time: 0), ink: model.ink)
        case .both: LEDs(frame: .speedAndSong(24, line: "SONG", time: 0), ink: model.ink)
        case .text: LEDs(frame: .text("ABC", time: 0), ink: model.ink)
        case .gif: StoredClip(clip: model.clip)
        case .qr: LEDs(frame: model.qrFrame ?? Frame())
        }
    }
}
