import UIKit

/// UIImages keyed by string, bounded by decoded size, emptied on a memory warning. Renders each key once even when
/// several views ask at the same time.
@MainActor
final class RenderedImageCache {
    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var warningObserver: NSObjectProtocol?

    init(name: String, costLimit: Int) {
        cache.name = name
        cache.totalCostLimit = costLimit
        warningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeAll() }
        }
    }

    func cached(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    /// Returns the cached image, or runs `render` once per key (concurrent callers share the same task) and caches the result.
    func image(_ key: String, render: @escaping @MainActor () async -> UIImage?) async -> UIImage? {
        if let hit = cached(key) { return hit }
        if let running = inFlight[key] { return await running.value }
        let task = Task { @MainActor [weak self] () -> UIImage? in
            let image = await render()
            if let image { self?.cache.setObject(image, forKey: key as NSString, cost: Self.cost(of: image)) }
            self?.inFlight[key] = nil
            return image
        }
        inFlight[key] = task
        return await task.value
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    /// Bytes an image holds once decoded: `bytesPerRow × height` of its CGImage, or `width × height × 4` at its scale.
    nonisolated static func cost(of image: UIImage) -> Int {
        if let cg = image.cgImage { return cg.bytesPerRow * cg.height }
        return Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }
}
