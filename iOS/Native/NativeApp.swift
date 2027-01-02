import SwiftUI

@main
struct NativeApp: App {
    @State private var model: AppModel
#if NOTICE_TRIAL
    @UIApplicationDelegateAdaptor(TrialDelegate.self) private var trial
#endif

    /// Made here and not when the window appears: a touch on a notification may be what opens the app.
    init() { _model = State(initialValue: AppModel()) }

    var body: some Scene {
        WindowGroup { RootView().environment(model) }.commands { Keys(model: model) }
    }
}
