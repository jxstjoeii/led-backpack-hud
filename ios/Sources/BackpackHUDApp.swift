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
