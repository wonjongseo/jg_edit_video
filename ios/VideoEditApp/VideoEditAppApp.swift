import SwiftUI

@main
struct VideoEditAppApp: App {
    @StateObject private var library = ProjectLibrary()
    @AppStorage("appearanceMode") private var appearanceMode = "dark"

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(library)
                .preferredColorScheme(colorScheme)
        }
    }

    private var colorScheme: ColorScheme? {
        switch appearanceMode {
        case "light": .light
        case "system": nil
        default: .dark
        }
    }
}
