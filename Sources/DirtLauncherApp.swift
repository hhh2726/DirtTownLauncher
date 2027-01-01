import SwiftUI

@main
struct DirtLauncherApp: App {
    @StateObject private var store = GameStore()

    init() {
        // 内部将原生游戏引擎合并进同一 IPA 时，在此处注册内核直启回调：
        // GameCoreBridge.register { game, contentURL, configURL in ... }
    }

    var body: some Scene {
        WindowGroup {
            GameListView()
                .environmentObject(store)
        }
    }
}
