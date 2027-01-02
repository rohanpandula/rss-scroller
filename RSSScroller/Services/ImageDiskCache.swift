import CryptoKit
import RSSScrollerCore
import SwiftUI

private actor ImageFetchCoordinator {
    private var generation: UInt64 = 0
    private var inFlight: [String: Task<Data?, Never>] = [:]

    func currentGeneration() -> UInt64 {
        generation
    }

    func bumpGeneration() {
        generation &+= 1
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
    }

    func fetchData(key: String, url: URL) async -> (generation: UInt64, data: Data?) {
        let gen = generation
        if let existing = inFlight[key] {
            return (gen, await existing.value)
        }

        let task = Task<Data?, Never> {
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
            guard !Task.isCancelled,
                  let (data, response) = try? await URLSession.shared.data(for: request),
                  !Task.isCancelled,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return nil
            }
            return data
        }

        inFlight[key] = task
        let data = await task.value
        if generation == gen {
            inFlight.removeValue(forKey: key)
        }
        return (gen, data)
    }
}

final class ImageDiskCache: @unchecked Sendable {
    static let shared = ImageDiskCache()

    private let memory = NSCache<NSString, PlatformImage>()
    private let diskURL: URL
    private let ioQueue = DispatchQueue(label: "com.rohanpandula.rssscroller.imgcache", qos: .utility)
    private let coordinator = ImageFetchCoordinator()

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
        memory.setObject(image, forKey: key as NSString, cost: Self.decodedByteCost(of: image))
    }
    #endif

    func image(for url: URL) async -> PlatformImage? {
        let key = Self.cacheKey(for: url)
        if let hit = memory.object(forKey: key as NSString) {
            return hit
        }

        let startGen = await coordinator.currentGeneration()
        let fileURL = diskURL.appendingPathComponent(key)
        if let diskData = await readDisk(fileURL), let image = PlatformImage(data: diskData) {
            guard await coordinator.currentGeneration() == startGen else { return nil }
            memory.setObject(image, forKey: key as NSString, cost: Self.decodedByteCost(of: image))
            return image
        }

        let (fetchGen, data) = await coordinator.fetchData(key: key, url: url)
        guard let data,
              !Task.isCancelled,
              fetchGen == startGen,
              await coordinator.currentGeneration() == startGen,
              let image = PlatformImage(data: data) else {
            return nil
        }

        // Re-check generation right before publishing to memory/disk so `clear()` wins cleanly.
        guard await coordinator.currentGeneration() == startGen else { return nil }
        memory.setObject(image, forKey: key as NSString, cost: Self.decodedByteCost(of: image))
        ioQueue.async { [weak self] in
            guard self != nil else { return }
            try? data.write(to: fileURL, options: .atomic)
        }
        return image
    }

    /// Bounded speculative prefetch for upcoming pages or stories.
    /// Skips URLs already warm in memory and runs at `.utility` priority.
    func prefetch(urls: [URL], maxConcurrent: Int = 2) {
        let unique = Array(Set(urls)).filter { cachedImage(for: $0) == nil }
        guard !unique.isEmpty else { return }
        let limit = max(1, min(4, maxConcurrent))
        Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                var iterator = unique.makeIterator()
                for _ in 0..<limit {
                    guard let next = iterator.next() else { break }
                    group.addTask { _ = await ImageDiskCache.shared.image(for: next) }
                }
                while await group.next() != nil {
                    guard let next = iterator.next() else { continue }
                    group.addTask { _ = await ImageDiskCache.shared.image(for: next) }
                }
            }
        }
    }

    func clear() {
        memory.removeAllObjects()
        Task { await coordinator.bumpGeneration() }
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

    private static func decodedByteCost(of image: PlatformImage) -> Int {
        #if os(iOS)
        if let cg = image.cgImage {
            return max(1024, cg.bytesPerRow * cg.height)
        }
        let scale = max(1, Int(image.scale))
        return max(1024, Int(image.size.width) * scale * Int(image.size.height) * scale * 4)
        #else
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return max(1024, cg.bytesPerRow * cg.height)
        }
        return max(1024, Int(image.size.width * image.size.height * 4))
        #endif
    }

    fileprivate static func cacheKey(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    fileprivate static func placeholderGradientColors(for url: URL, isDark: Bool) -> [Color] {
        let digest = Array(SHA256.hash(data: Data(url.absoluteString.utf8)))
        let h1 = Double(digest[0]) / 255.0
        let h2 = Double(digest[1]) / 255.0
        let sat = isDark ? 0.16 : 0.12
        let bri1 = isDark ? 0.19 : 0.90
        let bri2 = isDark ? 0.13 : 0.85
        return [
            Color(hue: h1, saturation: sat, brightness: bri1),
            Color(hue: (h1 * 0.65 + h2 * 0.35), saturation: sat * 0.85, brightness: bri2)
        ]
    }
}

struct CachedAsyncImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var cornerRadius: CGFloat = 0
    var onImageSize: ((CGSize) -> Void)? = nil

    @Environment(\.classicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loadedPair: (url: URL, image: PlatformImage)?
    @State private var failedURL: URL?
    @State private var showShimmer = false
    @State private var shimmerPulse = false

    var body: some View {
        let memoryHit = url.flatMap { ImageDiskCache.shared.cachedImage(for: $0) }
        let matchedStateImage = (loadedPair?.url == url) ? loadedPair?.image : nil
        let activeImage = memoryHit ?? matchedStateImage
        let isFailed = url != nil && failedURL == url

        Group {
            if let activeImage {
                Image(platformImage: activeImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else if isFailed || url == nil {
                Rectangle()
                    .fill(palette.elevatedBackground)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(palette.metadata.opacity(0.5))
                    }
            } else if let url {
                let colors = ImageDiskCache.placeholderGradientColors(for: url, isDark: palette.isDark)
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay {
                        if showShimmer && !reduceMotion {
                            Color.white.opacity(palette.isDark ? (shimmerPulse ? 0.08 : 0.02) : (shimmerPulse ? 0.35 : 0.08))
                        }
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onAppear {
            if let activeImage {
                onImageSize?(activeImage.size)
            }
        }
        .task(id: url) {
            showShimmer = false
            shimmerPulse = false
            guard let url else {
                loadedPair = nil
                failedURL = nil
                return
            }
            if let mem = ImageDiskCache.shared.cachedImage(for: url) {
                loadedPair = (url, mem)
                failedURL = nil
                onImageSize?(mem.size)
                return
            }
            if loadedPair?.url != url {
                loadedPair = nil
            }
            failedURL = nil

            let fetched = await ImageDiskCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            showShimmer = false
            shimmerPulse = false

            if let fetched {
                if reduceMotion {
                    loadedPair = (url, fetched)
                } else {
                    withAnimation(ClassicMotion.enter(reduceMotion: false)) {
                        loadedPair = (url, fetched)
                    }
                }
                onImageSize?(fetched.size)
            } else {
                failedURL = url
            }
        }
        .task(id: url.map { "\($0.absoluteString)-\(loadedPair?.url == $0)-\(failedURL == $0)" } ?? "nil") {
            guard let url,
                  loadedPair?.url != url,
                  failedURL != url,
                  ImageDiskCache.shared.cachedImage(for: url) == nil,
                  !reduceMotion else {
                showShimmer = false
                shimmerPulse = false
                return
            }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, loadedPair?.url != url, failedURL != url else { return }
            showShimmer = true
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                shimmerPulse = true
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
