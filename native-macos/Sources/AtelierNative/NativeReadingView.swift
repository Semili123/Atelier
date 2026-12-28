import AppKit
import QuartzCore
import SwiftUI


// MARK: - 对白颜色辨识

struct DialogueHighlightPalette: Identifiable {
    let id: String
    let name: String
    let color: Color
    let nsColor: NSColor

    static let all: [DialogueHighlightPalette] = [
        DialogueHighlightPalette(id: "amber", name: "琥珀", color: Color(red: 0.84, green: 0.48, blue: 0.18), nsColor: NSColor(calibratedRed: 0.84, green: 0.48, blue: 0.18, alpha: 1)),
        DialogueHighlightPalette(id: "jade", name: "黛青", color: Color(red: 0.15, green: 0.58, blue: 0.50), nsColor: NSColor(calibratedRed: 0.15, green: 0.58, blue: 0.50, alpha: 1)),
        DialogueHighlightPalette(id: "indigo", name: "靛蓝", color: Color(red: 0.36, green: 0.50, blue: 0.86), nsColor: NSColor(calibratedRed: 0.36, green: 0.50, blue: 0.86, alpha: 1)),
        DialogueHighlightPalette(id: "rose", name: "玫红", color: Color(red: 0.82, green: 0.34, blue: 0.52), nsColor: NSColor(calibratedRed: 0.82, green: 0.34, blue: 0.52, alpha: 1)),
        DialogueHighlightPalette(id: "violet", name: "紫藤", color: Color(red: 0.60, green: 0.42, blue: 0.80), nsColor: NSColor(calibratedRed: 0.60, green: 0.42, blue: 0.80, alpha: 1))
    ]

    static func color(for id: String) -> Color {
        (all.first(where: { $0.id == id }) ?? all[0]).color
    }

    static func nsColor(for id: String) -> NSColor {
        (all.first(where: { $0.id == id }) ?? all[0]).nsColor
    }
}

enum ReaderTextViewRegistry {
    static weak var activeTextView: NSTextView?

    static func openFindBar() {
        guard let tv = activeTextView else { return }
        let window = tv.window
        if window?.firstResponder !== tv {
            window?.makeFirstResponder(tv)
        }
        let item = NSMenuItem(title: "查找", action: NSSelectorFromString("performFindPanelAction:"), keyEquivalent: "f")
        item.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        NSApp.sendAction(NSSelectorFromString("performFindPanelAction:"), to: nil, from: item)
        if let sv = tv.enclosingScrollView {
            sv.layoutSubtreeIfNeeded()
        }
    }
}

