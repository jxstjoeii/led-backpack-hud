import SwiftUI
import UIKit

struct SetupView: View {
    @ObservedObject var model: HUDModel
    @ObservedObject var spotify: Spotify
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    plainField("Spotify Client ID", text: $model.clientID)
                    Button(copied ? "Copied" : "Copy redirect URI") {
                        UIPasteboard.general.string = Spotify.redirectURI
                        copied = true
                    }
                    if spotify.signedIn {
                        Button("Sign out of Spotify", role: .destructive) { model.signOutOfSpotify() }
                    } else {
                        Button("Sign in to Spotify") { Task { await model.signInToSpotify() } }
                            .disabled(model.clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let problem = model.signInProblem {
                        Text(problem).foregroundStyle(.orange)
                    }
                } header: {
                    Text("Spotify")
                } footer: {
                    Text("Use the same Client ID as the web page. In the Spotify developer dashboard, add this redirect URI to that app: \(Spotify.redirectURI)")
                }

                Section("Last.fm") {
                    plainField("Username", text: $model.lastFmUser)
                    plainField("API key", text: $model.lastFmKey)
                }

                Section {
                    plainField(HUDModel.defaultLink, text: $model.qrLink)
                        .keyboardType(.URL)
                } header: {
                    Text("QR link")
                } footer: {
                    Text(model.qrProblem ?? "Leave this empty to show your Linktree. Links up to about 50 characters scan best.")
                }
            }
            .navigationTitle("Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { dismiss() }
            }
            .onDisappear { model.restartSongs() }
        }
    }

    private func plainField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}
