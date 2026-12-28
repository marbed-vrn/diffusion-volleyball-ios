import Foundation
import Observation

/// Le serveur vu par le pointage : envoyer une action, relire l'état.
public protocol ScoreServer: Sendable {
    func send(_ action: Action, id: String) async throws -> Live
    func refresh() async throws -> Live
}

/// Pointage instantané à l'écran, envoyé au serveur dans l'ordre et réessayé après une coupure réseau.
/// Sans serveur (essai sans compte), tout reste sur l'appareil.
@MainActor
@Observable
public final class ScoreStore {
    private struct Pending {
        let id = UUID().uuidString
        let action: Action
        let now = Date().timeIntervalSince1970 * 1000
    }

    public let format: MatchFormat
    public private(set) var live: Live
    public private(set) var isOffline = false
    /// Refus définitif du serveur, par exemple une connexion expirée. Le pointage continue sur l'appareil.
    public private(set) var failure: String?

    private var confirmed: Live
    private var pending: [Pending] = []
    private var isSending = false
    private let server: (any ScoreServer)?
    private let interval: Duration

    public init(live: Live, format: MatchFormat, server: (any ScoreServer)?, interval: Duration = .seconds(2)) {
        self.live = live
        self.format = format
        self.server = server
        self.interval = interval
        confirmed = live
    }

    public func dispatch(_ action: Action) {
        pending.append(Pending(action: action))
        update()
        guard server != nil else {
            confirmed = live
            pending = []
            return
        }
        Task { await flush() }
    }

    /// Relit l'état tant que la tâche appelante vit : une autre personne peut tenir le pointage.
    public func poll() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            guard let server, failure == nil else { return }
            guard pending.isEmpty else {
                await flush()
                continue
            }
            do {
                let latest = try await server.refresh()
                isOffline = false
                // Une action partie entre-temps rend cette lecture périmée.
                if pending.isEmpty {
                    confirmed = latest
                    update()
                }
            } catch {
                handle(error)
            }
        }
    }

    private func flush() async {
        guard let server, !isSending, failure == nil else { return }
        isSending = true
        defer { isSending = false }
        while let next = pending.first {
            do {
                confirmed = try await server.send(next.action, id: next.id)
                pending.removeFirst()
                isOffline = false
                update()
            } catch {
                handle(error)
                // La lecture périodique relancera l'envoi.
                return
            }
        }
    }

    private func handle(_ error: any Error) {
        if error is CancellationError { return }
        if let error = error as? Base44Error, error.isPermanent {
            failure = error.localizedDescription
        } else {
            isOffline = true
        }
    }

    private func update() {
        let next = pending.reduce(confirmed) { $0.applyingOnce($1.action, id: $1.id, format: format, now: $1.now) }
        if next != live { live = next }
    }
}
