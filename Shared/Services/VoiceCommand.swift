import Foundation

/// What Adam said, reduced to a title and an optional season or episode.
/// "Pull up Game of Thrones" -> title. "Add The Bear season two to my library" -> title, season 2, add.
struct VoiceCommand: Equatable {
    var title: String
    var season: Int?
    var episode: Int?
    var wholeSeries = false
    var wantsAdd = false

    private static let leads = [
        "hey dionysus", "dionysus", "can you", "could you", "please", "i want to", "i wanna", "let's",
        "pull up", "bring up", "show me", "look up", "search for", "search", "find me", "find",
        "add", "download", "grab", "get me", "get", "queue up", "queue", "play", "open", "watch",
    ]
    private static let addVerbs: Set<String> = ["add", "download", "grab", "get me", "get", "queue up", "queue"]
    private static let tails = [
        "to my library", "to the library", "to library", "into my library", "in my library",
        "to dionysus", "in dionysus", "on dionysus", "for me", "please", "now",
    ]
    private static let numbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5,
        "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10, "last": -1,
    ]

    init(title: String, season: Int? = nil, episode: Int? = nil, wholeSeries: Bool = false, wantsAdd: Bool = false) {
        self.title = title; self.season = season; self.episode = episode; self.wholeSeries = wholeSeries; self.wantsAdd = wantsAdd
    }

    init(parsing raw: String, forceAdd: Bool = false) {
        var s = " " + raw.lowercased()
            .replacingOccurrences(of: "[,.!?]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces) + " "
        var add = forceAdd
        // Leading verbs, repeatedly: "hey dionysus can you pull up ..."
        var changed = true
        while changed {
            changed = false
            for lead in Self.leads where s.hasPrefix(" \(lead) ") {
                if Self.addVerbs.contains(lead) { add = true }
                s = String(s.dropFirst(lead.count + 1)); changed = true; break
            }
        }
        for tail in Self.tails where s.hasSuffix(" \(tail) ") { s = String(s.dropLast(tail.count + 1)) }

        let whole = ["the whole series", "whole series", "the full series", "full series", "all seasons", "every season", "the complete series", "complete series", "the whole show", "whole show"]
        var wholeSeries = false
        for w in whole where s.contains(" \(w) ") { wholeSeries = true; s = s.replacingOccurrences(of: " \(w) ", with: " ") }

        func number(_ token: String) -> Int? { Int(token) ?? Self.numbers[token] }
        var season: Int?, episode: Int?
        // s02e05 / s2
        if let m = s.range(of: " s(\\d{1,2})(e(\\d{1,3}))? ", options: .regularExpression) {
            let tok = s[m].trimmingCharacters(in: .whitespaces).dropFirst()
            let parts = tok.split(separator: "e")
            season = Int(parts[0]); if parts.count > 1 { episode = Int(parts[1]) }
            s.replaceSubrange(m, with: " ")
        }
        // "season two episode four", "the second season"
        let words = s.split(separator: " ").map(String.init)
        var keep: [String] = []
        var i = 0
        while i < words.count {
            let w = words[i]
            if (w == "season" || w == "series"), i + 1 < words.count, let n = number(words[i + 1]) { season = n; i += 2; continue }
            if w == "episode", i + 1 < words.count, let n = number(words[i + 1]) { episode = n; i += 2; continue }
            if let n = Self.numbers[w], i + 1 < words.count, words[i + 1] == "season" { season = n; i += 2; if keep.last == "the" { keep.removeLast() }; continue }
            keep.append(w); i += 1
        }
        while let last = keep.last, ["of", "from", "the", "and"].contains(last) { keep.removeLast() }
        while let first = keep.first, ["of", "from", "for"].contains(first) { keep.removeFirst() }

        self.title = keep.joined(separator: " ")
        self.season = season
        self.episode = episode
        self.wholeSeries = wholeSeries
        self.wantsAdd = add
    }
}
