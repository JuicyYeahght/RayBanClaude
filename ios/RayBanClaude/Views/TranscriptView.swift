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
            systemLine
        case .user, .assistant:
            bubble
        }
    }

    private var isUser: Bool { message.role == .user }

    /// Status line (timer set, photo sent …): an SF Symbol instead of the emoji the text starts with
    private var systemLine: some View {
        let line = StatusLineIcon.split(message.text)
        return HStack(spacing: 6) {
            if let symbol = line.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.hudMuted)
                    .accessibilityHidden(true)
            }
            Text(line.text)
                .font(.system(size: 12))
                .foregroundStyle(Color.hudFaint)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    /// You on a raised surface, CLAUDIA on the plain surface – no per-speaker hue
    private var fill: Color { isUser ? .hudRaised : .hudSurface }

    private var bubble: some View {
        let shape = RoundedRectangle(cornerRadius: HUDMetrics.radiusControl, style: .continuous)
        return HStack(alignment: .bottom, spacing: 8) {
            if isUser { Spacer(minLength: 64) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(isUser ? "You" : "CLAUDIA")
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

/// Status texts from the view model start with an emoji ("\u{1F4F1} Timer …"). The UI shows an SF Symbol
/// in its place (or nothing), so no emoji is ever used as an icon.
enum StatusLineIcon {
    /// Emoji (without the variation selector) → SF Symbol
    private static let symbols: [String: String] = [
        "\u{1F4F1}": "iphone",                        // mobile phone
        "\u{1F4F8}": "camera",                        // camera with flash
        "\u{1F508}": "speaker.wave.1",                // speaker
        "\u{1F9E0}": "brain",                         // brain
        "\u{2705}": "checkmark.circle",               // check mark button
        "\u{26D4}": "xmark.circle",                   // no entry
        "\u{26A0}": "exclamationmark.triangle",       // warning
    ]

    /// First scalar value that counts as a pictographic emoji (below are digits, #, ©, ® …)
    private static let firstPictograph: UInt32 = 0x2190

    /// Splits a leading emoji off the text and returns the matching SF Symbol (nil if none is known)
    static func split(_ text: String) -> (symbol: String?, text: String) {
        guard let first = text.first, isEmoji(first) else { return (nil, text) }
        let key = String(first).replacingOccurrences(of: "\u{FE0F}", with: "")
        let rest = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        return (symbols[key], rest)
    }

    private static func isEmoji(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            scalar.properties.isEmoji && scalar.value >= firstPictograph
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
