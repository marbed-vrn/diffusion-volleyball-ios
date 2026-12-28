import AuthenticationServices
import DiffusionCore
import SwiftUI

struct SignInView: View {
    @Environment(Account.self) private var account
    @Environment(\.webAuthenticationSession) private var web
    @State private var problem = Problem()
    @State private var isTrying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Image(systemName: "volleyball.fill").font(.system(size: 56)).foregroundStyle(.yellow)
            Text("Diffusion Volley").font(.largeTitle.bold())
            Text("Filmez vos matchs, tenez le pointage et diffusez en direct sur YouTube, Facebook ou un serveur RTMP.")
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: signIn) { Text("Se connecter").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
            Button { isTrying = true } label: { Text("Essayer sans compte").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .padding(24)
        .alert(problem)
        .fullScreenCover(isPresented: $isTrying) { StudioView(match: .demo, client: nil) }
    }

    private func signIn() {
        Task {
            do {
                try await account.signIn { page, scheme in
                    try await web.authenticate(using: page, callbackURLScheme: scheme, preferredBrowserSession: .ephemeral)
                }
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            } catch {
                problem.message = error.localizedDescription
            }
        }
    }
}

extension Match {
    static var demo: Match {
        var settings = MatchSettings()
        settings.title = "Match d'essai"
        settings.home.name = "Titans"
        settings.away.name = "Visiteurs"
        return Match(id: "essai", settings: settings)
    }
}
