// Adapted from DouDuo (https://github.com/81199000/DouDuo) CachedAsyncImage,
// GPL-3.0. Copyright (C) DouDuo contributors.
// Simplified: in-memory cache + synchronous read so recycled cells do not
// flash placeholders; disk tier dropped.
import SwiftUI

final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSURL, UIImage>()
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    init() {
        cache.countLimit = 300
        cache.totalCostLimit = 200 * 1024 * 1024
    }

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    func load(_ url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        lock.lock()
        if let task = inflight[url] {
            lock.unlock()
            return await task.value
        }
        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url)
            request.setValue(FeedClient.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("https://www.kuaishou.com/", forHTTPHeaderField: "Referer")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let image = UIImage(data: data) else { return nil }
            self.cache.setObject(image, forKey: url as NSURL,
                                 cost: data.count)
            return image
        }
        inflight[url] = task
        lock.unlock()
        let image = await task.value
        lock.lock(); inflight[url] = nil; lock.unlock()
        return image
    }
}

struct CachedImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    @State private var image: UIImage? = nil

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.white.opacity(0.06)
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = ImageCache.shared.cached(url) {
                image = hit
            } else {
                image = await ImageCache.shared.load(url)
            }
        }
    }
}
