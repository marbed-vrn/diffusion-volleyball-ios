import Foundation

/// Un bandeau de statistique. La valeur ressort ; la couleur est celle de l'équipe, s'il y en a une.
public struct Stat: Codable, Hashable, Sendable {
    public let team: Team?
    public let label: String
    public let value: String
}

struct Streak: Equatable, Sendable {
    var team: Team?
    var count = 0
}

/// Mêmes règles que src/lib/stats.js dans l'application Base44 : tout vient du pointage.
extension Live {
    /// Chaque bandeau reste 5 secondes.
    private static let statDuration = 5000.0
    private static let notableStreak = 5

    /// Série en cours, plus longue série et plus grand écart de la manche.
    var setStats: (run: Streak, longest: Streak, lead: Streak) {
        var run = Streak(), longest = Streak(), lead = Streak()
        // Un match commencé avant l'ajout du journal des points a une avance de départ.
        var gap = play.home - play.log.count { $0 == Team.home.letter } - (play.away - play.log.count { $0 == Team.away.letter })
        for letter in play.log {
            let team: Team = letter == Team.home.letter ? .home : .away
            run = Streak(team: team, count: run.team == team ? run.count + 1 : 1)
            if run.count > longest.count { longest = run }
            gap += team == .home ? 1 : -1
            if abs(gap) > lead.count { lead = Streak(team: gap > 0 ? .home : .away, count: abs(gap)) }
        }
        return (run, longest, lead)
    }

    /// L'équipe à un point de gagner la manche.
    func ballTeam(_ format: MatchFormat) -> Team? {
        guard !play.finished, play.home != play.away, !isSetOver(format) else { return nil }
        let team: Team = play.home > play.away ? .home : .away
        var next = self
        next.play.points[team] += 1
        return next.isSetOver(format) ? team : nil
    }

    /// Le bandeau à afficher maintenant. Plusieurs bandeaux se suivent.
    public func stat(_ settings: MatchSettings, now: Double) -> Stat? {
        guard settings.showStats else { return nil }
        func pick(_ stats: [Stat], since start: Double) -> Stat? {
            guard now >= start else { return stats.first }
            let index = Int((now - start) / Self.statDuration)
            return index < stats.count ? stats[index] : nil
        }
        if let timeout, timeout.until > now {
            return pick(timeoutStats(settings), since: timeout.at ?? timeout.until - Self.timeoutSeconds * 1000)
        }
        guard let moment else { return nil }
        switch moment.type {
        case .set: return pick(setSummary, since: moment.at)
        case .point: return pick(pointStat(settings).map { [$0] } ?? [], since: moment.at)
        }
    }

    /// Pour l'écran de pause : la dernière manche et le total, en une ligne.
    public func breakSummary(_ settings: MatchSettings) -> String {
        guard settings.showStats else { return "" }
        return setSummary.map { "\($0.label) : \($0.value)" }.joined(separator: "     ")
    }

    private func pointStat(_ settings: MatchSettings) -> Stat? {
        if let team = ballTeam(settings.format) {
            let isLast = (setsWon[team] + 1) * 2 > settings.format.bestOf
            return Stat(team: team, label: settings[team].name, value: isLast ? "Balle de match" : "Balle de manche")
        }
        let run = setStats.run
        guard let team = run.team, run.count >= Self.notableStreak else { return nil }
        return Stat(team: team, label: settings[team].name, value: "\(run.count) points de suite")
    }

    private func timeoutStats(_ settings: MatchSettings) -> [Stat] {
        let stats = setStats
        return [("Plus longue série", stats.longest), ("Plus grand écart", stats.lead)].compactMap { title, streak in
            guard let team = streak.team, streak.count > 1 else { return nil }
            return Stat(team: team, label: settings[team].name, value: "\(title) : \(streak.count)")
        }
    }

    private var setSummary: [Stat] {
        guard let last = play.sets.last else { return [] }
        var stats: [Stat] = []
        if let seconds = last.seconds {
            let minutes = max(1, Int((Double(seconds) / 60).rounded()))
            stats.append(Stat(team: nil, label: "Durée de la manche \(play.sets.count)", value: "\(minutes) min"))
        }
        let total = play.sets.reduce(into: Tally()) { $0.home += $1.home; $0.away += $1.away }
        stats.append(Stat(team: nil, label: "Points au total", value: "\(total.home)-\(total.away)"))
        return stats
    }
}
