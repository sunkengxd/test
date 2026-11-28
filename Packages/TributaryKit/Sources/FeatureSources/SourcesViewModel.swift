import Foundation
import Observation
import TributaryData
import TributaryModel

@MainActor
@Observable
public final class SourcesViewModel {
    public enum Filter: Hashable {
        case all, channels, groups, selected
        case folder(SourceFolder)
    }

    public enum Phase: Equatable {
        case loading
        case loaded
        case failed(DisplayableError)
    }

    public private(set) var phase: Phase = .loading
    public private(set) var sources: [Source] = []
    public private(set) var folders: [SourceFolder] = []
    public private(set) var selection: Set<Source.ID> = []
    public private(set) var filter: Filter = .all
    public var query = ""

    private var folderMembers: [Int: Set<Source.ID>] = [:]
    private var initialSelection: Set<Source.ID> = []
    private let repository: any SourcesRepository

    public init(repository: any SourcesRepository) {
        self.repository = repository
    }

    public var hasChanges: Bool { selection != initialSelection }

    var visibleSources: [Source] {
        sources.filter { source in
            let matchesFilter = switch filter {
            case .all: true
            case .channels: source.kind == .channel
            case .groups: source.kind == .group
            case .selected: selection.contains(source.id)
            case .folder(let folder): folderMembers[folder.id]?.contains(source.id) ?? false
            }
            return matchesFilter && (query.isEmpty || source.title.localizedCaseInsensitiveContains(query))
        }
    }

    var channels: [Source] { visibleSources.filter { $0.kind == .channel } }
    var groups: [Source] { visibleSources.filter { $0.kind == .group } }

    func load() async {
        phase = .loading
        for await ids in repository.selectedSourceIDs() {
            selection = ids
            initialSelection = ids
            break
        }
        folders = repository.folders()
        do {
            sources = try await repository.availableSources()
            phase = .loaded
        } catch {
            phase = .failed(error as? DisplayableError ?? DisplayableError(error.localizedDescription))
        }
    }

    func isSelected(_ source: Source) -> Bool { selection.contains(source.id) }

    func toggle(_ source: Source) {
        if selection.contains(source.id) { selection.remove(source.id) } else { selection.insert(source.id) }
    }

    var allVisibleSelected: Bool {
        let visible = visibleSources
        return !visible.isEmpty && visible.allSatisfy { selection.contains($0.id) }
    }

    func toggleAllVisible() {
        let ids = Set(visibleSources.map(\.id))
        if allVisibleSelected { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    func save() {
        repository.setSelectedSourceIDs(selection)
        initialSelection = selection
    }

    func select(_ filter: Filter) {
        self.filter = filter
        Task { await loadFolderMembersIfNeeded() }
    }

    private func loadFolderMembersIfNeeded() async {
        guard case .folder(let folder) = filter, folderMembers[folder.id] == nil else { return }
        if let ids = try? await repository.sourceIDs(inFolder: folder.id) {
            folderMembers[folder.id] = Set(ids)
        }
    }
}
