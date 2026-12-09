import SwiftUI

@main
struct ButcherBoardApp: App {
    @StateObject private var content = ContentStore()
    @StateObject private var settings = AppSettings()
    @StateObject private var media = MediaStore()
    @StateObject private var sheets = CutSheetStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(content)
                .environmentObject(settings)
                .environmentObject(media)
                .environmentObject(sheets)
                .tint(Theme.accent)
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.70, green: 0.18, blue: 0.20)
    static let card = Color(.secondarySystemBackground)
}

struct RootView: View {
    @EnvironmentObject var content: ContentStore

    var body: some View {
        TabView {
            AnimalsHomeView()
                .tabItem { Label("Animals", systemImage: "cube.transparent") }
            LibraryView()
                .tabItem { Label("Cuts", systemImage: "list.bullet.rectangle") }
            MediaLibraryView()
                .tabItem { Label("My Media", systemImage: "photo.on.rectangle") }
            SafetyView()
                .tabItem { Label("Safety", systemImage: "checkmark.shield") }
            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
        }
        .overlay(alignment: .top) {
            if !content.loadErrors.isEmpty {
                Text(content.loadErrors.joined(separator: "\n"))
                    .font(.caption2)
                    .padding(8)
                    .background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(.white)
                    .padding()
            }
        }
    }
}

/// Small standard picker used in toolbars.
struct StandardMenu: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        Menu {
            Picker("Cut names", selection: $settings.standard) {
                ForEach(CutStandard.allCases) { s in
                    Text("\(s.flag) \(s.label)").tag(s)
                }
            }
        } label: {
            Text(settings.standard.flag)
                .font(.title3)
                .accessibilityLabel("Cut names: \(settings.standard.label)")
        }
    }
}
