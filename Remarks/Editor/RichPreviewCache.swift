import Foundation

/// A single byte budget across all notes and windows. Cache hits update recency; replacing a key never counts it twice.
@MainActor
final class RichPreviewCache {
    nonisolated static let byteLimit = 32_000_000
    private let limit: Int

    init(byteLimit: Int = RichPreviewCache.byteLimit) { limit = byteLimit }

    private var values: [RichPreviewRenderer.Key: RichPreviewRenderer.Preview] = [:]
    private var order: [RichPreviewRenderer.Key] = []
    private(set) var byteCount = 0

    func value(for key: RichPreviewRenderer.Key) -> RichPreviewRenderer.Preview? {
        guard let value = values[key] else { return nil }
        touch(key)
        return value
    }

    func reusableEntry(for key: RichPreviewRenderer.Key) -> (renderedWidth: Int, preview: RichPreviewRenderer.Preview)? {
        if let exact = value(for: key) {
            return (key.width, exact)
        }
        let candidates = order.filter { $0.contentAndStyle == key.contentAndStyle && values[$0] != nil }
        guard !candidates.isEmpty else { return nil }

        if let unconstrained = candidates.last(where: { candidate in
            guard let preview = values[candidate] else { return false }
            return preview.size.width <= CGFloat(candidate.width) - 8
                && preview.size.width <= CGFloat(key.width) - 8
        }), let preview = value(for: unconstrained) {
            return (unconstrained.width, preview)
        }

        if let wider = candidates
            .filter({ $0.width >= key.width })
            .min(by: { $0.width < $1.width }),
           let preview = value(for: wider) {
            return (wider.width, preview)
        }

        return nil
    }

    func largestEntry(for style: RichPreviewRenderer.ContentStyle) -> RichPreviewRenderer.Preview? {
        values
            .compactMap { $0.key.contentAndStyle == style ? $0.value : nil }
            .max(by: { $0.size.width < $1.size.width })
    }

    func fallback(for key: RichPreviewRenderer.Key) -> RichPreviewRenderer.Preview? {
        if let reusable = reusableEntry(for: key) {
            return reusable.preview.fitting(width: CGFloat(key.width))
        }
        let narrower = order
            .filter { $0.contentAndStyle == key.contentAndStyle && $0.width < key.width && values[$0] != nil }
            .max(by: { $0.width < $1.width })
        return narrower.flatMap { value(for: $0) }?.fitting(width: CGFloat(key.width))
    }

    func insert(_ value: RichPreviewRenderer.Preview, for key: RichPreviewRenderer.Key) {
        let cost = value.memoryCost
        guard cost <= limit else { return }
        remove(key)
        while byteCount + cost > limit, let oldest = order.first { remove(oldest) }
        values[key] = value
        order.append(key)
        byteCount += cost
    }

    func removeAll() {
        values.removeAll()
        order.removeAll()
        byteCount = 0
    }

    private func touch(_ key: RichPreviewRenderer.Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    private func remove(_ key: RichPreviewRenderer.Key) {
        if let value = values.removeValue(forKey: key) { byteCount -= value.memoryCost }
        order.removeAll { $0 == key }
    }
}
