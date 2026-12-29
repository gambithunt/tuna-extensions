import AppKit
import Observation
import TunaKit

/// Sample data in the shape Tuna provides, for the load test and the preview.
@MainActor @Observable final class FakeModel: ThemeModel {
    var scene: ThemeScene
    let actions = ThemeActionSink()

    static let rows: [ScoreResult] = [("Notes", "note.text"), ("Current date", "calendar"), ("Messages", "message"), ("System Settings", "gear"), ("Safari", "safari"), ("Downloads", "folder"), ("Terminal", "terminal"), ("Music", "music.note"), ("Weather", "cloud.sun")].map { name, symbol in
        ScoreResult(object: SampleItem(id: name, title: name, symbol: symbol), score: 1, ranges: [0...1])
    }

    init() {
        scene = ThemeScene(activationViewState: .search, comboModeThemeStyle: .inherit, comboModePresentation: nil,
                           panes: [], results: nil, comboCheatsheet: nil,
                           status: ThemeStatusScene(showsTasksIndicator: false, showsUpdateIndicator: false),
                           isInlineActionRunning: false, animationsEnabled: true)
        show(.idle)
    }

    enum Step: String, CaseIterable { case idle, typed, results, second, action, target, editing, dictation, combo, status }

    func show(_ step: Step) {
        var active = SearchObjectRole.subject
        var filled = true
        var roles: [SearchObjectRole] = [.subject, .action]
        scene.results = nil
        scene.activationViewState = .search
        scene.status = ThemeStatusScene(showsTasksIndicator: step == .status, showsUpdateIndicator: step == .status, showsCatalogScanIndicator: step == .status)
        switch step {
        case .idle: filled = false
        case .action: active = .action
        case .target: active = .target; roles.append(.target)
        case .results, .second:
            scene.results = ThemeResultsScene(role: .subject, query: "no", items: Self.rows.map { ThemeResultScene(result: $0, detailText: "Open • just now") }, selectedResultID: Self.rows[step == .second ? 2 : 0].id, moreMenuRequest: nil, showingHistory: false, isLoading: false, viewStyle: .list, canCycleSortMode: true, resultsSortMode: .score, canToggleSearchMatchMode: true, searchMatchMode: .fuzzy)
        case .dictation:
            scene.activationViewState = .dictation(.listening(level: 0.6, prompt: "Listening", committedText: "", tentativeText: "", postTranscribeAction: .stageInTuna))
        case .combo: scene.activationViewState = .combo
        case .typed, .editing, .status: break
        }
        scene.panes = roles.map { role in
            let result = !filled || role == .target ? nil : Self.rows[role == .subject ? 0 : 5]
            return ThemePaneScene(role: role, input: filled && role == .subject ? "no" : nil, selectedResult: result, isActive: role == active,
                                  textEditor: step == .editing && role == .subject ? ThemeTextEditorScene(text: "A longer piece of text being edited in Tuna", isEditing: true) : nil)
        }
    }
}

final class SampleItem: CatalogItem, @unchecked Sendable {
    private let symbol: String
    init(id: String, title: String, symbol: String) { self.symbol = symbol; super.init(id: id, title: title, type: .entity) }
    override func image(size: Int) -> NSImage? { NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
}
