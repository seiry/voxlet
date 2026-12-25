import Foundation

enum Pricing {
    static let defaultCustomPrice = LiveModelCatalog.entries[0].price

    /// Settings → Usage: applies to model IDs that are not in the catalog.
    static var customPrice: ModelPrice {
        ModelPrice(
            audioInputPerMillion: Prefs.double(Prefs.priceAudioInputPerMillion),
            textOutputPerMillion: Prefs.double(Prefs.priceTextOutputPerMillion)
        )
    }

    static func price(for model: String) -> ModelPrice {
        LiveModelCatalog.price(of: model) ?? customPrice
    }

    static func cost(of usage: GeminiUsage, model: String) -> Double {
        let price = price(for: model)
        // Text prompt tokens are negligible for transcription and are billed like audio here.
        return Double(usage.audioInputTokens + usage.textInputTokens) * price.audioInputPerMillion / 1_000_000
            + Double(usage.outputTokens) * price.textOutputPerMillion / 1_000_000
    }

    static func formatted(_ dollars: Double) -> String {
        if dollars == 0 { return "$0" }
        if dollars < 0.01 { return String(format: "$%.4f", dollars) }
        return String(format: "$%.2f", dollars)
    }
}

struct UsageRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var audioSeconds: Double
    var usage: GeminiUsage
    var characters: Int
    /// Missing in records written before 2026-12-25, when the previous model was the default.
    var model: String?

    var cost: Double { Pricing.cost(of: usage, model: model ?? LiveModelCatalog.previous) }
}

struct UsageSummary {
    var sessions = 0
    var audioSeconds = 0.0
    var tokens = 0
    var cost = 0.0

    mutating func add(_ record: UsageRecord) {
        sessions += 1
        audioSeconds += record.audioSeconds
        tokens += record.usage.totalTokens
        cost += record.cost
    }
}

/// Per-session token counts, persisted as JSON. Costs are computed at read time from the price of each record's model.
final class UsageStore: ObservableObject {
    static let shared = UsageStore()

    @Published private(set) var records: [UsageRecord] = []

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Voxlet", isDirectory: true).appendingPathComponent("usage.json")
    }()

    private init() {
        load()
    }

    func add(_ record: UsageRecord) {
        records.append(record)
        save()
    }

    func reset() {
        records.removeAll()
        save()
    }

    func summary(since start: Date? = nil) -> UsageSummary {
        var summary = UsageSummary()
        for record in records where start.map({ record.date >= $0 }) ?? true {
            summary.add(record)
        }
        return summary
    }

    var startOfToday: Date { Calendar.current.startOfDay(for: Date()) }

    var startOfMonth: Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? startOfToday
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        records = (try? decoder.decode([UsageRecord].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(records) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}
