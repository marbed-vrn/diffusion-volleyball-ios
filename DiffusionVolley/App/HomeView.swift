import DiffusionCore
import SwiftUI

struct HomeView: View {
    let client: Base44Client

    var body: some View {
        TabView {
            MatchesView(client: client)
                .tabItem { Label("Matchs", systemImage: "volleyball") }
            ClipsView()
                .tabItem { Label("Temps forts", systemImage: "movieclapper") }
            SponsorsView(client: client)
                .tabItem { Label("Commanditaires", systemImage: "star") }
            DestinationsView(client: client)
                .tabItem { Label("Destinations", systemImage: "antenna.radiowaves.left.and.right") }
        }
    }
}

/// Le message d'erreur d'une action, affiché dans une alerte.
@MainActor
@Observable
final class Problem {
    var message: String?

    /// Exécute `work` et garde l'erreur, s'il y en a une. Une session expirée ramène à la connexion.
    func catching(_ account: Account, _ work: () async throws -> Void) async {
        do {
            try await work()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch let error as Base44Error where error.status == 401 {
            account.signOut()
        } catch is DecodingError {
            message = "La réponse du serveur n'a pas pu être lue. Mettez l'application à jour."
        } catch {
            message = error.localizedDescription
        }
    }
}

extension View {
    func alert(_ problem: Problem) -> some View {
        alert("Un problème est survenu", isPresented: Binding(get: { problem.message != nil }, set: { if !$0 { problem.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem.message ?? "")
        }
    }
}
