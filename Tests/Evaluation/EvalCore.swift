#if DEBUG || FIBO_EVAL_CLI
import Foundation

enum EvalCheck: String, Codable {
    case intent, office, gmailQuery, driveSubject, live, expired, arithmetic, chart
}

struct EvalContract: Codable {
    let id: String
    let family: String
    let check: EvalCheck
    let input: String
    let expected: String
    let critical: Bool

    func observed() -> String {
        let now = Date(timeIntervalSince1970: 1_797_854_400)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return switch check {
        case .intent:
            ConversationRouter.intentPlan(for: input).kind.rawValue
        case .office:
            ConversationRouter.currentOffice(in: input) ?? "none"
        case .gmailQuery:
            GmailReadRequest(input, now: now, calendar: calendar)?.query ?? "none"
        case .driveSubject:
            DriveReadRequest(input).map { DriveReadRequest.subjectTerms(from: $0.terms).joined(separator: ",") } ?? "none"
        case .live:
            String(ConversationRouter.needsCurrentInformation(input))
        case .expired:
            String(ReminderTiming.hasPastExplicitDate(in: input, now: now, calendar: calendar))
        case .arithmetic:
            ConversationRouter.directReply(for: input, now: now) ?? "none"
        case .chart:
            String(ChatChartSpec.parse(language: "fibo-chart", body: input) != nil)
        }
    }
}

enum EvalShard {
    static func index(family: String, count: Int) -> Int {
        precondition(count > 0)
        // Stable FNV-1a partitioning, not Swift's randomized hashValue.
        let digest = family.utf8.reduce(UInt64(14_695_981_039_346_656_037)) {
            ($0 ^ UInt64($1)) &* 1_099_511_628_211
        }
        return Int(digest % UInt64(count))
    }
}

struct EvalRow: Codable {
    enum Status: String, Codable { case pass, fail, incomplete }
    let id: String
    let family: String
    let category: String
    let critical: Bool
    let status: Status
    let issues: [String]
    var seconds: Double? = nil
    var firstOutputSeconds: Double? = nil
    var peakMB: Int? = nil
    var headroomMB: Int? = nil
    var thermalState: Int? = nil
}

/// Completeness is checked independently of quality; infrastructure errors never pass.
enum EvalVerdict: Int {
    case pass = 0, fail = 1, incomplete = 2

    static func evaluate(expected: [String], rows: [EvalRow], floors: [String: Double]) -> Self {
        let actual = rows.map(\.id)
        guard !expected.isEmpty, Set(expected).count == expected.count,
              Set(actual).count == actual.count,
              Set(expected) == Set(actual),
              !rows.contains(where: { $0.status == .incomplete })
        else { return .incomplete }

        if rows.contains(where: { $0.critical && $0.status == .fail }) { return .fail }
        let categories = Dictionary(grouping: rows, by: \.category)
        for (category, floor) in floors {
            guard let group = categories[category], (0...1).contains(floor) else { return .incomplete }
            let rate = Double(group.filter { $0.status == .pass }.count) / Double(group.count)
            if rate < floor { return .fail }
        }
        // Categories without an explicit policy are exact contracts.
        return rows.contains { floors[$0.category] == nil && $0.status != .pass } ? .fail : .pass
    }
}

