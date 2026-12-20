import SwiftUI
import SteveCore

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case assistant
    case customize
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .assistant: return "Steve"
        case .customize: return "Customize"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .assistant: return "sparkles"
        case .customize: return "paintpalette"
        case .settings: return "gearshape"
        }
    }

    /// Debug builds honor `-steve.initialTab <assistant|customize|settings>` through
    /// the UserDefaults argument domain; release builds always start on Assistant.
    static var initial: AppSection {
        #if DEBUG
        if let rawValue = UserDefaults.standard.string(forKey: "steve.initialTab"),
           let section = AppSection(rawValue: rawValue) {
            return section
        }
        #endif
        return .assistant
    }
}

struct RootView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppSection = .initial
    @State private var showOnboarding = false

    var body: some View {
        Group {
            #if os(macOS)
            NavigationSplitView {
                List(AppSection.allCases, selection: $selection) { section in
                    Label(section.title, systemImage: section.systemImage)
                        .tag(section)
                }
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
                .listStyle(.sidebar)
            } detail: {
                detailView(for: selection)
            }
            #else
            TabView(selection: $selection) {
                AssistantView()
                    .tabItem { Label("Steve", systemImage: "sparkles") }
                    .tag(AppSection.assistant)
                CustomizationStudioView()
                    .tabItem { Label("Customize", systemImage: "paintpalette") }
                    .tag(AppSection.customize)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
                    .tag(AppSection.settings)
            }
            .tint(SteveTheme.purple)
            #endif
        }
        .preferredColorScheme(.dark)
        .tint(SteveTheme.purple)
        .task {
            await services.bootstrap()
            if !services.onboardingComplete {
                showOnboarding = true
            }
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView {
                showOnboarding = false
                services.completeOnboarding()
            }
            #if os(macOS)
            .frame(minWidth: 520, minHeight: 640)
            #endif
        }
        .onOpenURL { url in
            handle(url: url)
        }
        .onChange(of: scenePhase) { _, newPhase in
            services.handleScenePhase(newPhase)
        }
    }

    @ViewBuilder
    private func detailView(for section: AppSection) -> some View {
        switch section {
        case .assistant:
            AssistantView()
        case .customize:
            CustomizationStudioView()
        case .settings:
            SettingsView()
        }
    }

    private func handle(url: URL) {
        #if DEBUG
        if services.isUITestMode, let transcript = Self.uiTestWakeTranscript(from: url) {
            services.assistant.handleWakeWordTranscriptForTesting(transcript)
            return
        }
        #endif
        if let prompt = SteveSharedStorage.prompt(from: url) {
            services.assistant.send(prompt: prompt)
        } else if SteveSharedStorage.isOpenRequest(url) {
            services.assistant.startListening()
        } else if let item = SteveSharedStorage.ingestItem(from: url) {
            services.assistant.ingest(item)
        }
    }

    #if DEBUG
    /// UI-test-only route that injects a wake-word transcript (for barge-in tests).
    private static func uiTestWakeTranscript(from url: URL) -> String? {
        guard url.scheme == "steve", url.host == "uitest", url.path == "/wake" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        return components?.queryItems?.first(where: { $0.name == "text" })?.value
    }
    #endif
}
