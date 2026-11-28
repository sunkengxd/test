import SwiftUI
import TributaryDesignSystem
import TributaryModel
import TributaryUI

/// Sheet for choosing which channels and groups feed into the timeline.
public struct SourcesPickerView: View {
    @State private var model: SourcesViewModel
    @Environment(\.dismiss) private var dismiss

    public init(model: SourcesViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        NavigationStack {
            content
                .navigationTitle("Sources")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .searchable(text: $model.query, prompt: "Search channels and groups")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            model.save()
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
        }
        .task { await model.load() }
        .interactiveDismissDisabled(model.hasChanges)
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 560, idealHeight: 680)
        #endif
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Loading your chats…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ContentUnavailableView {
                Label("Couldn't Load Chats", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message)
            } actions: {
                Button("Try Again") { Task { await model.load() } }
                    .buttonStyle(.glassProminent)
            }
        case .loaded:
            list
        }
    }

    private var list: some View {
        List {
            Section {
                FilterChips(model: model)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if model.visibleSources.isEmpty {
                ContentUnavailableView.search(text: model.query)
                    .listRowBackground(Color.clear)
            } else {
                if !model.channels.isEmpty {
                    Section {
                        ForEach(model.channels) { SourceRow(source: $0, model: model) }
                    } header: {
                        sectionHeader("Channels", count: model.channels.count)
                    }
                }
                if !model.groups.isEmpty {
                    Section {
                        ForEach(model.groups) { SourceRow(source: $0, model: model) }
                    } header: {
                        sectionHeader("Groups", count: model.groups.count)
                    }
                }
            }
        }
        .animation(.gentle, value: model.filter)
        .animation(.gentle, value: model.query)
        .safeAreaInset(edge: .bottom) { selectionSummary }
    }

    private func sectionHeader(_ title: LocalizedStringKey, count: Int) -> some View {
        HStack {
            Text(title)
            Text("\(count)").foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder private var selectionSummary: some View {
        HStack(spacing: 12) {
            Text("^[\(model.selection.count) source](inflect: true) selected")
                .font(.subheadline.weight(.semibold))
                .contentTransition(.numericText(value: Double(model.selection.count)))
            Spacer()
            Button(model.allVisibleSelected ? "Deselect Shown" : "Select Shown") {
                withAnimation(.snappyBounce) { model.toggleAllVisible() }
            }
            .buttonStyle(.glass)
            .disabled(model.visibleSources.isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .animation(.snappy, value: model.selection.count)
    }
}

private struct FilterChips: View {
    @Bindable var model: SourcesViewModel

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(Text("All"), .all)
                chip(Text("Channels"), .channels)
                chip(Text("Groups"), .groups)
                chip(Text("Selected"), .selected)
                ForEach(model.folders) { folder in
                    chip(Text(verbatim: folder.title), .folder(folder), systemImage: "folder")
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: Text, _ filter: SourcesViewModel.Filter, systemImage: String? = nil) -> some View {
        let isOn = model.filter == filter
        return Button {
            withAnimation(.snappyBounce) { model.select(filter) }
        } label: {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage) }
                title
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.secondary.opacity(0.12)), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SourceRow: View {
    let source: Source
    let model: SourcesViewModel

    var body: some View {
        let isSelected = model.isSelected(source)
        Button {
            withAnimation(.snappyBounce) { model.toggle(source) }
        } label: {
            HStack(spacing: 12) {
                AvatarView(source.avatar, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.5))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: isSelected)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var subtitle: String {
        let kind = source.kind == .channel ? String(localized: "Channel") : String(localized: "Group")
        return source.unreadCount > 0 ? "\(kind) · \(CountFormat.compact(source.unreadCount)) unread" : kind
    }
}
