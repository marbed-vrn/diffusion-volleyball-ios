import DiffusionCore
import SwiftUI

/// Les commandes d'une équipe : un grand bouton pour marquer, trois petits pour corriger, servir et arrêter le jeu.
struct TeamPad: View {
    let team: Team
    let settings: MatchSettings
    let score: ScoreStore

    var body: some View {
        let side = settings[team]
        let live = score.live
        let color = UIColor(hex: side.color)
        VStack(spacing: 6) {
            Button { score.dispatch(.point(team)) } label: {
                VStack(spacing: 0) {
                    Text(side.name).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                    Text("\(live.points[team])").font(.system(size: 60, weight: .bold)).monospacedDigit()
                }
                .minimumScaleFactor(0.6)
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(Color(uiColor: color.readableText))
                .background(Color(uiColor: color), in: .rect(cornerRadius: 12))
            }
            .accessibilityLabel("Point \(side.name)")
            .accessibilityValue("\(live.points[team])")
            HStack(spacing: 4) {
                small("Retirer un point à \(side.name)", "minus", .minus(team)).disabled(live.points[team] == 0)
                small("Service à \(side.name)", "volleyball.fill", .serve(team), isOn: live.serving == team)
                small("Temps mort \(side.name)", "timer", .timeout(team), isOn: live.timeout?.team == team)
            }
        }
        .buttonStyle(.plain)
        .disabled(live.finished)
        .opacity(live.finished ? 0.5 : 1)
        .frame(width: 128)
        .sensoryFeedback(.impact, trigger: live.points[team])
    }

    private func small(_ label: String, _ icon: String, _ action: DiffusionCore.Action, isOn: Bool = false) -> some View {
        Button { score.dispatch(action) } label: {
            Image(systemName: icon)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isOn ? .black : .white)
                .background(isOn ? Color.yellow : Color(white: 0.2), in: .rect(cornerRadius: 8))
        }
        .accessibilityLabel(label)
    }
}

struct SetPrompt: View {
    let settings: MatchSettings
    let score: ScoreStore

    var body: some View {
        let points = score.live.points
        let winner = settings[points.home > points.away ? .home : .away].name
        HStack {
            Text("Manche \(score.live.set) à \(winner), \(max(points.home, points.away))-\(min(points.home, points.away))")
                .font(.subheadline)
            Button("Terminer la manche") { score.dispatch(.endSet) }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
        }
        .padding(8)
        .background(.black.opacity(0.8), in: .rect(cornerRadius: 12))
    }
}
