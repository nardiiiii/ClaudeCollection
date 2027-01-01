import Foundation
import IOKit.ps
import Network

/// The encrypted port of the iPhone app, on every network of the Mac. It only lets in connections: who is on the other side is for `PhoneServer` to check.
@MainActor
final class PhoneListener {
    /// A development build must not fight for the port with the installed app.
    #if DEBUG
    nonisolated static let standardPort: UInt16 = 47626
    #else
    nonisolated static let standardPort: UInt16 = 47616
    #endif

    private let listener: NWListener
    private var awake: StayAwake?

    /// `onReady` gives the port; after `onFailure` this object is of no more use.
    init?(key: MacKey, port: UInt16, onReady: @escaping (UInt16) -> Void, onFailure: @escaping (String) -> Void, onConnection: @escaping (NWConnection) -> Void) {
        guard let identity = key.identity().flatMap({ sec_identity_create($0) }), let port = NWEndpoint.Port(rawValue: port) else { return nil }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        let parameters = NWParameters(tls: tls, tcp: Self.tcp())
        // IPv6 addresses can often be reached from the internet.
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: port) else { return nil }
        self.listener = listener
        listener.stateUpdateHandler = { [weak listener] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready: onReady(listener?.port?.rawValue ?? port.rawValue)
                case .failed(let error), .waiting(let error): onFailure(error.localizedDescription)
                default: break
                }
            }
        }
        listener.newConnectionHandler = { c in
            MainActor.assumeIsolated {
                guard case .hostPort(.ipv4(let peer), _) = c.endpoint, IPv4("\(peer)".split(separator: "%").first.map(String.init) ?? "")?.isPrivate == true else { c.cancel(); return }
                onConnection(c)
            }
        }
        listener.start(queue: .main)
        awake = StayAwake()
    }

    func close() {
        listener.stateUpdateHandler = nil
        listener.newConnectionHandler = nil
        listener.cancel()
        awake = nil
    }

    static func tcp() -> NWProtocolTCP.Options {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // Notices a phone that went away without saying it.
        tcp.enableKeepalive = true
        (tcp.keepaliveIdle, tcp.keepaliveInterval, tcp.keepaliveCount) = (10, 5, 3)
        tcp.connectionDropTime = 20
        return tcp
    }
}

/// Keeps the Mac from going to sleep by itself, but only while it is plugged in: the port is open everywhere, and would drain the battery.
@MainActor
private final class StayAwake {
    private var activity: NSObjectProtocol?
    private var source: CFRunLoopSource?

    init() {
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let awake = Unmanaged<StayAwake>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { awake.update() }
        }, me)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        update()
    }

    isolated deinit {
        if let source { CFRunLoopSourceInvalidate(source) }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
    }

    private func update() {
        let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let isPlugged = info.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? } != kIOPMBatteryPowerKey
        if isPlugged, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Accesso dall'app per iPhone")
        } else if !isPlugged, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
    }
}
