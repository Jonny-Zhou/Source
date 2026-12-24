// WallGo（壁纸走起）— 本地收藏：纯本地 JSON 持久化，不走 Wallhaven 合集。
import Foundation

final class FavoritesStore: ObservableObject {
    @Published private(set) var items: [Wallpaper] = []

    private var fileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("favorites.json")
    }

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([Wallpaper].self, from: data) {
            items = decoded
        }
    }

    func isFavorite(_ wallpaper: Wallpaper) -> Bool {
        items.contains { $0.id == wallpaper.id }
    }

    func toggle(_ wallpaper: Wallpaper) {
        if let idx = items.firstIndex(where: { $0.id == wallpaper.id }) {
            items.remove(at: idx)
            AppLog.shared.log("favorite remove id=\(wallpaper.id)")
        } else {
            items.insert(wallpaper, at: 0)
            AppLog.shared.log("favorite add id=\(wallpaper.id)")
        }
        save()
    }

    func remove(_ wallpaper: Wallpaper) {
        items.removeAll { $0.id == wallpaper.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