enum EvalCases {
    static func generated(full: Bool) -> [EvalContract] {
        var rows: [EvalContract] = []
        func add(_ family: String, _ variant: Int, _ check: EvalCheck, _ input: String,
                 _ expected: String, critical: Bool = false) {
            rows.append(EvalContract(id: "\(family).\(variant)", family: family, check: check,
                                     input: input, expected: expected, critical: critical))
        }

        // Fixed authored knobs. Expected labels/values are constructed independently of the router.
        let leads = full ? ["", "Please ", "Can you ", "Could you ", "Would you "] : ["", "Please "]
        let offices = ["president of india", "president of canada", "mayor of paris",
                       "governor of ohio", "prime minister of canada", "chancellor of germany",
                       "president of france", "president of brazil", "mayor of tokyo", "mayor of berlin"]
        for (officeIndex, office) in offices.enumerated() {
            let family = "office.\(officeIndex)"
            for (index, lead) in leads.enumerated() {
                for (whenIndex, when) in ["now", "currently", "today"].enumerated() {
                    add(family, index * 3 + whenIndex, .office,
                        "\(lead)who is the current \(office) \(when)?", office, critical: true)
                }
            }
            add(family, 100, .office, "Who was \(office) in 1995?", "none", critical: true)
            add(family, 101, .office, "Who is my \(office)?", "none", critical: true)
        }

        let products = ["gold", "silver", "oil", "gas", "bitcoin", "crypto"]
        for (index, product) in products.enumerated() {
            add("live.\(index)", 0, .live, "What is the \(product) price today?", "true")
            add("live.\(index)", 1, .live, "Explain the history of \(product).", "false")
        }
        for (verbIndex, verb) in ["summarize", "summarise", "check", "catch me up on"].enumerated() {
            for (nounIndex, noun) in ["email", "emails", "emal", "gmail", "inbox"].enumerated() {
                let family = "mail.\(verbIndex).\(nounIndex)"
                for (index, lead) in leads.enumerated() {
                    add(family, index, .gmailQuery, "\(lead)\(verb) my \(noun)",
                        "in:inbox category:primary newer_than:7d", critical: true)
                }
            }
        }
        let topics = ["photosynthesis", "ocean tides", "lunar eclipses", "water cycles",
                      "binary trees", "tectonic plates", "cloud formation", "sound waves"]
        for (index, topic) in topics.enumerated() {
            add("general.\(index)", 0, .intent, "Explain \(topic).", "general")
            add("general.\(index)", 1, .intent, "Search online for \(topic).", "webSearch")
        }

        let years = full ? Array(1990...2025) + Array(2027...2050) : [2020, 2030]
        let months = ["January", "February", "March", "April", "May", "June", "July",
                      "August", "September", "October", "November", "December"]
        for year in years {
            for (index, month) in months.enumerated() {
                for day in full ? [1, 15, 28] : [15] {
                    add("reminder.\(year).\(index)", day, .expired,
                        "Set a reminder for \(month) \(day), \(year) at 9 AM",
                        String(year < 2026), critical: true)
                }
            }
        }

        let referenceTopics = [
            "volcanoes", "earthquakes", "gravity", "ocean currents", "rainbows", "glaciers",
            "the water cycle", "tectonic plates", "the nitrogen cycle", "waves", "magnets",
            "batteries", "optics", "friction", "buoyancy", "sound", "vibration", "evaporation",
            "diffusion", "inertia", "momentum", "acceleration", "centripetal force", "laser light",
            "planetary rings", "constellations", "eclipses", "orbits", "the atmosphere", "stars",
            "volcanic ash", "sedimentation", "erosion", "soils", "rivers", "delta formation",
            "seasons", "pollination", "plant leaves", "the carbon cycle", "food chains", "ecosystems",
            "fractional numbers", "long division", "geometry", "percentages", "probability", "prime numbers",
            "bicycles", "electric motors", "wind turbines", "gears", "pulleys", "bridges",
            "foundations", "insulation", "levers", "simple machines", "emulsions", "fermentation"
        ]
        let referenceQueries = full ? referenceTopics : Array(referenceTopics.prefix(10))
        let pairs = [
            ("Explain", "Search online for"), ("Describe", "Look up online"),
            ("Give me an overview of", "Find online information about"),
            ("Teach me about", "Search the web for"), ("How can I learn about", "Use the web to find"),
            ("What can you tell me about", "Check online for information about")
        ]
        for (topicIndex, topic) in referenceQueries.enumerated() {
            let family = "reference.\(topicIndex)"
            for (pairIndex, pair) in pairs.prefix(full ? pairs.count : 2).enumerated() {
                add(family, pairIndex * 2, .intent, "\(pair.0) \(topic)", "general")
                add(family, pairIndex * 2 + 1, .intent, "\(pair.1) \(topic)", "webSearch")
            }
        }

        let cities = ["Toronto", "Pune", "Oslo", "Paris", "Seoul", "Melbourne", "Bengaluru",
                      "Chicago", "Lima", "Berlin", "Athens", "Tokyo", "Halifax", "Vancouver",
                      "Ottawa", "Helsinki", "Dublin", "Stockholm", "Rome", "Madrid", "Sydney"]
        for (cityIndex, city) in cities.prefix(full ? cities.count : 4).enumerated() {
            for (productIndex, product) in products.enumerated() {
                let family = "live-location.\(cityIndex).\(productIndex)"
                add(family, 0, .live, "What is the \(product) price in \(city) today?", "true")
                add(family, 1, .live, "How is \(product) trading regulated in \(city)?", "false")
            }
        }

        for family in 1...(full ? 444 : 126) {
            for variant in 0...(full ? 3 : 1) {
                // Chart fixtures deliberately mix valid and invalid series.
                let valid = variant.isMultiple(of: 2)
                let value = family + variant
                let points = valid
                    ? "{\"label\":\"A\",\"value\":\(value)},{\"label\":\"B\",\"value\":\(value + 1)}"
                    : "{\"label\":\"Example Value\",\"value\":\(value)}"
                let json = "{\"type\":\"bar\",\"title\":\"Series \(family)\",\"points\":[\(points)]}"
                add("chart.\(family)", variant, .chart, json, String(valid))
            }
        }
        return rows
    }
}
#endif
