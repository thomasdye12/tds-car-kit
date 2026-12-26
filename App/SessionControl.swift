// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Network

/// A tiny side channel so the iPhone can tell the iPad to end the CarPlay
/// session. iOS streams CarPlay straight to the receiver, so stopping the
/// iPhone app alone does not end it; only the receiver hanging up does.
enum SessionControl {
    static let port: UInt16 = 7010
    static let endSession = "TDS-END-SESSION"
    static let hello = "TDS-HELLO"

    /// Phones that announced themselves recently; only they may pair (thread-safe).
    final class PairingWindow {
        private var hosts: [String: Date] = [:]
        private let lock = NSLock()
        func open(for host: String) { lock.lock(); hosts[SessionControl.norm(host)] = Date(); lock.unlock() }
        func allows(_ host: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard let date = hosts[SessionControl.norm(host)] else { return false }
            return Date().timeIntervalSince(date) < 60
        }
    }

    /// iPad side: listens for commands from the iPhone.
    final class Listener {
        private var listener: NWListener?
        var onEndSession: (() -> Void)?
        var onHello: ((String) -> Void)?
        /// Only this address (the phone in the current CarPlay session) may end it.
        var allowedPeer: String?
        var onLog: ((String) -> Void)?

        func start() {
            guard listener == nil, let port = NWEndpoint.Port(rawValue: SessionControl.port) else { return }
            do {
                let listener = try NWListener(using: .tcp, on: port)
                listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
                listener.stateUpdateHandler = { [weak self] state in
                    if case .failed(let error) = state {
                        self?.onLog?("Session control listener failed: \(error); restarting")
                        self?.listener?.cancel(); self?.listener = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.start() }
                    }
                }
                listener.start(queue: .main)
                self.listener = listener
            } catch { onLog?("Session control listener failed: \(error)") }
        }
        func stop() { listener?.cancel(); listener = nil }

        private func handle(_ connection: NWConnection) {
            guard case .hostPort(let host, _) = connection.endpoint else { connection.cancel(); return }
            let sender = "\(host)"
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256) { [weak self] data, _, _, _ in
                defer { connection.cancel() }
                guard let self, let data, let text = String(data: data, encoding: .utf8) else { return }
                switch text.trimmingCharacters(in: .whitespacesAndNewlines) {
                case SessionControl.hello:
                    self.onHello?(sender)
                case SessionControl.endSession:
                    // Only the phone in the current CarPlay session may end it.
                    guard let allowed = self.allowedPeer, SessionControl.sameHost(sender, allowed) else {
                        self.onLog?("Ignored an end-session request from a device that is not in the CarPlay session"); return
                    }
                    self.onEndSession?()
                default: break
                }
            }
        }
    }

    /// Compares addresses, ignoring interface scopes and IPv4-mapped IPv6 prefixes.
    static func norm(_ s: String) -> String {
        var v = s.split(separator: "%").first.map(String.init) ?? s
        if v.hasPrefix("::ffff:") { v.removeFirst(7) }
        return v.lowercased()
    }
    static func sameHost(_ a: String, _ b: String) -> Bool { norm(a) == norm(b) }
    /// iPhone side: asks the receiver at `address` to end the session.
    static func sendEndSession(to address: String, completion: @escaping (Bool) -> Void) { send(endSession, to: address, completion: completion) }
    static func sendHello(to address: String, completion: @escaping (Bool) -> Void) { send(hello, to: address, completion: completion) }
    private static func send(_ command: String, to address: String, completion: @escaping (Bool) -> Void) {
        guard let port = NWEndpoint.Port(rawValue: port) else { completion(false); return }
        let connection = NWConnection(host: NWEndpoint.Host(address), port: port, using: .tcp)
        var finished = false
        func finish(_ ok: Bool) { guard !finished else { return }; finished = true; connection.cancel(); completion(ok) }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: Data((command + "\n").utf8), completion: .contentProcessed { error in finish(error == nil) })
            case .failed, .cancelled: finish(false)
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finish(false) }
    }
}
