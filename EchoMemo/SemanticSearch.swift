import Foundation
import NaturalLanguage

// Keep model calls off the main actor and never share a model across threads.
actor SemanticSearch {
    static let shared = SemanticSearch()
    enum Status: Equatable { case checking, ready, needsDownload, unavailable, failed }

    private lazy var sentences = NLEmbedding.sentenceEmbedding(for: .simplifiedChinese)
    private lazy var contextual = NLContextualEmbedding(language: .simplifiedChinese)
    private final class CachedVector {
        let text: String
        let vector: [Double]
        init(_ text: String, _ vector: [Double]) {
            self.text = text
            self.vector = vector
        }
    }
    private let cache = NSCache<NSString, CachedVector>()

    private init() { cache.countLimit = 512 }

    func status(download: Bool = false) async -> Status {
        if sentences != nil { return .ready }
        guard let contextual else { return .unavailable }
        if !contextual.hasAvailableAssets {
            guard download else { return .needsDownload }
            do {
                guard try await contextual.requestAssets() == .available else { return .failed }
            } catch { return .failed }
        }
        do { try contextual.load() } catch { return .failed }
        return .ready
    }

    // Only used for a miss. Never offer a vector match as a confirmed fact.
    func related(to question: String, in candidates: [Memory]) async throws -> [Memory] {
        guard !candidates.isEmpty, await status() == .ready,
              let query = vector(question) else { return [] }
        var scores: [(Memory, Double)] = []
        for record in candidates {
            try Task.checkCancellation()
            let key = record.id.uuidString as NSString
            let values: [Double]
            if let cached = cache.object(forKey: key), cached.text == record.text {
                values = cached.vector
            } else if let computed = vector(record.text) {
                values = computed
                cache.setObject(CachedVector(record.text, computed), forKey: key)
            } else { continue }
            guard values.count == query.count else { continue }
            let similarity = zip(query, values).reduce(0.0) { $0 + $1.0 * $1.1 }
            scores.append((record, similarity))
        }
        // Initial cutoffs for the two models; only suggest close matches.
        return Self.ranked(scores, threshold: sentences == nil ? 0.83 : 0.62)
    }

    static func ranked(_ candidates: [(Memory, Double)], threshold: Double) -> [Memory] {
        var scores = candidates.filter { $0.1.isFinite && $0.1 >= threshold }
        scores.sort { $0.1 == $1.1 ? $0.0.currentDate > $1.0.currentDate : $0.1 > $1.1 }
        guard let best = scores.first?.1 else { return [] }
        return scores.prefix(3).filter { $0.1 >= best - 0.04 }.map { $0.0 }
    }

    private func vector(_ text: String) -> [Double]? {
        let input = String(text.prefix(256))
        var values: [Double]
        if let sentences {
            guard let result = sentences.vector(for: input) else { return nil }
            values = result
        } else {
            guard let contextual,
                  let result = try? contextual.embeddingResult(for: input, language: .simplifiedChinese)
            else { return nil }
            let string = result.string
            var sum: [Double] = []
            result.enumerateTokenVectors(in: string.startIndex..<string.endIndex) { token, _ in
                if sum.isEmpty { sum = token }
                else if sum.count == token.count {
                    for index in sum.indices { sum[index] += token[index] }
                }
                return true
            }
            values = sum
        }
        // Normalizing the sum yields the same unit vector as normalizing its mean.
        let length = sqrt(values.reduce(0.0) { $0 + $1 * $1 })
        guard length.isFinite, length > 0 else { return nil }
        return values.map { $0 / length }
    }
}
