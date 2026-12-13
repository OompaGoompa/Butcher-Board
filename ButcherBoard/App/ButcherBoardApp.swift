import SwiftUI

@main
struct ButcherBoardApp: App {
    @StateObject private var content = ContentStore()
    @StateObject private var settings = AppSettings()
    @StateObject private var media = MediaStore()
    @StateObject private var sheets = CutSheetStore()
    @StateObject private var cuttingTests = CuttingTestStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(content)
                .environmentObject(settings)
                .environmentObject(media)
                .environmentObject(sheets)
                .environmentObject(cuttingTests)
                .tint(Theme.accent)
        }
    }
}

/// Launch arguments used for automated screenshots, e.g. `-openAnimal beef -selectPart rib -xray`.
enum LaunchArgs {
    static let args = ProcessInfo.processInfo.arguments
    static func value(_ key: String) -> String? {
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    static func has(_ key: String) -> Bool { args.contains(key) }
}

enum Theme {
    static let accent = Color(red: 0.70, green: 0.18, blue: 0.20)
    static let card = Color(.secondarySystemBackground)
}

struct RootView: View {
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var tab = Int(LaunchArgs.value("-tab") ?? "") ?? 0

    var body: some View {
        TabView(selection: $tab) {
            AnimalsHomeView()
                .tabItem { Label("Animals", systemImage: "cube.transparent") }
                .tag(0)
            LibraryView()
                .tabItem { Label("Cuts", systemImage: "list.bullet.rectangle") }
                .tag(1)
            MediaLibraryView()
                .tabItem { Label("My Media", systemImage: "photo.on.rectangle") }
                .tag(2)
            SafetyView()
                .tabItem { Label("Safety", systemImage: "checkmark.shield") }
                .tag(3)
            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
                .tag(4)
        }
        .onAppear {
            if let s = LaunchArgs.value("-standard"), let std = CutStandard(rawValue: s) { settings.standard = std }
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
