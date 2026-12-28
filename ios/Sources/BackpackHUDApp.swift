import SwiftUI

@main
struct BackpackHUDApp: App {
    @StateObject private var model = HUDModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model, link: model.link, sensors: model.sensors)
                .preferredColorScheme(.dark)
                .tint(Color(RGB.hudGreen))
        }
    }
}

extension Color {
    init(_ color: RGB) {
        self.init(red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255)
    }
}
