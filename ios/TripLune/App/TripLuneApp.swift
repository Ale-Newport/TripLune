import SwiftData
import SwiftUI

@main
struct TripLuneApp: App {
    @State private var appState = AppState()
    private let container: ModelContainer

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)  // images & maps stay available offline
        let args = ProcessInfo.processInfo.arguments
        container = Store.sharedContainer(inMemory: args.contains("-uiTesting"))
        if args.contains("-seedDemoToday") {
            DemoData.seed(into: container.mainContext, markOnboarded: true, startingIn: 0)  // a trip in progress
        } else if args.contains("-seedDemo") {
            DemoData.seed(into: container.mainContext, markOnboarded: true)
        } else if args.contains("-skipOnboarding") {
            Store.profile(in: container.mainContext).onboardingCompleted = true
        }
        #if DEBUG
        // UI tests / demos against a local development server: `-devSignIn <handle>` (dev servers only).
        if let i = args.firstIndex(of: "-devSignIn"), args.indices.contains(i + 1) {
            let handle = args[i + 1]
            Task { _ = await AuthService.shared.devSignIn(handle: handle, name: handle.capitalized) }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .onOpenURL { appState.handle(url: $0) }
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [TravelerProfile]
    @State private var showOnboarding = false
    #if DEBUG
    @State private var livePriceFixture: LivePriceRequest?
    #endif

    var body: some View {
        @Bindable var appState = appState
        TabView(selection: $appState.tab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) { HomeView() }
            Tab("Explore", systemImage: "safari.fill", value: AppTab.explore) { ExploreView() }
            Tab("Trips", systemImage: "suitcase.fill", value: AppTab.trips) { TripsView() }
            Tab("Assistant", systemImage: "sparkles", value: AppTab.assistant) { AssistantView() }
            Tab("Profile", systemImage: "person.crop.circle.fill", value: AppTab.profile) { ProfileView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay(alignment: .top) { ToastView() }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView { showOnboarding = false }
        }
        .onAppear {
            showOnboarding = !(profiles.first?.onboardingCompleted ?? false)
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-livePriceFixture"), args.indices.contains(i + 1) {
                Task {
                    try? await Task.sleep(for: .seconds(1.5))  // let the dev sign-in finish
                    livePriceFixture = LivePriceFixtures.request(args[i + 1])
                }
            }
            #endif
        }
        #if DEBUG
        .sheet(item: $livePriceFixture) { LivePriceBrowser(request: $0) }
        #endif
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await SyncEngine.shared.sync(context) }
                WidgetBridge.refresh(context: context)
            }
        }
    }
}

struct ToastView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let toast = appState.toast {
            Label(toast.text, systemImage: toast.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(toast.isError ? Lune.danger : .primary)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .luneGlass(radius: 22)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(toast.id)
                .task(id: toast.id) {
                    try? await Task.sleep(for: .seconds(2.6))
                    withAnimation(.spring) { if appState.toast == toast { appState.toast = nil } }
                }
                .accessibilityAddTraits(.isStaticText)
        }
    }
}
