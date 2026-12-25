import Foundation

struct ModelPrice: Equatable {
    var audioInputPerMillion: Double
    var textOutputPerMillion: Double
}

/// Google's list prices in USD, read 2026-12-25, the same on both platforms:
/// aistudio.google.com/docs/pricing and cloud.google.com/gemini-enterprise-agent-platform/generative-ai/pricing
enum LiveModelCatalog {
    static let current = "gemini-transcribe-live-1"
    static let previous = "gemini-3.5-transcribe-live"

    static let entries: [(id: String, price: ModelPrice)] = [
        (current, ModelPrice(audioInputPerMillion: 2.50, textOutputPerMillion: 15.00)),
        (previous, ModelPrice(audioInputPerMillion: 3.50, textOutputPerMillion: 21.00)),
    ]

    static var ids: [String] { entries.map(\.id) }

    static func price(of id: String) -> ModelPrice? {
        entries.first { $0.id == id }?.price
    }
}
