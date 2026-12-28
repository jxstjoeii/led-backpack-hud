import SwiftUI
import UIKit

/// The color of the speed, song, and text screens.
enum Ink: Equatable {
    case solid(RGB)
    case rainbow

    /// The panel takes one color per packet, so a rainbow is six bands
    /// across the panel. More bands would make scrolling jumpy.
    static let bands = [
        RGB(r: 255, g: 0, b: 0), RGB(r: 255, g: 110, b: 0), RGB(r: 255, g: 230, b: 0),
        RGB(r: 0, g: 255, b: 60), RGB(r: 0, g: 120, b: 255), RGB(r: 190, g: 0, b: 255),
    ]

    static let presets: [(name: String, color: RGB)] = [
        ("Green", .hudGreen),
        ("White", RGB(r: 255, g: 255, b: 255)),
        ("Yellow", RGB(r: 255, g: 220, b: 0)),
        ("Orange", RGB(r: 255, g: 100, b: 0)),
        ("Pink", RGB(r: 255, g: 40, b: 140)),
        ("Purple", RGB(r: 170, g: 40, b: 255)),
        ("Blue", RGB(r: 0, g: 110, b: 255)),
    ]

    static func band(at x: Int) -> Int { x * bands.count / Frame.size }

    var saved: String {
        switch self {
        case .rainbow: return "rainbow"
        case .solid(let c): return String(format: "%02x%02x%02x", c.r, c.g, c.b)
        }
    }

    init(saved: String?) {
        if saved == "rainbow" {
            self = .rainbow
        } else if let saved, saved.count == 6, let value = UInt32(saved, radix: 16) {
            self = .solid(RGB(r: UInt8(value >> 16), g: UInt8(value >> 8 & 0xff), b: UInt8(value & 0xff)))
        } else {
            self = .solid(.hudGreen)
        }
    }
}

extension Color {
    init(_ color: RGB) {
        self.init(red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255)
    }
}

extension RGB {
    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: nil)
        func byte(_ value: CGFloat) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
        self.init(r: byte(r), g: byte(g), b: byte(b))
    }
}

/// Swatches for the ready-made colors, rainbow, and any other color.
struct InkPicker: View {
    @Binding var ink: Ink

    private let columns = [GridItem(.adaptive(minimum: 44), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Color").font(.headline)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                swatch("Rainbow", .rainbow, AnyShapeStyle(
                    LinearGradient(colors: Ink.bands.map { Color($0) }, startPoint: .leading, endPoint: .trailing)))
                ForEach(Ink.presets, id: \.name) { preset in
                    swatch(preset.name, .solid(preset.color), AnyShapeStyle(Color(preset.color)))
                }
                ColorPicker("Any color", selection: custom, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 44, height: 44)
            }
        }
    }

    private var custom: Binding<Color> {
        Binding {
            if case .solid(let color) = ink { return Color(color) }
            return .white
        } set: { ink = .solid(RGB($0)) }
    }

    private func swatch(_ name: String, _ value: Ink, _ fill: AnyShapeStyle) -> some View {
        Button { ink = value } label: {
            Circle()
                .fill(fill)
                .frame(width: 32, height: 32)
                .frame(width: 44, height: 44)
                .overlay(Circle().strokeBorder(.white, lineWidth: ink == value ? 2.5 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(ink == value ? .isSelected : [])
    }
}
