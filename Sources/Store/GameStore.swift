import Foundation
import Combine

/// 游戏配置的 JSON 本地存储（Application Support/DirtTownLauncher/games.json）
final class GameStore: ObservableObject {
    @Published var games: [GameItem] = []

    private let saveURL: URL

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init() {
        let fileManager = FileManager.default
        let base = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory

        let directory = base.appendingPathComponent("DirtTownLauncher")
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        saveURL = directory.appendingPathComponent("games.json")

        load()

        if games.isEmpty {
            games = [.sampleDirtTown()]
            save()
        }
    }

    func load() {
        guard let data = try? Data(contentsOf: saveURL),
              let list = try? decoder.decode([GameItem].self, from: data) else {
            return
        }
        games = list.sorted { $0.updatedAt > $1.updatedAt }
    }

    func save() {
        let sorted = games.sorted { $0.updatedAt > $1.updatedAt }
        guard let data = try? encoder.encode(sorted) else { return }
        try? data.write(to: saveURL, options: [.atomic])
    }

    func upsert(_ game: GameItem) {
        var updated = game
        updated.updatedAt = Date()

        if let index = games.firstIndex(where: { $0.id == updated.id }) {
            games[index] = updated
        } else {
            games.append(updated)
        }
        save()
    }

    func delete(at offsets: IndexSet) {
        games.remove(atOffsets: offsets)
        save()
    }
}
