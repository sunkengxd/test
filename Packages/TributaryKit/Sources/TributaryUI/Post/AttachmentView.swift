import SwiftUI
import TributaryDesignSystem
import TributaryModel

public struct AttachmentView: View {
    private let attachment: Attachment
    private let accent: Color

    public init(_ attachment: Attachment, accent: Color) {
        self.attachment = attachment
        self.accent = accent
    }

    public var body: some View {
        switch attachment {
        case .document(let name, let size, _, let file):
            FileRow(icon: "doc.fill", title: name, subtitle: size.formatted(.byteCount(style: .file)), file: file, accent: accent)
        case .audio(let title, let performer, let duration, let file):
            FileRow(icon: "music.note", title: title,
                    subtitle: [performer, DurationFormat.clock(duration)].filter { !$0.isEmpty }.joined(separator: " · "),
                    file: file, accent: accent)
        case .voice(let duration, let waveform, _):
            VoiceRow(duration: duration, waveform: waveform, accent: accent)
        case .sticker(_, let file, _):
            RemoteImage(file: file, preview: nil, priority: .preview, maxPixelSize: 512, contentMode: .fit)
                .frame(width: 160, height: 160)
        case .poll(let poll):
            PollView(poll: poll, accent: accent)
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

private struct VoiceRow: View {
    let duration: Int
    let waveform: Data
    let accent: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(accent.gradient, in: .circle)
            WaveformShape(samples: Self.samples(from: waveform))
                .fill(accent.opacity(0.7))
                .frame(height: 22)
            Text(DurationFormat.clock(duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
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

private struct PollView: View {
    let poll: PollSummary
    let accent: Color

    private var showsResults: Bool { poll.isClosed || poll.options.contains(where: \.isChosen) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(poll.question).font(.headline)
            Text(poll.isQuiz ? "Quiz" : "Poll").font(.caption).foregroundStyle(.secondary)
            ForEach(poll.options, id: \.text) { option in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        if option.isChosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent) }
                        Text(option.text).font(.subheadline)
                        Spacer()
                        if showsResults {
                            Text("\(option.votePercentage)%").font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                    }
                    GeometryReader { proxy in
                        Capsule().fill(accent.opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule().fill(accent)
                                    .frame(width: showsResults ? proxy.size.width * CGFloat(option.votePercentage) / 100 : 0)
                            }
                    }
                    .frame(height: 5)
                }
            }
            Text("\(CountFormat.compact(poll.totalVoters)) votes · Vote in Telegram")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.07), in: .rect(cornerRadius: 14, style: .continuous))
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
