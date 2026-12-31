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

    enum Step: String, CaseIterable { case idle, typed, results, second, action, target, editing, dictation, combo, grid, clipboard, status }

    func show(_ step: Step) {
        var active = SearchObjectRole.subject
        var filled = true
        var roles: [SearchObjectRole] = [.subject, .action]
        scene.results = nil
        scene.comboCheatsheet = nil
        scene.activationViewState = .search
        scene.status = ThemeStatusScene(showsTasksIndicator: step == .status, showsUpdateIndicator: step == .status, showsCatalogScanIndicator: step == .status)
        switch step {
        case .idle: filled = false
        case .action: active = .action
        case .target: active = .target; roles.append(.target)
        case .results, .second, .grid, .clipboard:
            scene.results = ThemeResultsScene(role: .subject, query: "no", items: Self.rows.map { ThemeResultScene(result: $0, detailText: "Open • just now") }, selectedResultID: Self.rows[step == .second || step == .clipboard ? 2 : 0].id, moreMenuRequest: nil, showingHistory: false, isLoading: false, viewStyle: step == .grid ? .grid : step == .clipboard ? .masterDetail : .list, canCycleSortMode: true, resultsSortMode: .score, canToggleSearchMatchMode: true, searchMatchMode: .fuzzy)
        case .dictation:
            scene.activationViewState = .dictation(.listening(level: 0.6, prompt: "Listening", committedText: "", tentativeText: "", postTranscribeAction: .stageInTuna))
        case .combo:
            scene.activationViewState = .combo
            let items = [("s", "Safari", "/Applications/Safari.app", "safari"), ("f", "Finder", "/System/Library/CoreServices/Finder.app", "folder"), ("m", "Messages", "/System/Applications/Messages.app", "message"), ("d", "Downloads", "~/Downloads", "arrow.down.circle")].map { key, title, detail, symbol in
                ComboModeCheatsheetModel.Item(id: UUID(), key: key, title: title, detail: detail, kind: .action(typeLabel: "Open"), icon: .init(source: .systemSymbol(name: symbol, tintColor: nil)), isKeyMissing: false, depth: 0)
            }
            scene.comboCheatsheet = ThemeComboCheatsheetScene(model: ComboModeCheatsheetModel(title: "Combo", keySequence: [], items: items, isRoot: true, hint: nil), showsIcons: true, showsDetails: true)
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
