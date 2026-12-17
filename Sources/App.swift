import SwiftUI
@main struct TeusStandaloneApp: App {
    var body: some Scene {
        WindowGroup { LicenseGateCloudflare { Home() }.preferredColorScheme(.dark) }
    }
}
struct Home: View {
    @Environment(\.licenseActiveUsers) private var count
    @State private var chat = false
    @State private var ai = false
    var body: some View {
        VStack(spacing: 24) {
            TeusActiveUsersBadge(count: count)
            FilesView()
            Button("Chat global") { chat = true }.buttonStyle(.borderedProminent)
            Button("Chat IA") { ai = true }.buttonStyle(.borderedProminent)
        }.tint(.red).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
        .fullScreenCover(isPresented: $chat) { TeusChatView() }
        .fullScreenCover(isPresented: $ai) { VStack { Button("Fechar") { ai = false }.padding(); ChatGPTHomeView() } }
    }
}
