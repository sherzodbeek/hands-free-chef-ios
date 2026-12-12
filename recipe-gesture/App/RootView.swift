import SwiftUI

/// Two tabs: the recipe reader and the smart kitchen. Keeps the kitchen-hub connection open
/// while the app is in the foreground.
struct RootView: View {
    @Environment(SmartHomeService.self) private var smartHome
    @Environment(BrokerSettings.self) private var brokerSettings
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = RootView.initialTab

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Recipes", systemImage: "book.pages", value: 0) {
                RecipeListView()
            }
            Tab("Kitchen", systemImage: "house", value: 1) {
                SmartKitchenView()
            }
        }
        .task { await runServiceClock() }
        .onAppear(perform: configureBrokerFromLaunchEnvironment)
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                // Only (re)start when idle. Becoming active also happens when Control Center or a
                // system prompt (e.g. Local Network permission) closes; restarting then would cut
                // a connection attempt short. A failed login waits for new settings.
                switch smartHome.status {
                case .notConfigured, .disconnected:
                    smartHome.connect(settings: brokerSettings)
                default:
                    break
                }
            case .background:
                // iOS suspends the app soon after; close the connection cleanly instead.
                smartHome.disconnect()
            default:
                break
            }
        }
    }

    /// DEBUG only, for simulator tests and screenshots: `HFC_BROKER_HOST=127.0.0.1` and
    /// `HFC_BROKER_PASSWORD=…` configure the hub without typing.
    private func configureBrokerFromLaunchEnvironment() {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let host = environment["HFC_BROKER_HOST"] {
            brokerSettings.autoDiscover = false
            brokerSettings.host = host
            brokerSettings.port = BrokerSettings.defaultTLSPort
            brokerSettings.useTLS = true
        }
        if let password = environment["HFC_BROKER_PASSWORD"] {
            try? brokerSettings.setPassword(password)
        }
        if environment["HFC_BROKER_HOST"] != nil || environment["HFC_BROKER_PASSWORD"] != nil {
            smartHome.connect(settings: brokerSettings)
        }
        #endif
    }

    /// DEBUG only: `HFC_TAB=kitchen` opens the Kitchen tab on launch.
    private static var initialTab: Int {
        #if DEBUG
        if ProcessInfo.processInfo.environment["HFC_TAB"] == "kitchen" { return 1 }
        #endif
        return 0
    }

    /// Expires unconfirmed device commands.
    private func runServiceClock() async {
        while !Task.isCancelled {
            smartHome.tick()
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
        }
    }
}
