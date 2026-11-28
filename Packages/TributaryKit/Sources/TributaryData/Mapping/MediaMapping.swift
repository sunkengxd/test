import Foundation
@preconcurrency import TDLibKit
import TributaryModel

extension FileRef {
    init(_ file: TDLibKit.File) {
        self.init(
            id: file.id,
            size: file.size != 0 ? file.size : file.expectedSize,
            localPath: file.local.isDownloadingCompleted && !file.local.path.isEmpty ? file.local.path : nil
        )
    }
}

extension Photo {
    /// A size that looks sharp in the feed without downloading the original.
    var feedSize: PhotoSize? {
        let sorted = sizes.sorted { $0.width * $0.height < $1.width * $1.height }
        return sorted.first { $0.width >= 800 || $0.height >= 800 } ?? sorted.last
    }

    var largestSize: PhotoSize? {
        sizes.max { $0.width * $0.height < $1.width * $1.height }
    }
}

enum ContentMapping {
    struct Result {
        var media: [VisualMedia] = []
        var attachments: [Attachment] = []
    }

    static func map(_ content: MessageContent, messageID: Int64) -> Result {
        var result = Result()
        switch content {
        case .messageText(let text):
            if let preview = text.linkPreview, let link = LinkCard(preview) {
                result.attachments.append(.link(link))
            }

        case .messagePhoto(let content):
            let photo = content.photo
            let size = photo.largestSize.map { PixelSize(width: $0.width, height: $0.height) } ?? PixelSize(width: 0, height: 0)
            result.media.append(VisualMedia(
                id: messageID, kind: .photo, size: size,
                still: photo.feedSize.map { FileRef($0.photo) },
                fullStill: photo.largestSize.map { FileRef($0.photo) },
                preview: photo.minithumbnail?.data, hasSpoiler: content.hasSpoiler
            ))

        case .messageVideo(let content):
            let video = content.video
            result.media.append(VisualMedia(
                id: messageID,
                kind: .video(file: FileRef(video.video), duration: video.duration, supportsStreaming: video.supportsStreaming),
                size: PixelSize(width: video.width, height: video.height),
                still: (content.cover?.feedSize.map { FileRef($0.photo) }) ?? video.thumbnail.map { FileRef($0.file) },
                fullStill: nil, preview: video.minithumbnail?.data, hasSpoiler: content.hasSpoiler
            ))

        case .messageVideoNote(let content):
            let note = content.videoNote
            result.media.append(VisualMedia(
                id: messageID,
                kind: .video(file: FileRef(note.video), duration: note.duration, supportsStreaming: false),
                size: PixelSize(width: note.length, height: note.length),
                still: note.thumbnail.map { FileRef($0.file) },
                fullStill: nil, preview: note.minithumbnail?.data, hasSpoiler: false
            ))

        case .messageAnimation(let content):
            let animation = content.animation
            result.media.append(VisualMedia(
                id: messageID, kind: .animation(file: FileRef(animation.animation)),
                size: PixelSize(width: animation.width, height: animation.height),
                still: animation.thumbnail.map { FileRef($0.file) },
                fullStill: nil, preview: animation.minithumbnail?.data, hasSpoiler: content.hasSpoiler
            ))

        case .messageDocument(let content):
            let document = content.document
            result.attachments.append(.document(
                name: document.fileName, size: document.document.size,
                mimeType: document.mimeType, file: FileRef(document.document)
            ))

        case .messageAudio(let content):
            let audio = content.audio
            result.attachments.append(.audio(title: audio.title.isEmpty ? audio.fileName : audio.title,
                                             performer: audio.performer, duration: audio.duration, file: FileRef(audio.audio)))

        case .messageVoiceNote(let content):
            let voice = content.voiceNote
            result.attachments.append(.voice(duration: voice.duration, waveform: voice.waveform, file: FileRef(voice.voice)))

        case .messageSticker(let content):
            let sticker = content.sticker
            let isStatic: Bool = if case .stickerFormatWebp = sticker.format { true } else { false }
            let file = isStatic ? sticker.sticker : (sticker.thumbnail?.file ?? sticker.sticker)
            result.attachments.append(.sticker(emoji: sticker.emoji, file: FileRef(file),
                                               size: PixelSize(width: sticker.width, height: sticker.height)))

        case .messagePoll(let content):
            let poll = content.poll
            let isQuiz: Bool = if case .pollTypeQuiz = poll.type { true } else { false }
            result.attachments.append(.poll(PollSummary(
                question: poll.question.text,
                options: poll.options.map { .init(text: $0.text.text, votePercentage: $0.votePercentage, isChosen: $0.isChosen) },
                totalVoters: poll.totalVoterCount, isClosed: poll.isClosed, isQuiz: isQuiz
            )))

        case .messageLocation, .messageVenue:
            result.attachments.append(.unsupported(label: "📍 Location"))
        case .messageContact:
            result.attachments.append(.unsupported(label: "👤 Contact"))
        case .messageStory:
            result.attachments.append(.unsupported(label: "Story — open in Telegram to view"))
        case .messagePaidMedia:
            result.attachments.append(.unsupported(label: "⭐️ Paid media — open in Telegram to view"))
        case .messageGiveaway, .messageGiveawayWinners, .messageGiveawayCompleted:
            result.attachments.append(.unsupported(label: "🎁 Giveaway"))
        default:
            result.attachments.append(.unsupported(label: "This post type isn't supported yet — open in Telegram"))
        }
        return result
    }
}

private extension LinkCard {
    init?(_ preview: TDLibKit.LinkPreview) {
        guard let url = URL(string: preview.url) else { return nil }
        let photo: Photo? = switch preview.type {
        case .linkPreviewTypeArticle(let article): article.photo
        case .linkPreviewTypePhoto(let content): content.photo
        case .linkPreviewTypeVideo(let content): content.cover
        default: nil
        }
        self.init(
            url: url,
            siteName: preview.siteName.isEmpty ? (url.host() ?? "") : preview.siteName,
            title: preview.title,
            summary: preview.description.text,
            image: photo?.feedSize.map { FileRef($0.photo) }
        )
    }
}
