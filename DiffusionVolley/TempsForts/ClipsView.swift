import AVKit
import DiffusionCore
import SwiftUI

/// Les temps forts gardés sur cet iPhone, classés par match.
struct ClipsView: View {
    var library = ClipLibrary.shared
    @State private var matches: [ClipLibrary.MatchClips] = []
    @State private var playing: Clip?
    @State private var deleting: ClipLibrary.MatchClips?
    @State private var problem = Problem()

    var body: some View {
        NavigationStack {
            List {
                ForEach(matches) { match in
                    Section {
                        ForEach(match.clips) { clip in
                            ClipRow(clip: clip, video: library.video(clip)) { playing = clip }
                        }
                        .onDelete { offsets in remove(offsets.map { match.clips[$0] }) }
                    } header: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(match.name)
                                Text("\(match.clips.count == 1 ? "1 extrait" : "\(match.clips.count) extraits"), \(Self.size(match.bytes))")
                                    .fontWeight(.regular)
                            }
                            Spacer()
                            Button("Tout supprimer", role: .destructive) { deleting = match }
                        }
                        .font(.subheadline)
                        .textCase(nil)
                    }
                }
            }
            .overlay {
                if matches.isEmpty {
                    ContentUnavailableView("Aucun temps fort", systemImage: "movieclapper", description: Text("Pendant un match, touchez le clap pour garder les dernières secondes."))
                }
            }
            .navigationTitle("Temps forts")
        }
        .onAppear { matches = library.matches() }
        .alert(problem)
        .confirmationDialog(
            "Supprimer tous les temps forts de ce match?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { match in
            Button("Tout supprimer", role: .destructive) { remove(match.clips) }
        } message: { match in
            Text("\(match.name). Cela libère \(Self.size(match.bytes)). Les copies déjà partagées ou ajoutées à Photos restent.")
        }
        .sheet(item: $playing) { ClipPlayer(video: library.video($0)) }
    }

    private static func size(_ bytes: Int) -> String {
        Int64(bytes).formatted(.byteCount(style: .file).locale(Locale(identifier: "fr_CA")))
    }

    private func remove(_ clips: [Clip]) {
        do {
            for clip in clips { try library.remove(clip) }
        } catch {
            problem.message = error.localizedDescription
        }
        matches = library.matches()
    }
}

private struct ClipRow: View {
    let clip: Clip
    let video: URL
    let onPlay: () -> Void
    @State private var image: CGImage?

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 12) {
                    ZStack {
                        Color(white: 0.2)
                        if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                        Image(systemName: "play.fill").foregroundStyle(.white).shadow(radius: 4)
                    }
                    .frame(width: 112, height: 63)
                    .clipShape(.rect(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Manche \(clip.set)").font(.headline)
                        Text("\(clip.home)-\(clip.away)").monospacedDigit()
                        Text(clip.date.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "fr_CA"))))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Lire la vidéo")
            Spacer()
            ShareLink(item: video) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                .accessibilityLabel("Partager, \(clip.score)")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .task(id: video) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 336, height: 189)
            image = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        }
    }
}

private struct ClipPlayer: View {
    @State private var player: AVPlayer

    init(video: URL) { _player = State(initialValue: AVPlayer(url: video)) }

    var body: some View {
        VideoPlayer(player: player)
            .ignoresSafeArea()
            .presentationBackground(.black)
            .presentationDragIndicator(.visible)
            .onAppear {
                // Le son sort même si l'iPhone est en mode silencieux.
                try? AVAudioSession.sharedInstance().setCategory(.playback)
                player.play()
            }
            .onDisappear { player.pause() }
    }
}
