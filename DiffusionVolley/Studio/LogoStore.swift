import UIKit

/// Les logos du match et des commanditaires, chargés une fois à l'ouverture de la caméra.
@MainActor
final class LogoStore {
    private var images: [String: UIImage] = [:]
    private(set) var sponsors: [UIImage] = []

    subscript(address: String) -> UIImage? { images[address] }

    func load(teams: [String], sponsors addresses: [String]) async {
        for address in teams + addresses where !address.isEmpty && images[address] == nil {
            images[address] = await fetch(address)
            sponsors = addresses.compactMap { images[$0] }
        }
    }

    private func fetch(_ address: String) async -> UIImage? {
        guard let url = URL(string: address) else { return nil }
        for attempt in 1...4 {
            if let (data, _) = try? await URLSession.shared.data(from: url) { return UIImage(data: data) }
            try? await Task.sleep(for: .seconds(attempt * 2))
        }
        return nil
    }
}
