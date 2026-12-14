import AppIntents

/// "Hey Siri, add to Dionysus" -> "What should I add?" -> "Game of Thrones season two".
struct AddTitleIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to library"
    static let description = IntentDescription("Find a title and pick a source to add.")
    static let openAppWhenRun = true

    @Parameter(title: "Title", requestValueDialog: "What should I add?")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult {
        WatchState.shared.run(query, forceAdd: true)
        return .result()
    }
}

/// "Hey Siri, pull up something in Dionysus" -> "What should I find?" -> "The Bear".
struct FindTitleIntent: AppIntent {
    static let title: LocalizedStringResource = "Find a title"
    static let description = IntentDescription("Look up a movie or show.")
    static let openAppWhenRun = true

    @Parameter(title: "Title", requestValueDialog: "What should I find?")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult {
        WatchState.shared.run(query)
        return .result()
    }
}

struct DionysusShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTitleIntent(),
            phrases: [
                "Add to \(.applicationName)",
                "Add something to \(.applicationName)",
                "Download with \(.applicationName)",
                "Get something on \(.applicationName)",
            ],
            shortTitle: "Add",
            systemImageName: "plus.circle.fill"
        )
        AppShortcut(
            intent: FindTitleIntent(),
            phrases: [
                "Find in \(.applicationName)",
                "Search \(.applicationName)",
                "Pull up something in \(.applicationName)",
                "Look up something in \(.applicationName)",
            ],
            shortTitle: "Find",
            systemImageName: "magnifyingglass"
        )
    }
}
