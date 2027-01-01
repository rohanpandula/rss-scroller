import CryptoKit
import RSSScrollerCore
import SwiftUI

final class ImageDiskCache: @unchecked Sendable {
    static let shared = ImageDiskCache()

    private let memory = NSCache<NSString, PlatformImage>()
    private let diskURL: URL
    private let ioQueue = DispatchQueue(label: "com.rohanpandula.rssscroller.imgcache", qos: .utility)

    private init() {
        memory.countLimit = 220
        memory.totalCostLimit = 64 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskURL = caches.appendingPathComponent("RSSScrollerImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskURL, withIntermediateDirectories: true)
    }

    func cachedImage(for url: URL) -> PlatformImage? {
        let key = Self.cacheKey(for: url)
        return memory.object(forKey: key as NSString)
    }

    #if DEBUG
    func seedMemoryImage(_ image: PlatformImage, for url: URL) {
        let key = Self.cacheKey(for: url)
        memory.setObject(image, forKey: key as NSString, cost: 1024)
    }
    #endif

    func image(for url: URL) async -> PlatformImage? {
        let key = Self.cacheKey(for: url)
        if let hit = memory.object(forKey: key as NSString) {
            return hit
        }

        let fileURL = diskURL.appendingPathComponent(key)
        if let diskData = await readDisk(fileURL), let image = PlatformImage(data: diskData) {
            memory.setObject(image, forKey: key as NSString, cost: diskData.count)
            return image
        }

        var fetchURL = url
        if url.scheme?.lowercased() == "http",
           let host = url.host?.lowercased(),
           !host.hasPrefix("10."),
           !host.hasPrefix("192.168."),
           !host.hasPrefix("127."),
           host != "localhost",
           var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            comps.scheme = "https"
            if let upgraded = comps.url { fetchURL = upgraded }
        }

        var request = URLRequest(url: fetchURL)
        request.timeoutInterval = 15
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("image/webp,image/png,image/jpeg,image/*;q=0.8,*/*;q=0.5", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let image = PlatformImage(data: data) else {
            return nil
        }

        memory.setObject(image, forKey: key as NSString, cost: data.count)
        ioQueue.async {
            try? data.write(to: fileURL, options: .atomic)
        }
        return image
    }

    func clear() {
        memory.removeAllObjects()
        ioQueue.async { [diskURL] in
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.createDirectory(at: diskURL, withIntermediateDirectories: true)
        }
    }

    private func readDisk(_ url: URL) async -> Data? {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: try? Data(contentsOf: url))
            }
        }
    }

    private static func cacheKey(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

struct CachedAsyncImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var cornerRadius: CGFloat = 0
    var onImageSize: ((CGSize) -> Void)? = nil

    @Environment(\.classicPalette) private var palette
    @State private var loadedImage: PlatformImage?
    @State private var didFail = false

    var body: some View {
        let activeImage = loadedImage ?? url.flatMap { ImageDiskCache.shared.cachedImage(for: $0) }
        Group {
            if let activeImage {
                Image(platformImage: activeImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if didFail {
                Rectangle()
                    .fill(palette.elevatedBackground)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(palette.metadata.opacity(0.5))
                    }
            } else {
                Rectangle()
                    .fill(palette.elevatedBackground)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onAppear {
            if let activeImage {
                onImageSize?(activeImage.size)
            }
        }
        .task(id: url) {
            didFail = false
            loadedImage = nil
            guard let url else {
                didFail = true
                return
            }
            if let mem = ImageDiskCache.shared.cachedImage(for: url) {
                loadedImage = mem
                onImageSize?(mem.size)
                return
            }
            if let image = await ImageDiskCache.shared.image(for: url) {
                loadedImage = image
                onImageSize?(image.size)
            } else {
                didFail = true
            }
        }
    }
}

struct FeedFaviconView: View {
    let feedId: Int
    let fallbackTitle: String
    var size: CGFloat = 18

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    var body: some View {
        if let image = store.favicons[feedId] {
            Image(platformImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: max(3, size * 0.2), style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: max(3, size * 0.22), style: .continuous)
                    .fill(palette.badgeBackground)
                Text(String(fallbackTitle.prefix(1)).uppercased())
                    .font(.system(size: size * 0.56, weight: .bold))
                    .foregroundStyle(palette.badgeText)
            }
            .frame(width: size, height: size)
        }
    }
}
