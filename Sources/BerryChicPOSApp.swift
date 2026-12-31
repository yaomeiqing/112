import SwiftUI

@main
struct BerryChicPOSApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var loggedIn = APIClient.shared.isLoggedIn
    @State private var notice = ""

    var body: some View {
        TabView {
            if loggedIn {
                OrderView()
                    .tabItem { Label("开单", systemImage: "doc.text.fill") }
                StockView()
                    .tabItem { Label("库存", systemImage: "square.stack.3d.up.fill") }
                NewStyleView()
                    .tabItem { Label("拍新款", systemImage: "camera.fill") }
                LabelView()
                    .tabItem { Label("打标签", systemImage: "tag.fill") }
                SettingsView(loggedIn: $loggedIn)
                    .tabItem { Label("设置", systemImage: "gearshape.fill") }
            } else {
                SettingsView(loggedIn: $loggedIn)
                    .tabItem { Label("登录", systemImage: "gearshape.fill") }
            }
        }
        .accentColor(Color(red: 0.09, green: 0.37, blue: 0.65))
        .onAppear {
            if loggedIn && APIClient.shared.isOnline {
                Task { @MainActor in _ = await SyncEngine.shared.sync() }
            }
        }
    }
}
