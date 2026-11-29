import SwiftUI
import TributaryDesignSystem
import TributaryModel

public struct AttachmentView: View {
    private let attachment: Attachment
    private let accent: Color
    private let onVote: (([Int]) -> Void)?

    /// `onVote` receives TDLib's 0-based option ids; an empty list retracts the vote.
    public init(_ attachment: Attachment, accent: Color, onVote: (([Int]) -> Void)? = nil) {
        self.attachment = attachment
        self.accent = accent
        self.onVote = onVote
    }

    public var body: some View {
        switch attachment {
        case .document(let name, let size, _, let file):
            FileRow(icon: "doc.fill", title: name, subtitle: size.formatted(.byteCount(style: .file)), file: file, accent: accent)
        case .audio(let title, let performer, let duration, let file):
            AudioRow(title: title, performer: performer, duration: duration, file: file, accent: accent)
        case .voice(let duration, let waveform, let file):
            VoiceRow(duration: duration, waveform: waveform, file: file, accent: accent)
        case .sticker(let sticker):
            AnimatedStickerView(sticker: sticker)
                .frame(width: 160, height: 160)
        case .poll(let poll):
            PollView(poll: poll, accent: accent, onVote: onVote)
        case .link(let link):
            LinkCardView(link: link, accent: accent)
        case .unsupported(let label):
            Label(label, systemImage: "info.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 12, style: .continuous))
        }
    }
}

/// Downloads on tap, then offers to open/share the file.
private struct FileRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let file: FileRef
    let accent: Color

