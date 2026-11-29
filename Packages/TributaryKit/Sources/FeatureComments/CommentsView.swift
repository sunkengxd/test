import PhotosUI
import SwiftUI
import TributaryDesignSystem
import TributaryModel
import TributaryUI

/// A post's discussion: the post on top, chat-style comments below, composer at the bottom.
public struct CommentsView: View {
    private let model: CommentsViewModel
    private let post: Post
    private let postActions: PostActions

    @State private var scrollPosition = ScrollPosition(edge: .bottom)
    @State private var viewer: MediaViewerRequest?

    public init(model: CommentsViewModel, post: Post, postActions: PostActions) {
        self.model = model
        self.post = post
        self.postActions = postActions
    }

    public var body: some View {
        content
            .background(Color.feedBackground)
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.thread != nil {
                    Composer(model: model)
                }
            }
            .overlay(alignment: .top) { banner }
            .animation(.gentle, value: model.banner)
            .task(id: post.id) { await model.load(post: post) }
            .onDisappear { model.stop() }
            .onChange(of: model.sentCount) {
                withAnimation(.gentle) { scrollPosition.scrollTo(edge: .bottom) }
            }
            .mediaViewer($viewer)
    }

    private var title: String {
        let count = model.thread?.totalCount ?? post.interactions.replies?.count ?? 0
        return count == 0 ? String(localized: "Comments") : String(localized: "\(count) Comments")
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .failed(let error):
            ScrollView {
                header
                ContentUnavailableView("Comments Unavailable", systemImage: "bubble.left.and.exclamationmark.bubble.right",
                                       description: Text(error.message))
            }
        default:
            thread
        }
    }

    private var header: some View {
        PostCard(post: post, style: .threadHeader, actions: postActions)
            .padding(.horizontal, 12)
            .padding(.top, 12)
    }

    private var thread: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                header
                    .padding(.bottom, 16)

                if model.phase == .loading {
                    ProgressView().padding(40)
                } else if model.comments.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.largeTitle)
                        Text("No comments yet").font(.headline)
                        Text("Be the first to say something.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 48)
                } else {
                    if model.isLoadingOlder { ProgressView().padding(12) }
                    ForEach(Array(model.comments.enumerated()), id: \.element.id) { index, comment in
                        let grouping = model.grouping(at: index)
                        CommentBubble(
                            comment: comment,
                            replyPreview: model.replyPreview(for: comment),
                            grouping: BubbleGrouping(isFirst: grouping.isFirst, isLast: grouping.isLast),
                            loadAvailableReactions: { [model] in await model.availableReactions(for: comment) },
                            onToggleReaction: { kind in withAnimation(.snappyBounce) { model.toggleReaction(kind, on: comment) } },
                            onReply: { withAnimation(.snappyBounce) { model.reply(to: comment) } },
                            onOpenMedia: { viewer = MediaViewerRequest(media: comment.media, index: $0) },
                            onVote: { model.vote($0, in: comment) }
                        )
                        .padding(.horizontal, 12)
                        .id(comment.id)
                        .transition(.asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .opacity
                        ))
                        .onAppear { Task { await model.loadOlderIfNeeded(comment) } }
                    }
                }
            }
            .padding(.bottom, 12)
            .frame(maxWidth: Metrics.readableWidth + 40)
            .frame(maxWidth: .infinity)
            .animation(.gentle, value: model.comments.map(\.id))
        }
        .scrollPosition($scrollPosition)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder private var banner: some View {
        if let banner = model.banner {
            Label(banner.message, systemImage: "exclamationmark.circle.fill")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16).frame(minHeight: 44)
                .glassEffect(.regular, in: .capsule)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: banner) {
                    try? await Task.sleep(for: .seconds(3))
                    model.banner = nil
                }
        }
    }
}

// MARK: - Composer

private struct Composer: View {
    @Bindable var model: CommentsViewModel
    @State private var isPickingPhotos = false
    @State private var isPickingFiles = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var isPickingEmoji = false
    @State private var editor = RichTextEditorController()

