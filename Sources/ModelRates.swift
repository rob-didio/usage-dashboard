import Foundation

// T3 caches USD per token. Look up each request independently because
// context thresholds, service tiers and even models can change within a minute.
struct ModelRate {
    private let rates: [String: Double]
    private let thresholds: [Int]

    init(_ fields: [String: Any]) {
        rates = fields.compactMapValues { $0 as? Double }
        thresholds = Set(fields.keys.compactMap { key -> Int? in
            let parts = key.components(separatedBy:"_above_")
            guard parts.count == 2, let size = parts.last?.components(separatedBy:"k_tokens").first,
                  key.contains("k_tokens"), let k = Int(size), k > 0, k < 1000000 else { return nil }
            return k
        }).sorted()
    }

    func couldUseLongContext(_ input: Int) -> Bool {
        thresholds.contains { input > $0 * 1000 }
    }

    func cost(tokens: Tokens, writes: Int, tier: String, perRequest: Bool = true) -> Double? {
        guard tokens.input >= 0, tokens.output >= 0, tokens.cached >= 0, writes >= 0,
              tokens.cached <= tokens.input, writes <= tokens.input - tokens.cached else { return nil }
        let suffix: String
        switch tier {
        case "", "default", "standard", "auto": suffix = ""
        case "priority", "ultrafast", "flex", "fast": suffix = "_" + tier
        default: return nil
        }
        let threshold = thresholds.last { perRequest && tokens.input > $0 * 1000 }
        let context = threshold.map { "_above_\($0)k_tokens" } ?? ""
        func charge(_ key: String, _ count: Int) -> Double? {
            if count == 0 { return 0 }
            guard let price = rates[key + context + suffix] ?? rates[key + suffix],
                  price.isFinite, price >= 0 else { return nil }
            return price * Double(count)
        }
        guard let input = charge("input_cost_per_token", tokens.input - tokens.cached - writes),
              let reads = charge("cache_read_input_token_cost", tokens.cached),
              let creation = charge("cache_creation_input_token_cost", writes),
              let output = charge("output_cost_per_token", tokens.output) else { return nil }
        let value = input + reads + creation + output
        return value.isFinite ? value : nil
    }
}

// Only keep rates for models on the board. A missing or invalid cache must
// leave the token meter working and never substitute a free or unrelated rate.
struct ModelRates {
    private var modified: Date?
    private var models = Set<String>()
    private var prices = [String:ModelRate]()
    private var antigravityPrices = [String:ModelRate]()

    // Antigravity can append the thinking level to the model ID. T3's
    // Gemini API prices may be keyed by the base model under "gemini/".
    private func geminiAliases(_ model: String) -> [String] {
        guard model.hasPrefix("gemini-") else { return [] }
        var keys = ["gemini/" + model]
        if let split = model.lastIndex(of:"-"),
           ["minimal","low","medium","high","xhigh"].contains(model[model.index(after:split)...]) {
            let base = String(model[..<split])
            keys += [base, "gemini/" + base]
        }
        return keys
    }

    mutating func update(directory: URL, models requested: Set<String>) {
        let url = directory.appendingPathComponent("usage-model-rates.json")
        guard !requested.isEmpty,
              let info = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? 0) < 64 << 20,
              let date = info.contentModificationDate else { self = ModelRates(); return }
        if modified == date && requested.isSubset(of:models) { return }
        modified = date
        models = requested
        prices.removeAll()
        antigravityPrices.removeAll()
        guard let data = try? Data(contentsOf:url),
              let document = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let table = document["document"] as? [String:Any] else { return }
        for model in models {
            if let fields = table[model] as? [String:Any] {
                prices[model] = ModelRate(fields)
            } else if let fields = geminiAliases(model).lazy.compactMap({ table[$0] as? [String:Any] }).first {
                antigravityPrices[model] = ModelRate(fields)
            }
        }
    }

    subscript(model: String, driver: String) -> ModelRate? {
        prices[model] ?? (driver == "antigravity" ? antigravityPrices[model] : nil)
    }
}