    @Environment(\.mediaLoader) private var loader
    @Environment(\.openURL) private var openURL
    @State private var progress: Double?
    @State private var localURL: URL?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(accent.gradient)
                if let progress, localURL == nil {
                    Circle()
                        .trim(from: 0, to: max(progress, 0.03))
                        .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(6)
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                } else {
                    Image(systemName: localURL == nil ? "arrow.down" : icon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let localURL {
                ShareLink(item: localURL) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
            }
        }
        .contentShape(.rect)
        .onTapGesture { Task { await tapped() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func tapped() async {
        if let localURL { openURL(localURL); return }
        guard progress == nil else { return }
        progress = 0
        for await update in loader.download(file, .full) {
            switch update {
            case .downloading(let fraction): withAnimation(.linear(duration: 0.2)) { progress = fraction }
            case .completed(let url): withAnimation(.snappyBounce) { localURL = url }
            }
        }
        progress = nil
    }
}

/// Shared play/pause button for audio rows.
private struct PlayButton: View {
    let state: AudioPlaybackController.State
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(accent.gradient)
                if state == .loading {
                    ProgressView().tint(.white).controlSize(.small)
                } else {
                    Image(systemName: state == .playing ? "pause.fill" : "play.fill")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(state == .playing ? "Pause" : "Play")
    }
}

private struct VoiceRow: View {
    let duration: Int
    let waveform: Data
    let file: FileRef
    let accent: Color

    @Environment(\.audioPlayback) private var playback
    @Environment(\.mediaLoader) private var loader

    var body: some View {
        let state = playback?.state(for: file) ?? .idle
        let progress = playback?.progress(for: file) ?? 0
        HStack(spacing: 12) {
            PlayButton(state: state, accent: accent) {
                playback?.toggle(file, isVoice: true, loader: loader)
            }
            let samples = Self.samples(from: waveform)
            ZStack {
                WaveformShape(samples: samples).fill(accent.opacity(0.35))
                WaveformShape(samples: samples).fill(accent)
                    .mask(alignment: .leading) {
                        GeometryReader { proxy in
                            Rectangle().frame(width: proxy.size.width * progress)
                        }
                    }
            }
            .frame(height: 22)
            .overlay {
                // Tap the waveform to seek.
                GeometryReader { proxy in
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture(coordinateSpace: .local) { location in
                            guard state != .idle else { return }
                            playback?.seek(to: min(max(location.x / max(proxy.size.width, 1), 0), 1))
                        }
                }
            }
            Text(DurationFormat.clock(state == .idle ? duration : Int(playback?.elapsed ?? 0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Voice message, \(DurationFormat.clock(duration))")
    }

    /// Telegram packs 5-bit samples into the waveform blob.
    static func samples(from data: Data) -> [CGFloat] {
        let bytes = [UInt8](data)
        let count = bytes.count * 8 / 5
        guard count > 0 else { return Array(repeating: 0.2, count: 40) }
        return (0..<count).map { index in
            let bit = index * 5
            let byte = bit / 8, shift = bit % 8
            var value = Int(bytes[byte]) >> shift
            if shift > 3, byte + 1 < bytes.count { value |= Int(bytes[byte + 1]) << (8 - shift) }
            return max(CGFloat(value & 31) / 31, 0.08)
        }
    }
}

private struct WaveformShape: Shape {
    let samples: [CGFloat]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let bars = min(samples.count, Int(rect.width / 3.5))
        guard bars > 0 else { return path }
        let step = Double(samples.count) / Double(bars)
        for bar in 0..<bars {
            let sample = samples[min(Int(Double(bar) * step), samples.count - 1)]
            let height = max(rect.height * sample, 2)
            path.addRoundedRect(in: CGRect(x: CGFloat(bar) * 3.5, y: rect.midY - height / 2, width: 2, height: height),
                                cornerSize: CGSize(width: 1, height: 1))
        }
        return path
    }
}

private struct AudioRow: View {
    let title: String
    let performer: String
    let duration: Int
    let file: FileRef
    let accent: Color

    @Environment(\.audioPlayback) private var playback
    @Environment(\.mediaLoader) private var loader

    var body: some View {
        let state = playback?.state(for: file) ?? .idle
        HStack(spacing: 12) {
            PlayButton(state: state, accent: accent) {
                playback?.toggle(file, isVoice: false, loader: loader)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if state == .idle {
                    Text([performer, DurationFormat.clock(duration)].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    ProgressView(value: playback?.progress(for: file) ?? 0)
                        .tint(accent)
                    Text("\(DurationFormat.clock(Int(playback?.elapsed ?? 0))) / \(DurationFormat.clock(duration))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .animation(.gentle, value: state == .idle)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Polls you can vote in. Single-choice polls vote on tap; multiple-choice ones collect a
/// selection first. Results animate in once you've voted.
private struct PollView: View {
    let poll: PollSummary
    let accent: Color
    let onVote: (([Int]) -> Void)?

    @State private var selection: Set<Int> = []
    @State private var pendingVote: Set<Int>?

    private var canVote: Bool { onVote != nil && !poll.isClosed && !poll.hasVoted && pendingVote == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(poll.question).font(.headline)
            Text(kindLabel).font(.caption).foregroundStyle(.secondary)

            ForEach(poll.options) { option in
                optionRow(option)
            }

            if poll.isQuiz, poll.showsResults, let explanation = poll.explanation {
                Label(explanation, systemImage: "lightbulb")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("^[\(poll.totalVoters) vote](inflect: true)")
                    .contentTransition(.numericText(value: Double(poll.totalVoters)))
                Spacer()
                if canVote, poll.allowsMultipleAnswers {
                    Button("Vote") { submit(selection) }
                        // Not glass: interactive glass inside feed cells breaks the hosting hierarchy.
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .disabled(selection.isEmpty)
                } else if poll.hasVoted, poll.allowsRevoting, !poll.isClosed, onVote != nil {
                    Button("Retract Vote") { onVote?([]) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.07), in: .rect(cornerRadius: 14, style: .continuous))
        .animation(.gentle, value: poll)
        .sensoryFeedback(.success, trigger: poll.hasVoted) { old, new in !old && new }
        .onChange(of: poll.hasVoted) { pendingVote = nil }
    }

    private var kindLabel: LocalizedStringKey {
        switch (poll.isQuiz, poll.isAnonymous, poll.isClosed) {
        case (_, _, true): "Final results"
        case (true, true, _): "Anonymous quiz"
        case (true, false, _): "Quiz"
        case (false, true, _): poll.allowsMultipleAnswers ? "Anonymous poll · multiple answers" : "Anonymous poll"
        case (false, false, _): poll.allowsMultipleAnswers ? "Public poll · multiple answers" : "Public poll"
        }
    }

    @ViewBuilder private func optionRow(_ option: PollSummary.Option) -> some View {
        let showsResults = poll.showsResults
        let isSelected = selection.contains(option.index) || (pendingVote?.contains(option.index) ?? false)
        Button {
            guard canVote else { return }
            if poll.allowsMultipleAnswers {
                if selection.contains(option.index) { selection.remove(option.index) } else { selection.insert(option.index) }
            } else {
                submit([option.index])
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    if showsResults {
                        resultBadge(option)
                    } else {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? accent : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    Text(option.text).font(.subheadline).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if showsResults {
                        Text("\(option.votePercentage)%")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .contentTransition(.numericText(value: Double(option.votePercentage)))
                    }
                }
                if showsResults {
                    GeometryReader { proxy in
                        Capsule().fill(barColor(option).opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule().fill(barColor(option))
                                    .frame(width: proxy.size.width * CGFloat(option.votePercentage) / 100)
                            }
                    }
                    .frame(height: 5)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!canVote && !showsResults)
        .accessibilityAddTraits(option.isChosen ? .isSelected : [])
    }

    @ViewBuilder private func resultBadge(_ option: PollSummary.Option) -> some View {
        if poll.isQuiz, option.isCorrect {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else if poll.isQuiz, option.isChosen {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        } else if option.isChosen {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
        } else {
            Image(systemName: "circle").hidden()
        }
    }

    private func barColor(_ option: PollSummary.Option) -> Color {
        if poll.isQuiz { return option.isCorrect ? .green : (option.isChosen ? .red : .secondary) }
        return option.isChosen ? accent : accent.opacity(0.6)
    }

    private func submit(_ indices: Set<Int>) {
        pendingVote = indices
        selection = []
        onVote?(indices.sorted())
    }
}

private struct LinkCardView: View {
    let link: LinkCard
    let accent: Color
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(link.url) } label: {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(link.siteName).font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                    if !link.title.isEmpty { Text(link.title).font(.subheadline.weight(.semibold)).lineLimit(2) }
                    if !link.summary.isEmpty {
                        Text(link.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let image = link.image {
                    RemoteImage(file: image, preview: nil, maxPixelSize: 240)
                        .frame(width: 64, height: 64)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(10)
            .background(accent.opacity(0.08), in: .rect(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .foregroundStyle(.primary)
    }
}
