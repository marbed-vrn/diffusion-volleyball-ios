import DiffusionCore
import HaishinKit
import SwiftUI

/// La caméra : l'image au centre, les commandes de chaque équipe de part et d'autre.
struct StudioView: View {
    let match: Match
    /// Absent pendant l'essai sans compte : rien n'est envoyé.
    let client: Base44Client?

    @Environment(\.dismiss) private var dismiss
    @Environment(Channels.self) private var channels
    @State private var camera = Camera()
    @State private var logos = LogoStore()
    @State private var score: ScoreStore
    @State private var settings: MatchSettings
    @State private var isChoosingLayout = false
    @State private var problem: String?
    @State private var clipNotice: String?
    @AppStorage(ClipLength.key) private var clipLength = ClipLength.standard
    @State private var isChoosingLive = false
    @State private var isLeaving = false
    @State private var pinchStart: CGFloat?

    init(match: Match, client: Base44Client?) {
        self.match = match
        self.client = client
        _settings = State(initialValue: match.settings)
        _score = State(initialValue: ScoreStore(
            live: match.live,
            format: match.settings.format,
            server: client.map { MatchServer(client: $0, id: match.id) }
        ))
    }

    var body: some View {
        let teams: [Team] = score.live.swapped ? [.away, .home] : [.home, .away]
        HStack(spacing: 10) {
            TeamPad(team: teams[0], settings: match.settings, score: score)
            VStack(spacing: 6) {
                preview
                ControlBar(camera: camera, score: score, isLiveAvailable: client != nil, onLive: { isChoosingLive = true }, onRecord: toggleRecording, onClip: { saveClip() }, onLayout: { isChoosingLayout = true }, onClose: close)
            }
            TeamPad(team: teams[1], settings: match.settings, score: score)
        }
        .padding(.vertical, 6)
        .background(.black)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task { await run() }
        .task { await score.poll() }
        .task { await refreshOverlay() }
        .task { await loadLogosAndDestinations() }
        .task(id: clipLength) { await camera.setClips(clipLength != .off) }
        .task(id: clipNotice) {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { clipNotice = nil }
        }
        .onChange(of: score.live.clip) { _, asked in
            if let asked { saveClip(askedAt: asked) }
        }
        .onAppear {
            AppDelegate.lock(.landscape)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            AppDelegate.lock(.portrait)
            UIApplication.shared.isIdleTimerDisabled = false
            Task { await camera.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            Task {
                // L'interface tourne juste après l'appareil.
                try? await Task.sleep(for: .milliseconds(400))
                await camera.updateOrientation()
            }
        }
        .sheet(isPresented: $isChoosingLive) { LiveSheet(camera: camera, client: client) }
        .sheet(isPresented: $isChoosingLayout, onDismiss: saveLayout) { LayoutSheet(settings: $settings) }
        .confirmationDialog("Arrêter la diffusion et fermer la caméra?", isPresented: $isLeaving, titleVisibility: .visible) {
            Button("Arrêter et fermer", role: .destructive) { dismiss() }
        }
        .alert("Un problème est survenu", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private var preview: some View {
        CameraPreview(mixer: camera.mixer)
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { if !camera.isReady { ProgressView() } }
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    if let message = notice {
                        Text(message).font(.caption).padding(8).background(.black.opacity(0.75), in: .capsule)
                    }
                    if score.live.isSetOver(score.format) { SetPrompt(settings: match.settings, score: score) }
                }
                .padding(8)
            }
            .gesture(
                MagnifyGesture()
                    .onChanged { gesture in
                        let start = pinchStart ?? camera.zoom
                        pinchStart = start
                        Task { await camera.setZoom(start * gesture.magnification) }
                    }
                    .onEnded { _ in pinchStart = nil }
            )
    }

    private var notice: String? {
        if let clipNotice { return clipNotice }
        if let failure = score.failure { return failure }
        if score.isOffline { return "Hors ligne : les points seront envoyés au retour du réseau." }
        guard camera.isLive else { return nil }
        switch camera.link {
        case .good: return nil
        case .reduced: return "Réseau plus lent : la qualité est réduite pour éviter une coupure."
        case .weak: return "Réseau faible : l'image peut couper."
        }
    }

    private func run() async {
        do {
            try await camera.start()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Redessine le tableau quand son contenu change ; le décompte et les commanditaires suivent l'heure.
    private func refreshOverlay() async {
        while !Task.isCancelled {
            camera.show(Overlay(settings: settings, live: score.live, logos: logos, now: Date().timeIntervalSince1970 * 1000))
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func loadLogosAndDestinations() async {
        var sponsors: [String] = []
        if let client {
            channels.title = LiveTitle.standard(match.settings)
            do {
                async let destinations = client.destinations()
                sponsors = try await client.sponsors().filter(\.active).map(\.logo)
                camera.setDestinations(try await destinations, channels: channels)
            } catch {
                problem = "Les commanditaires et les destinations n'ont pas pu être chargés. \(error.localizedDescription)"
            }
        }
        await logos.load(teams: [match.settings.home.logo, match.settings.away.logo], sponsors: sponsors)
    }

    private func saveLayout() {
        guard let client else { return }
        Task {
            do {
                try await client.updateLayout(match.id, settings)
            } catch {
                problem = "La disposition est visible ici, mais n'a pas été enregistrée. \(error.localizedDescription)"
            }
        }
    }

    private func toggleRecording() {
        Task {
            do {
                if camera.isRecording { try await camera.stopRecording() } else { try await camera.startRecording() }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    /// `askedAt` : heure d'une demande venue du pointage à distance, en millisecondes depuis 1970.
    private func saveClip(askedAt: Double? = nil) {
        guard clipLength != .off, camera.isReady else { return }
        let delay = askedAt.map { max(0, Date().timeIntervalSince1970 - $0 / 1000) } ?? 0
        // Une demande trop vieille porte sur des images qui ne sont plus en mémoire.
        guard delay <= ClipBuffer.maxDelay else { return }
        let clip = Clip(match: match.id, settings: settings, live: score.live)
        let library = ClipLibrary.shared
        clipNotice = "Temps fort en cours d'enregistrement"
        Task {
            do {
                try library.prepare()
                try await camera.clips.write(seconds: Double(clipLength.rawValue), delay: delay, to: library.video(clip))
                try library.add(clip)
                clipNotice = "Temps fort enregistré : \(clip.score)"
            } catch {
                clipNotice = nil
                problem = error.localizedDescription
            }
        }
    }

    private func close() {
        if camera.isLive { isLeaving = true } else { dismiss() }
    }
}

private struct MatchServer: ScoreServer {
    let client: Base44Client
    let id: String

    func send(_ action: DiffusionCore.Action, id actionId: String) async throws -> Live {
        try await client.score(matchId: id, actionId: actionId, action: action)
    }

    func refresh() async throws -> Live { try await client.match(id).live }
}

/// L'image telle que diffusée, tableau compris.
private struct CameraPreview: UIViewRepresentable {
    let mixer: MediaMixer

    func makeUIView(context: Context) -> MTHKView {
        let view = MTHKView(frame: .zero)
        view.videoGravity = .resizeAspect
        Task { await mixer.addOutput(view) }
        return view
    }

    func updateUIView(_ view: MTHKView, context: Context) {}
}
