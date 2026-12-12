import SwiftUI

struct TranscriptView: View {
    let messages: [TranscriptMessage]
    let fileRequest: @MainActor (String) -> URLRequest?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    ForEach(messages) { message in
                        MessageBubble(message: message, fileRequest: fileRequest).id(message.id)
                    }
                }
                .padding(12)
            }
            .onChange(of: messages.last?.id) { _, lastId in
                guard let lastId else { return }
                withAnimation(HUDMotion.enter) { proxy.scrollTo(lastId, anchor: .bottom) }
            }
        }
        .background(Color.hudBackground.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: HUDMetrics.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radius, style: .continuous)
            .strokeBorder(Color.hudLine, lineWidth: HUDMetrics.hairline))
        // Signature: viewfinder brackets frame the conversation
        .overlay(HUDCorners(length: 12).stroke(Color.hudMuted, lineWidth: 1.5))
    }
}

struct MessageBubble: View {
    let message: TranscriptMessage
    let fileRequest: @MainActor (String) -> URLRequest?

    var body: some View {
        switch message.role {
        case .system:
            Text(message.text)
                .font(.system(size: 12))
                .foregroundStyle(Color.hudFaint)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        case .user, .assistant:
            bubble
        }
    }

    private var isUser: Bool { message.role == .user }

    /// You on a raised surface, Claude on the plain surface – no per-speaker hue
    private var fill: Color { isUser ? .hudRaised : .hudSurface }

    private var bubble: some View {
        let shape = RoundedRectangle(cornerRadius: HUDMetrics.radiusControl, style: .continuous)
        return HStack(alignment: .bottom, spacing: 8) {
            if isUser { Spacer(minLength: 64) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(isUser ? "You" : "Claude")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.hudMuted)
                    if isUser && !message.delivered {
                        Image(systemName: "clock").font(.system(size: 12)).foregroundStyle(Color.hudFaint)
                            .accessibilityLabel("sending")
                    }
                }
                Text(message.text)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.hudInk)
                    .multilineTextAlignment(isUser ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                ForEach(message.attachments) { attachment in
                    AttachmentView(attachment: attachment, request: fileRequest(attachment.path))
                }

                if !message.toolCalls.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "wrench.and.screwdriver").font(.system(size: 12))
                        Text(message.toolCalls.prefix(2).joined(separator: ", ")).font(.hudMono(12))
                        if message.toolCalls.count > 2 {
                            Text("+\(message.toolCalls.count - 2)").font(.hudMono(12)).monospacedDigit()
                        }
                    }
                    .foregroundStyle(Color.hudFaint)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(Color.hudLine, lineWidth: HUDMetrics.hairline))
            .clipShape(shape)
            if !isUser { Spacer(minLength: 64) }
        }
    }
}

/// Attachment from Claude: images are loaded with the token and displayed, otherwise just the name.
struct AttachmentView: View {
    let attachment: Attachment
    let request: URLRequest?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 200, maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous)
                        .strokeBorder(Color.hudLine, lineWidth: HUDMetrics.hairline))
            } else {
                Label(attachment.name, systemImage: attachment.isImage ? "photo" : "paperclip")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.hudMuted)
            }
        }
        .task(id: attachment.path) {
            guard attachment.isImage, let request,
                  let result = try? await URLSession.shared.data(for: request),
                  (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return }
            image = UIImage(data: result.0)
        }
    }
}
