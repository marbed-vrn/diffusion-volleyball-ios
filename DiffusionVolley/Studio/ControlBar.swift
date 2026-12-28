import DiffusionCore
import SwiftUI

struct ControlBar: View {
    let camera: Camera
    let score: ScoreStore
    let isLiveAvailable: Bool
    let onLive: () -> Void
    let onRecord: () -> Void
    let onClip: () -> Void
    let onLayout: () -> Void
    let onClose: () -> Void
    @AppStorage(ClipLength.key) private var clipLength = ClipLength.standard
    @State private var isResetting = false

    var body: some View {
        HStack(spacing: 6) {
            icon("Fermer la caméra", "xmark", action: onClose)
            icon("Annuler la dernière action", "arrow.uturn.backward") { score.dispatch(.undo) }
                .disabled(score.live.history.isEmpty)
            Button(action: onLive) {
                HStack(spacing: 6) {
                    Text(camera.isLive ? "En direct" : "Diffuser")
                    if camera.isLive { LinkIcon(link: camera.link) }
                }
                .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(camera.isLive ? .white : .black)
                    .background(camera.isLive ? Color.red : Color.yellow, in: .rect(cornerRadius: 8))
            }
            .disabled(!isLiveAvailable || !camera.isReady)
            .opacity(isLiveAvailable ? 1 : 0.4)
            icon("Garder ce temps fort", "movieclapper", action: onClip)
                .disabled(!camera.isReady || clipLength == .off)
                .opacity(clipLength == .off ? 0.4 : 1)
            icon(camera.isRecording ? "Arrêter l'enregistrement" : "Enregistrer la vidéo", camera.isRecording ? "stop.fill" : "record.circle", isOn: camera.isRecording, action: onRecord)
                .disabled(!camera.isReady)
            icon(camera.isMuted ? "Ouvrir le micro" : "Couper le micro", camera.isMuted ? "mic.slash.fill" : "mic.fill", isOn: camera.isMuted) {
                Task { await camera.toggleMute() }
            }
            moreMenu
        }
        .buttonStyle(.plain)
        .confirmationDialog("Remettre le match à zéro?", isPresented: $isResetting, titleVisibility: .visible) {
            Button("Remettre à zéro", role: .destructive) { score.dispatch(.reset) }
        } message: {
            Text("Les points et les manches seront effacés. Cette action ne s'annule pas.")
        }
    }

    private var zoomMenu: some View {
        Menu("Zoom : \(Self.zoomLabel(camera.zoom))", systemImage: "plus.magnifyingglass") {
            ForEach([camera.minZoom, 1, 2, 3].reduce(into: [CGFloat]()) { if !$0.contains($1) { $0.append($1) } }, id: \.self) { value in
                Button(Self.zoomLabel(value)) { Task { await camera.setZoom(value) } }
            }
        }
    }

    private static func zoomLabel(_ value: CGFloat) -> String {
        "\(Double(value).formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "fr_CA"))))x"
    }

    private var moreMenu: some View {
        Menu {
            Picker("Affichage", selection: Binding(get: { score.live.scene }, set: { score.dispatch(.scene($0)) })) {
                Text("Match").tag(Display.match)
                Text("Avant le match").tag(Display.start)
                Text("Pause").tag(Display.pause)
            }
            zoomMenu
            Picker(selection: $clipLength) {
                ForEach(ClipLength.allCases) { Text($0.label).tag($0) }
            } label: {
                Label("Temps forts : \(clipLength.label)", systemImage: "movieclapper")
            }
            .pickerStyle(.menu)
            Button("Affichage et statistiques", systemImage: "rectangle.inset.topleft.filled", action: onLayout)
            Button("Inverser les côtés", systemImage: "arrow.left.arrow.right") { score.dispatch(.swap) }
            Button("Terminer la manche", systemImage: "flag.checkered") { score.dispatch(.endSet) }
                .disabled(score.live.finished || score.live.home == score.live.away)
            Button("Remettre à zéro", systemImage: "arrow.counterclockwise", role: .destructive) { isResetting = true }
        } label: {
            Image(systemName: "ellipsis").modifier(ControlShape())
        }
        .accessibilityLabel("Autres options")
    }

    private func icon(_ label: String, _ name: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).modifier(ControlShape(isOn: isOn)) }
            .accessibilityLabel(label)
    }
}

private struct ControlShape: ViewModifier {
    var isOn = false

    func body(content: Content) -> some View {
        content
            .frame(width: 44, height: 44)
            .foregroundStyle(.white)
            .background(isOn ? Color.red : Color(white: 0.2), in: .rect(cornerRadius: 8))
    }
}

/// L'état du réseau pendant le direct.
private struct LinkIcon: View {
    let link: BitRateController.Link

    var body: some View {
        switch link {
        case .good: Image(systemName: "wifi").accessibilityLabel("Bonne connexion")
        case .reduced: Image(systemName: "wifi", variableValue: 0.5).accessibilityLabel("Qualité réduite")
        case .weak: Image(systemName: "wifi.exclamationmark").accessibilityLabel("Réseau faible")
        }
    }
}
