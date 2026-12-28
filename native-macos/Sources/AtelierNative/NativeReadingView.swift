import AppKit
import SwiftUI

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
            // 触发滚动视图布局，确保内联查找条出现
            sv.layoutSubtreeIfNeeded()
        }
    }
}

struct NativeReadingView: NSViewRepresentable {
    let character: CharacterCard?
    let personaName: String
    let messages: [ChatMessage]
    let sessionKey: String
    let fontSize: Double
    let useSerifFont: Bool
    let accentColor: NSColor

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
        private var lastMessageCount: Int = 0

        func renderIfNeeded(textView tv: NSTextView, _ view: NativeReadingView) {
            let lastId = view.messages.last?.id ?? ""
            let sig = "\(view.sessionKey)|\(view.messages.count)|\(lastId)|\(Int(view.fontSize*10))|\(view.useSerifFont)|\(view.character?.name ?? "")|\(view.accentColor.description)|\(tv.backgroundColor == NSColor.textBackgroundColor ? 1 : 0)"
            guard sig != lastSignature else { return }
            let isSameSession = lastSignature.hasPrefix("\(view.sessionKey)|") && !lastSignature.isEmpty
            let previousOffset = tv.enclosingScrollView?.contentView.bounds.origin.y ?? 0
            let grew = view.messages.count > lastMessageCount
            lastSignature = sig
            lastMessageCount = view.messages.count

            let attr = NSMutableAttributedString()
            let bodyFont: NSFont = view.useSerifFont
                ? (NSFont(name: "Songti SC", size: view.fontSize) ?? NSFont(name: "Times New Roman", size: view.fontSize) ?? .systemFont(ofSize: view.fontSize))
                : .systemFont(ofSize: view.fontSize, weight: .regular)
            let metaFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
            let speakerFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            let secondary = NSColor.secondaryLabelColor
            let tertiary = NSColor.tertiaryLabelColor

            if view.messages.isEmpty {
                let emptyStyle = NSMutableParagraphStyle()
                emptyStyle.alignment = .center
                attr.append(NSAttributedString(string: "\n\n\n", attributes: [.font: bodyFont]))
                attr.append(NSAttributedString(string: "开始你们的故事\n\n在下方输入你的第一句话，或点击「载入开场白预览」。\n", attributes: [
                    .font: NSFont.systemFont(ofSize: view.fontSize + 1),
                    .foregroundColor: secondary,
                    .paragraphStyle: emptyStyle
                ]))
            } else {
                for (idx, msg) in view.messages.enumerated() {
                    let isUser = msg.role == "user"
                    let speaker = isUser ? view.personaName : (view.character?.name ?? "角色")
                    let metaParts: [String] = [
                        formattedDate(msg.createdAt, style: .full),
                        msg.isLocalPreview ? "本地预览" : "对话"
                    ]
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
                    let text = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    attr.append(NSAttributedString(string: text + "\n", attributes: [
                        .font: bodyFont,
                        .foregroundColor: NSColor.labelColor,
                        .paragraphStyle: style
                    ]))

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

                    if idx < view.messages.count - 1 {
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
            }

            tv.textStorage?.setAttributedString(attr)
            tv.typingAttributes = [.font: bodyFont, .foregroundColor: NSColor.labelColor]
            fitFrame(textView: tv)
            tv.layoutManager?.ensureLayout(for: tv.textContainer!)

            DispatchQueue.main.async {
                guard let scroll = tv.enclosingScrollView else { return }
                self.fitFrame(textView: tv)
                scroll.layoutSubtreeIfNeeded()
                if !isSameSession || grew {
                    // 初次加载会话停在正文开头；追加新消息时才滚到末尾
                    let maxY = max(0, tv.frame.height - scroll.contentView.bounds.height)
                    let targetY: CGFloat = (!isSameSession) ? 0 : (grew ? maxY : 0)
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: targetY))
                    scroll.reflectScrolledClipView(scroll.contentView)
                } else {
                    self.fitFrame(textView: tv)
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: previousOffset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
        }

        private func fitFrame(textView tv: NSTextView) {
            guard let scroll = tv.enclosingScrollView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            let w = scroll.contentSize.width
            if abs(tc.size.width - w) > 0.5 {
                tc.containerSize = NSSize(width: max(1, w), height: CGFloat.greatestFiniteMagnitude)
            }
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc)
            let inset = tv.textContainerInset
            let h = max(scroll.contentSize.height, ceil(used.height) + inset.height * 2)
            let target = NSSize(width: w, height: h)
            if tv.frame.size != target {
                tv.setFrameSize(target)
            }
        }
    }
}
