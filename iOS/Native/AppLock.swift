import LocalAuthentication
import SwiftUI

/// Asks for Face ID, Touch ID or the passcode before showing the content, and hides it in the app switcher.
@MainActor @Observable final class AppLock {
    /// The preference, saved in UserDefaults.
    private(set) var isOn: Bool
    /// True at launch if the lock is on, and after a long absence.
    private(set) var needsUnlock: Bool
    /// Hides the content in the app switcher; only ever true when the lock is on.
    private(set) var isCovered = false
    /// Why the last unlock failed; nil if it worked or the user just cancelled.
    private(set) var problem: String?

    private static let key = "isLocked"
    /// Why: a short absence (a call, a message) does not ask again.
    private static let grace = Duration.seconds(300)

    /// Why: ContinuousClock keeps running while the phone sleeps and cannot be changed by the user, unlike the date.
    @ObservationIgnored private var backgroundedAt: ContinuousClock.Instant?
    /// Why: while the Face ID sheet is up the scene is inactive, so a second request in the middle would ask twice.
    private var isAuthenticating = false
    /// Face ID can only be shown while the app is active.
    private(set) var isActive = false

    var isShown: Bool { needsUnlock || isCovered }

    init() {
        let on = UserDefaults.standard.bool(forKey: Self.key)
        isOn = on
        needsUnlock = on
    }

    func sceneChanged(_ phase: ScenePhase) {
        isActive = phase == .active
        switch phase {
        case .background:
            // Why: only the first moment counts, so that going inactive and back cannot restart the 5 minutes.
            if backgroundedAt == nil { backgroundedAt = ContinuousClock.now }
            if isOn { isCovered = true }
        case .inactive:
            if isOn { isCovered = true }
            // Why: checked here too, so that the content never flashes when coming back from the background.
            if isExpired { needsUnlock = true }
        case .active:
            isCovered = false
            if isExpired { needsUnlock = true }
            // Why: cleared only once the phase is active again, so the Face ID sheet does not count as a new absence.
            backgroundedAt = nil
        @unknown default:
            break
        }
    }

    func unlock() async {
        guard isOn, needsUnlock, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        switch await Self.authenticate("Sblocca ClaudeCollection") {
        case .success:
            needsUnlock = false
            problem = nil
            backgroundedAt = nil
        case .cancelled:
            problem = nil
        case .noPasscode:
            // Why: the lock is on but the passcode is gone, so the content must stay closed.
            problem = "Non c'è più un codice sull'iPhone, quindi l'app non si sblocca. Imposta di nuovo un codice in Impostazioni."
        case .failed(let why):
            problem = why
        }
    }

    /// Why: turning the lock on or off both need a recognition, so that nobody can change it with the phone in hand.
    func setOn(_ on: Bool) async -> String? {
        guard on != isOn, !isAuthenticating else { return nil }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let reason = on ? "Attiva il blocco di ClaudeCollection" : "Disattiva il blocco di ClaudeCollection"
        switch await Self.authenticate(reason) {
        case .success:
            isOn = on
            UserDefaults.standard.set(on, forKey: Self.key)
            if !on {
                needsUnlock = false
                isCovered = false
                backgroundedAt = nil
            }
            return nil
        case .cancelled:
            return nil
        case .noPasscode:
            return "Serve un codice sull'iPhone: impostalo in Impostazioni, poi riprova."
        case .failed(let why):
            return why
        }
    }

    /// Turns the lock off without asking: only for when no Mac is linked any more, since the phone then forgets its settings.
    func reset() {
        isOn = false
        needsUnlock = false
        isCovered = false
        problem = nil
        backgroundedAt = nil
        UserDefaults.standard.set(false, forKey: Self.key)
    }

    private var isExpired: Bool {
        guard isOn, let since = backgroundedAt else { return false }
        return ContinuousClock.now - since > Self.grace
    }

    private enum Outcome {
        case success
        case cancelled
        case noPasscode
        case failed(String)
    }

    private static func authenticate(_ reason: String) async -> Outcome {
        // Why: a new context each time, so that an earlier successful check can never be reused.
        let context = LAContext()
        var probe: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &probe) else {
            return probe.map { outcome(for: $0) } ?? .failed("Il riconoscimento non è disponibile su questo iPhone.")
        }
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return .success
        } catch {
            return outcome(for: error)
        }
    }

    private static func outcome(for error: Error) -> Outcome {
        switch LAError(_nsError: error as NSError).code {
        case .userCancel, .appCancel, .systemCancel:
            return .cancelled
        case .passcodeNotSet:
            return .noPasscode
        case .authenticationFailed:
            return .failed("Il riconoscimento non è riuscito. Riprova.")
        case .biometryLockout:
            return .failed("Face ID o Touch ID sono bloccati: usa il codice dell'iPhone, poi riprova.")
        default:
            return .failed("Il riconoscimento non è riuscito. Riprova.")
        }
    }
}

/// Covers the content while the lock is on, and asks for the recognition when it is needed.
struct LockView: View {
    let lock: AppLock
    /// Why: the request is made once per lock. A cancelled prompt must not come back by itself, because the sheet itself changes the scene phase.
    @State private var asked = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "lock.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    if lock.needsUnlock {
                        Text("ClaudeCollection è bloccata")
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                        if let problem = lock.problem {
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .multilineTextAlignment(.center)
                        }
                        Button("Sblocca") {
                            Task { await lock.unlock() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }
                .padding(24)
                .frame(maxWidth: 480, minHeight: proxy.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onAppear(perform: askIfNeeded)
        .onChange(of: lock.isActive) { askIfNeeded() }
        .onChange(of: lock.needsUnlock) { _, needs in
            if needs { askIfNeeded() } else { asked = false }
        }
    }

    /// Why: otherwise the user presses "Sblocca".
    private func askIfNeeded() {
        guard lock.needsUnlock, lock.isActive, !asked else { return }
        asked = true
        Task { await lock.unlock() }
    }
}

/// Keeps the lock over everything, sheets and alerts included: they stand above the views, and only a window of its own stands above them.
@MainActor final class LockWindow {
    private var window: UIWindow?

    func update(_ lock: AppLock) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        // VoiceOver would still read what is underneath.
        for other in scene.windows where other !== window { other.accessibilityElementsHidden = lock.isShown }
        guard lock.isShown else {
            window?.isHidden = true
            window = nil
            return
        }
        // The keyboard has a window of its own, even higher, and may suggest what was being written.
        if lock.needsUnlock { scene.windows.forEach { $0.endEditing(true) } }
        guard window == nil else { return }
        let new = UIWindow(windowScene: scene)
        new.windowLevel = .alert + 1
        new.rootViewController = UIHostingController(rootView: LockView(lock: lock))
        new.isHidden = false
        window = new
    }
}