struct NativeReadingView: NSViewRepresentable {
    let character: CharacterCard?
    let groupName: String?
    let pendingSpeakerName: String?
    let displayRules: [TextRule]
    let personaName: String
    let messages: [ChatMessage]
    let sessionKey: String
    let fontSize: Double
    let useSerifFont: Bool
    let accentColor: NSColor
    let dialogueHighlight: Bool
    let dialogueHighlightColor: NSColor
    let isGenerating: Bool
    let streamingText: String
    let isStreaming: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.textBackgroundColor

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: scrollView.contentSize.width, height: scrollView.contentSize.height))
        textView.translatesAutoresizingMaskIntoConstraints = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: scrollView.contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = NSSize(width: 44, height: 28)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = true
        textView.drawsBackground = true
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.allowsUndo = false
        textView.isContinuousSpellCheckingEnabled = false

        scrollView.documentView = textView
        ReaderTextViewRegistry.activeTextView = textView
        context.coordinator.textView = textView
        context.coordinator.observe(textView: textView, scrollView: scrollView)
        context.coordinator.renderIfNeeded(textView: textView, self)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? NSTextView else { return }
        ReaderTextViewRegistry.activeTextView = tv
        context.coordinator.renderIfNeeded(textView: tv, self)
    }

    final class Coordinator {
        weak var textView: NSTextView?
        private var lastSignature: String = ""
        private var previousSessionKey: String = ""
        private var previousCount: Int = 0
        private var previousLastId: String = ""
        private var previousVersionIndex: Int = 0
        private var stickToBottom: Bool = true
        private var lastScrollAnimationTime: CFTimeInterval = 0
        private var frameObserver: NSObjectProtocol?
        private var scrollObserver: NSObjectProtocol?

        deinit {
            if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }

        func observe(textView tv: NSTextView, scrollView: NSScrollView) {
            tv.postsFrameChangedNotifications = true
            scrollView.postsFrameChangedNotifications = true
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: tv,
                queue: .main
            ) { [weak self, weak tv, weak scrollView] _ in
                guard let self, let tv, let scrollView else { return }
                self.fitWidth(textView: tv, scrollView: scrollView)
                self.scrollToBottomIfNeeded(textView: tv, scrollView: scrollView)
            }
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: scrollView,
                queue: .main
            ) { [weak self, weak tv, weak scrollView] _ in
                guard let self, let tv, let scrollView else { return }
                self.fitWidth(textView: tv, scrollView: scrollView)
                self.scrollToBottomIfNeeded(textView: tv, scrollView: scrollView)
            }
        }

        /// 将引号内说的话按所选强调色渲染（支持「」『』“”与英文双引号，中文嵌套引号成对处理）。
        func dialogueStyledString(_ text: String, font: NSFont, color: NSColor, paragraphStyle: NSParagraphStyle, dialogueColor: NSColor?) -> NSAttributedString {
            guard let dialogueColor, !text.isEmpty else {
                return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraphStyle])
            }
            func attrs(_ c: NSColor) -> [NSAttributedString.Key: Any] {
                [.font: font, .foregroundColor: c, .paragraphStyle: paragraphStyle]
            }
            let result = NSMutableAttributedString()
            var buffer = ""
            var colored = false
            var stack: [Character] = []
            func flush() {
                guard !buffer.isEmpty else { return }
                result.append(NSAttributedString(string: buffer, attributes: attrs(colored ? dialogueColor : color)))
                buffer = ""
            }
            func opener(for ch: Character) -> Character? {
                switch ch {
                case "「": return "」"
                case "『": return "』"
                case "“": return "”"
                case "\"": return "\""
                default: return nil
                }
            }
            for ch in text {
                if ch == "\n" {
                    if colored && stack.last == "\"" {
                        stack.removeAll()
                        colored = false
                        flush()
                    }
                    if !colored { flush() }
                    buffer.append(ch)
                    continue
                }
                if stack.isEmpty {
                    if let close = opener(for: ch) {
                        flush()
                        colored = true
                        stack.append(close)
                        buffer.append(ch)
                        continue
                    }
                    if !colored { buffer.append(ch); continue }
                    flush()
                    buffer.append(ch)
                } else if ch == stack.last {
                    buffer.append(ch)
                    stack.removeLast()
                    if stack.isEmpty {
                        flush()
                        colored = false
                    }
                } else {
                    buffer.append(ch)
                }
            }
            flush()
            return result
        }

        func renderIfNeeded(textView tv: NSTextView, _ view: NativeReadingView) {
            let last = view.messages.last
            let partSession = view.sessionKey
            let partCount = String(view.messages.count)
            let partLastId = last?.id ?? ""
            let partLastHash = String(view.messages.map { "\($0.id):\($0.content.hashValue):\($0.versionIndex):\($0.speakerName)" }.joined(separator: "|").hashValue)
            let partLastVersion = String(last?.versionIndex ?? 0)
            let partFont = String(Int(view.fontSize * 10))
            let partSerif = view.useSerifFont ? "serif1" : "serif0"
            let partChar = (view.character?.name ?? "") + "|" + (view.groupName ?? "") + "|" + (view.pendingSpeakerName ?? "")
            let partRules = String(view.displayRules.hashValue)
            let partAccent = view.accentColor.description
            let partDialogue = (view.dialogueHighlight ? "d1" : "d0") + view.dialogueHighlightColor.description
            let partGen = view.isGenerating ? "g1" : "g0"
            let partStream = String(view.streamingText.hashValue)
            let partTransport = view.isStreaming ? "transport1" : "transport0"
            let partBg = tv.backgroundColor == NSColor.textBackgroundColor ? "bg1" : "bg0"
            let sig = [partSession, partCount, partLastId, partLastHash, partLastVersion, partFont, partSerif, partChar, partAccent, partDialogue, partGen, partStream, partTransport, partBg, partRules].joined(separator: "|")
            guard sig != lastSignature else { return }
            let isSameSession = previousSessionKey == view.sessionKey && !previousSessionKey.isEmpty
            let wasGenerating = lastSignature.contains("|g1|")
            let previousOffset = tv.enclosingScrollView?.contentView.bounds.origin.y ?? 0
            let shouldStickBottom = !isSameSession
                || view.isGenerating
                || wasGenerating
                || view.messages.count > previousCount
                || (last?.id ?? "") != previousLastId
                || (last?.versionIndex ?? 0) != previousVersionIndex
            stickToBottom = shouldStickBottom
            lastSignature = sig
            previousSessionKey = view.sessionKey
            previousCount = view.messages.count
            previousLastId = last?.id ?? ""
            previousVersionIndex = last?.versionIndex ?? 0

            let attr = NSMutableAttributedString()
            let bodyFont: NSFont = view.useSerifFont
                ? (NSFont(name: "Songti SC", size: view.fontSize) ?? NSFont(name: "Times New Roman", size: view.fontSize) ?? .systemFont(ofSize: view.fontSize))
                : .systemFont(ofSize: view.fontSize, weight: .regular)
            let metaFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
            let speakerFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            let secondary = NSColor.secondaryLabelColor
            let tertiary = NSColor.tertiaryLabelColor
            let dialogueColor: NSColor? = view.dialogueHighlight ? view.dialogueHighlightColor : nil

            if view.messages.isEmpty && !view.isGenerating {
                let emptyStyle = NSMutableParagraphStyle()
                emptyStyle.alignment = .center
                attr.append(NSAttributedString(string: "\n\n\n", attributes: [.font: bodyFont]))
                attr.append(NSAttributedString(string: "开始你们的故事\n\n在下方输入第一句话，或先载入人物卡的开场白。\n", attributes: [
                    .font: NSFont.systemFont(ofSize: view.fontSize + 1),
                    .foregroundColor: secondary,
                    .paragraphStyle: emptyStyle
                ]))
            } else {
                for (idx, msg) in view.messages.enumerated() {
                    let isUser = msg.role == "user"
                    let isIllustration = msg.excludeFromContext
                    let assistantName: String
                    if view.groupName != nil {
                        assistantName = msg.speakerName.isEmpty ? (view.groupName ?? "角色") : msg.speakerName
                    } else {
                        assistantName = view.character?.name ?? "角色"
                    }
                    let speaker = isIllustration ? "AI 绘画" : (isUser ? view.personaName : assistantName)
                    var metaParts: [String] = [formattedDate(msg.createdAt, style: .full)]
                    if !isUser && !isIllustration && msg.versionCount > 1 {
                        metaParts.append("版本 \(msg.versionIndex + 1)/\(msg.versionCount)")
                    }
                    if isIllustration {
                        if let meta = msg.imageMeta {
                            let bits = [meta.model, meta.size].filter { !$0.isEmpty }
                            if !bits.isEmpty { metaParts.append(bits.joined(separator: " · ")) }
                        }
                        metaParts.append("不进入模型上下文")
                    }
                    attr.append(NSAttributedString(string: speaker + "\n", attributes: [
                        .font: speakerFont,
                        .foregroundColor: isUser ? NSColor.labelColor : view.accentColor
                    ]))
                    attr.append(NSAttributedString(string: metaParts.joined(separator: "  ·  ") + "\n", attributes: [
                        .font: metaFont,
                        .foregroundColor: tertiary
                    ]))

                    let style = NSMutableParagraphStyle()
                    style.lineSpacing = 5.5
                    style.paragraphSpacing = 12
                    style.lineBreakMode = .byWordWrapping
                    let sanitized = MessageTextSanitizer.displayText(msg.content, renderOptions: true)
                    let text = RegexTextEngine.applyDisplay(sanitized, rules: view.displayRules, role: msg.role, depth: view.messages.count - 1 - idx)
                    attr.append(self.dialogueStyledString(text + "\n", font: bodyFont, color: NSColor.labelColor, paragraphStyle: style, dialogueColor: dialogueColor))

                    for url in msg.imageURLs {
                        if let image = NSImage(contentsOf: url) {
                            let maxW: CGFloat = 540
                            let scale = min(1.0, maxW / max(1, image.size.width))
                            let attachment = NSTextAttachment()
                            attachment.image = image
                            attachment.bounds = NSRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
                            attr.append(NSAttributedString(attachment: attachment))
                            attr.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))
                        }
                    }

                    if idx < view.messages.count - 1 || view.isGenerating {
                        let sep = NSMutableParagraphStyle()
                        sep.paragraphSpacingBefore = 10
                        sep.paragraphSpacing = 14
                        attr.append(NSAttributedString(string: "·  ·  ·\n", attributes: [
                            .font: NSFont.systemFont(ofSize: 11),
                            .foregroundColor: NSColor.separatorColor,
                            .paragraphStyle: sep
                        ]))
                    }
                }

                if view.isGenerating {
                    let speaker: String
                    if view.groupName != nil {
                        speaker = view.pendingSpeakerName ?? view.groupName ?? "角色"
                    } else {
                        speaker = view.character?.name ?? "角色"
                    }
                    attr.append(NSAttributedString(string: speaker + "\n", attributes: [
                        .font: speakerFont,
                        .foregroundColor: view.accentColor
                    ]))
                    attr.append(NSAttributedString(string: view.isStreaming ? "正在生成…\n" : "正在等待完整回复…\n", attributes: [
                        .font: metaFont,
                        .foregroundColor: tertiary
                    ]))
                    let style = NSMutableParagraphStyle()
                    style.lineSpacing = 5.5
                    style.paragraphSpacing = 12
                    style.lineBreakMode = .byWordWrapping
                    let live: String
                    let cleanedStream = RegexTextEngine.applyDisplay(MessageTextSanitizer.displayText(view.streamingText, renderOptions: true), rules: view.displayRules, role: "assistant", depth: 0)
                    if cleanedStream.isEmpty {
                        live = view.isStreaming && !view.streamingText.isEmpty ? "…" : (view.streamingText.isEmpty ? "…" : "")
                    } else {
                        live = view.isStreaming ? cleanedStream + "▍" : cleanedStream
                    }
                    attr.append(self.dialogueStyledString(live + "\n", font: bodyFont, color: NSColor.labelColor, paragraphStyle: style, dialogueColor: dialogueColor))
                }
            }

            tv.textStorage?.setAttributedString(attr)
            tv.typingAttributes = [.font: bodyFont, .foregroundColor: NSColor.labelColor]
            if let scroll = tv.enclosingScrollView { fitWidth(textView: tv, scrollView: scroll) }

            let wantsBottom = shouldStickBottom && (!view.messages.isEmpty || view.isGenerating)
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv, let scroll = tv.enclosingScrollView else { return }
                self.fitWidth(textView: tv, scrollView: scroll)
                if wantsBottom {
                    self.scrollToBottom(textView: tv, scrollView: scroll, animated: true)
                    // AppKit 会在本轮 runloop 后按完整文本重排并自动撑高 NSTextView，
                    // 下一拍再贴底一次，避免停在旧高度对应的位置。
                    DispatchQueue.main.async { [weak self, weak tv] in
                        guard let self, let tv else { return }
                        self.scrollToBottom(textView: tv, scrollView: scroll, animated: true)
                    }
                } else if isSameSession {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: previousOffset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                } else {
                    tv.scrollToBeginningOfDocument(nil)
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
        }

        private func scrollToBottomIfNeeded(textView tv: NSTextView, scrollView scroll: NSScrollView) {
            guard stickToBottom else { return }
            scrollToBottom(textView: tv, scrollView: scroll, animated: true)
        }

        /// 贴底滚动：流式追加时以 60fps 节流、0.10s easeOut 平滑追随，而不是每个 token 瞬移；
        /// 离底部较远或系统开启「减弱动态效果」时保持瞬时定位。
        private func scrollToBottom(textView tv: NSTextView, scrollView scroll: NSScrollView? = nil, animated: Bool = false) {
            guard let scroll = scroll ?? tv.enclosingScrollView else { return }
            let maxY = max(0, tv.frame.height - scroll.contentSize.height)
            let target = NSPoint(x: 0, y: maxY)
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if animated && !reduceMotion {
                let now = CACurrentMediaTime()
                guard now - lastScrollAnimationTime >= 1.0 / 60.0 else { return }
                lastScrollAnimationTime = now
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.10
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    ctx.allowsImplicitAnimation = true
                    scroll.contentView.animator().setBoundsOrigin(target)
                }, completionHandler: {
                    scroll.reflectScrolledClipView(scroll.contentView)
                })
            } else {
                scroll.contentView.scroll(to: target)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }

        private func fitWidth(textView tv: NSTextView, scrollView scroll: NSScrollView) {
            let w = scroll.contentSize.width
            guard w > 1 else { return }
            let minH = scroll.contentSize.height
            if abs(tv.frame.width - w) > 0.5 || tv.frame.height < minH {
                tv.setFrameSize(NSSize(width: w, height: max(tv.frame.height, minH)))
            }
        }
    }
}
