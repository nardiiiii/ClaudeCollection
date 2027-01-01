import SwiftUI

@main
struct NativeApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup { RootView().environment(model) }
    }
}