    var body: some View {
        VStack(spacing: 8) {
            if let reply = model.replyingTo {
                replyBanner(reply)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if !model.attachments.isEmpty || model.isPreparingAttachments {
                attachmentStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            GlassEffectContainer(spacing: 10) {
                HStack(alignment: .bottom, spacing: 10) {
                    Menu {
                        Button("Photo or Video", systemImage: "photo.on.rectangle") { isPickingPhotos = true }
                        Button("File", systemImage: "doc") { isPickingFiles = true }
                    } label: {
                        Image(systemName: "paperclip")
                            .font(.body.weight(.semibold))
                            .frame(width: 30, height: 30)
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Attach")

                    HStack(alignment: .bottom, spacing: 6) {
                        RichTextEditor(text: $model.draft, controller: editor, onSubmit: model.send)
                            .overlay(alignment: .topLeading) {
                                if model.draft.isEmpty {
                                    Text(model.attachments.isEmpty ? "Comment" : "Add a caption")
                                        .foregroundStyle(.tertiary)
                                        .allowsHitTesting(false)
                                }
                            }
                            .accessibilityLabel(model.attachments.isEmpty ? "Comment" : "Caption")

                        Button {
                            isPickingEmoji = true
                        } label: {
                            Image(systemName: "face.smiling")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Custom emoji")
                        .popover(isPresented: $isPickingEmoji, arrowEdge: .bottom) {
                            CustomEmojiPicker(model: model) { item in
                                editor.insertCustomEmoji(id: item.id, fallback: item.sticker.emoji)
                            }
                            .presentationCompactAdaptation(.sheet)
                            .presentationDetents([.medium, .large])
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22, style: .continuous))

                    if model.canSend {
                        Button(action: model.send) {
                            Image(systemName: "arrow.up")
                                .font(.body.weight(.bold))
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .keyboardShortcut(.return, modifiers: .command)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .accessibilityLabel("Send")
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 8)
        .animation(.snappyBounce, value: model.canSend)
        .animation(.snappyBounce, value: model.replyingTo?.id)
        .animation(.snappyBounce, value: model.attachments)
        .sensoryFeedback(.impact(weight: .medium), trigger: model.sentCount)
        .onChange(of: model.replyingTo?.id) { _, id in if id != nil { editor.becomeFirstResponder() } }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photoSelection, maxSelectionCount: 10,
                      matching: .any(of: [.images, .videos]))
        .onChange(of: photoSelection) { _, items in
            guard !items.isEmpty else { return }
            photoSelection = []
            model.addAttachments { try await AttachmentImport.fromPhotos(items) }
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            model.addAttachments { try AttachmentImport.fromFiles(urls) }
        }
    }

    private func replyBanner(_ reply: Comment) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("Reply to \(reply.author.name)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(reply.text.isEmpty ? String(localized: "Media") : reply.text.string)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                withAnimation(.snappyBounce) { model.cancelReply() }
            } label: {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel reply")
        }
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(model.attachments) { attachment in
                    AttachmentThumbnail(attachment: attachment)
                        .overlay(alignment: .topTrailing) {
                            Button {
                                model.removeAttachment(attachment)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.55))
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)
                            .padding(4)
                            .accessibilityLabel("Remove attachment")
                        }
                        .transition(.scale.combined(with: .opacity))
                }
                if model.isPreparingAttachments {
                    ProgressView()
                        .frame(width: 72, height: 72)
                        .background(.quaternary, in: .rect(cornerRadius: 14, style: .continuous))
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }
}

private struct AttachmentThumbnail: View {
    let attachment: OutgoingAttachment
    @State private var image: DecodedImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quaternary)
            switch attachment.kind {
            case .photo:
                if let image { image.image.resizable().scaledToFill() }
            case .video(let duration):
                Image(systemName: "video.fill").font(.title2).foregroundStyle(.secondary)
                Text(DurationFormat.clock(duration))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 6)
            case .file(let name):
                VStack(spacing: 4) {
                    Image(systemName: "doc.fill").font(.title2).foregroundStyle(Color.accentColor)
                    Text(name).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                }
                .padding(6)
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .task {
            if case .photo = attachment.kind {
                image = await ImagePipeline.decode(url: attachment.url, maxPixelSize: 220)
            }
        }
    }
}
