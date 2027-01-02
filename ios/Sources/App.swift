import SwiftUI

@main
struct PulseApp: App {
    @State private var player = PlayerModel()

    init() {
        ArabicFont.register()
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)      // covers stay cached between launches
        Look.shared.follow(accent: UserDefaults.standard.string(forKey: "accent") ?? "#00c7d9")
        Look.shared.dressTitles(launching: true)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-pulse-demo") {          // for the hold test: songs on Home without any network
            player.lib.clearHistory()
            for t in player.lib.likes { _ = player.lib.toggleLike(t) }
            for n in (1...12).reversed() { player.lib.addHistory(Track(id: "demo\(n)", title: "Song \(n)", artist: "Artist \(n)", seconds: 200)) }
        }
        if ProcessInfo.processInfo.arguments.contains("-pulse-showcase") { Showcase.fill(player.lib) }
        #endif
    }
    @State private var engine = EngineHost.shared
    @State private var sync = PulseAccountStore()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("theme") private var theme = 0              // 0 dark, 1 light, 2 follow the phone
    @AppStorage("accent") private var accentHex = "#00c7d9"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(player)
                .environment(player.time)
                .environment(engine)
                .environment(sync)
                .background(EngineView().frame(width: 1, height: 1).opacity(0.01).allowsHitTesting(false))
                .preferredColorScheme(theme == 0 ? .dark : theme == 1 ? .light : nil)
                .tint(accentHex == "art" ? (player.artAccent ?? Theme.pulse) : Color(hex: accentHex))
                .accentColor(accentHex == "art" ? (player.artAccent ?? Theme.pulse) : Color(hex: accentHex))
                .onAppear {
                    sync.attach(library: player.lib)
                    if sync.isSignedIn { sync.startPolling() }
                }
                .onChange(of: accentHex) { _, hex in Look.shared.follow(accent: hex) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Lines.shared.wake()                      // the connection to YouTube is open before you ask for anything
                        if sync.isSignedIn { sync.startPolling() }
                    } else if phase == .background {
                        sync.stopPolling()
                    }
                }
        }
    }
}

struct RootView: View {
    @Environment(PlayerModel.self) private var player
    @Environment(EngineHost.self) private var engine
    @Environment(PulseAccountStore.self) private var sync
    @State private var showNow = false
    #if DEBUG
    @State private var debugSettings = ProcessInfo.processInfo.arguments.contains { $0 == "-pulse-open-settings" || $0 == "-pulse-open-appearance" }
    @State private var debugAccount = ProcessInfo.processInfo.arguments.contains("-pulse-open-account")
    #endif
    @State private var newName = ""
    @State private var renameText = ""
    @State private var router = TabRouter()

    var body: some View {
        @Bindable var player = player
        tabs
        .environment(router)
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains(where: { ["-pulse-search", "-pulse-artist", "-pulse-open"].contains($0) }) { router.tab = TabRouter.search } }
        .task {
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-pulse-tab"), i + 1 < args.count, let n = Int(args[i + 1]) { router.tab = n }
            if args.contains("-pulse-flip") {                   // the other theme, changed while the app is open
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                Look.shared.choose(talyo: !Look.talyo)
            }
        }
        #endif
        .task {                                        // once things are calm, the faces for the Stats tab
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if Task.isCancelled { return }
            let eng = engine
            await ArtistImages.shared.warmUp(player.lib.topArtistNames(limit: 20)) { await eng.artists($0) }
        }
        .animation(.easeOut(duration: 0.25), value: player.hasTrack)
        .overlay(alignment: .top) { Toast() }
        .alert("New playlist", isPresented: $player.naming) {
            TextField("Name", text: $newName)
            Button("Create") { player.createPlaylist(named: newName); newName = "" }
            Button("Cancel", role: .cancel) { player.cancelPlaylist(); newName = "" }
        }
        .alert("Rename playlist", isPresented: Binding(get: { player.renaming != nil }, set: { if !$0 { player.renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") { if let id = player.renaming { player.lib.rename(id, to: renameText) }; player.renaming = nil }
            Button("Cancel", role: .cancel) { player.renaming = nil }
        }
        .onChange(of: player.renaming) { _, id in
            if let id = id { renameText = player.lib.playlist(id)?.name ?? "" }
        }
        .animation(.easeOut(duration: 0.25), value: player.message)
        .sheet(item: $player.shareItem) { item in ShareSheet(url: item.url).ignoresSafeArea() }
        .sheet(isPresented: $showNow) {
            NowPlayingView()
                .environment(player)
                .environment(player.time)
                .environment(router)
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(38)
        }
        #if DEBUG
        .sheet(isPresented: $debugSettings) {
            SettingsView().environment(player).environment(engine).environment(sync)
        }
        .sheet(isPresented: $debugAccount) {
            PulseAccountView().environment(sync).environment(player)
        }
        #endif
    }

    /// iOS 26: the Liquid Glass tab bar, with the mini player docked above it and Search as its own round tab.
    @ViewBuilder
    private var tabs: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { glassTabs } else { classicTabs }
        #else
        classicTabs
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var glassTabs: some View {
        TabView(selection: $router.tab) {
            Tab("Home", systemImage: "house.fill", value: 0) { HomeView() }
            Tab("Mix", systemImage: "dot.radiowaves.left.and.right", value: 1) { MixView() }
            Tab("Library", systemImage: "square.stack.fill", value: 3) { LibraryView() }
            Tab("Stats", systemImage: "chart.bar.fill", value: 4) { AnalyticsView() }
            Tab("Search", systemImage: "magnifyingglass", value: TabRouter.search, role: .search) { ExploreView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory { AccessoryPlayer(open: { showNow = true }) }
    }
    #endif

    /// Before iOS 26: the standard tab bar with a floating glass mini player above it.
    private var classicTabs: some View {
        TabView(selection: $router.tab) {
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }.tag(0)
            MixView()
                .tabItem { Label("Mix", systemImage: "dot.radiowaves.left.and.right") }.tag(1)
            LibraryView()
                .tabItem { Label("Library", systemImage: "square.stack.fill") }.tag(3)
            AnalyticsView()
                .tabItem { Label("Stats", systemImage: "chart.bar.fill") }.tag(4)
            ExploreView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(TabRouter.search)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if player.hasTrack {                            // nothing has played yet: no mini player
                MiniPlayer(open: { showNow = true })
                    .padding(.horizontal, 10)
                    .padding(.bottom, 54)                   // sits just above the tab bar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}

struct Toast: View {
    @Environment(PlayerModel.self) private var player
    var body: some View {
        if let m = player.message {
            Text(m)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassCapsule()
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
