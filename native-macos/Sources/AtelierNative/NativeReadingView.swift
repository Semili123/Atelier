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

/// 正文 NSTextView：仅额外上报鼠标移动/离开，用于按消息显示 hover 操作条，不拦截文本选择。
final class MessageHoverTextView: NSTextView {
    var onHoverMouseMoved: ((NSEvent) -> Void)?
    var onHoverMouseExited: (() -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        DispatchQueue.main.async { [weak self] in
            self?.window?.acceptsMouseMovedEvents = true
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        window?.acceptsMouseMovedEvents = true
        onHoverMouseMoved?(event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        window?.acceptsMouseMovedEvents = true
        onHoverMouseMoved?(event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverMouseExited?()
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
    /// P1-01：流式思考过程（reasoning_content），与流式正文一起实时展示。
    let streamingReasoning: String
    let isStreaming: Bool
    let viewport: ReadingViewportModel
    let hoverController: MessageHoverController
    let onMessageHover: (MessageHoverState?) -> Void
    let onOpenCardPage: (CardFrontendPage) -> Void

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

        let textView = MessageHoverTextView(frame: NSRect(x: 0, y: 0, width: scrollView.contentSize.width, height: scrollView.contentSize.height))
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
        textView.delegate = context.coordinator
        context.coordinator.textView = textView
        context.coordinator.viewport = viewport
        context.coordinator.hoverController = hoverController
        context.coordinator.onMessageHover = onMessageHover
        context.coordinator.onOpenCardPage = onOpenCardPage
        hoverController.coordinator = context.coordinator
        viewport.scrollToBottomHandler = { [weak coordinator = context.coordinator] in
            coordinator?.jumpToBottom()
        }
        textView.onHoverMouseMoved = { [weak coordinator = context.coordinator] event in
            guard let coordinator else { return }
            coordinator.handleHoverMouseMoved(in: textView, event: event)
        }
        textView.onHoverMouseExited = { [weak coordinator = context.coordinator] in
            coordinator?.handleHoverMouseExited()
        }
        context.coordinator.observe(textView: textView, scrollView: scrollView)
        context.coordinator.renderIfNeeded(textView: textView, self)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? NSTextView else { return }
        ReaderTextViewRegistry.activeTextView = tv
        context.coordinator.viewport = viewport
        context.coordinator.hoverController = hoverController
        context.coordinator.onMessageHover = onMessageHover
        context.coordinator.onOpenCardPage = onOpenCardPage
        if tv.delegate !== context.coordinator {
            tv.delegate = context.coordinator
        }
        hoverController.coordinator = context.coordinator
        viewport.scrollToBottomHandler = { [weak coordinator = context.coordinator] in
            coordinator?.jumpToBottom()
        }
        context.coordinator.renderIfNeeded(textView: tv, self)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var textView: NSTextView?
        private var lastSignature: String = ""
        private var previousSessionKey: String = ""
        private var previousCount: Int = 0
        private var previousLastId: String = ""
        private var previousVersionIndex: Int = 0
        private var stickToBottom: Bool = true
        private var lastScrollAnimationTime: CFTimeInterval = 0
        private var frameSyncScheduled: Bool = false
        private var frameObserver: NSObjectProtocol?
        private var scrollObserver: NSObjectProtocol?
        private var boundsObserver: NSObjectProtocol?
        private var lastProgrammaticScrollTime: CFTimeInterval = 0
        private var lastProgrammaticScrollY: CGFloat = 0

        // 消息悬停 / 滚动位置桥 / 角色卡互动页面
        weak var viewport: ReadingViewportModel?
        weak var hoverController: MessageHoverController?
        var onMessageHover: ((MessageHoverState?) -> Void)?
        var onOpenCardPage: ((CardFrontendPage) -> Void)?
        private var cardPagePayloads: [String: CardFrontendPage] = [:]

        override init() {
            super.init()
        }

        /// 点击正文里的「打开互动页面」链接，把对应角色卡前端页面交给 SwiftUI sheet。
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url: URL?
            if let u = link as? URL {
                url = u
            } else if let ns = link as? NSURL {
                url = ns as URL
            } else if let raw = link as? String {
                url = URL(string: raw)
            } else {
                url = nil
            }
            guard let url, url.scheme == "atelier-card",
                  let token = url.lastPathComponent.split(separator: "/").last.map(String.init),
                  let page = cardPagePayloads[token] else { return false }
            onOpenCardPage?(page)
            return true
        }
        private struct MessageAnchor {
            let id: String
            let index: Int
            let role: String
            let range: NSRange
            let canRegenerate: Bool
            let versionIndex: Int
            let versionCount: Int
        }
        private var messageAnchors: [MessageAnchor] = []
        private struct AnchorBand {
            let anchor: MessageAnchor
            let top: CGFloat
            let bottom: CGFloat
        }
        private var anchorBands: [AnchorBand] = []
        private var anchorBandsDirty = true
        private var anchorBandsWidth: CGFloat = 0
        private var lastHoverState: MessageHoverState?
        private var pendingHoverHide: DispatchWorkItem?

        deinit {
            pendingHoverHide?.cancel()
            if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        }

        func observe(textView tv: NSTextView, scrollView: NSScrollView) {
            tv.postsFrameChangedNotifications = true
            scrollView.postsFrameChangedNotifications = true
            // frame 通知在 AppKit 布局 pass 内同步派发：绝不能在其中直接 setFrameSize 或做隐式滚动动画，
            // 否则会在窗口 layout/updateConstraints pass 内反复重标约束，触发 SwiftUI 异步渲染重入闪退。
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: tv,
                queue: .main
            ) { [weak self, weak tv, weak scrollView] _ in
                guard let self, let tv, let scrollView else { return }
                self.scheduleFrameSync(textView: tv, scrollView: scrollView)
            }
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: scrollView,
                queue: .main
            ) { [weak self, weak tv, weak scrollView] _ in
                guard let self, let tv, let scrollView else { return }
                self.scheduleFrameSync(textView: tv, scrollView: scrollView)
            }
            // 只有用户滚离/滚回底部才改变自动跟随状态；滚动本身绝不触发回弹到底部。
            scrollView.contentView.postsBoundsChangedNotifications = true
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self, weak scrollView] _ in
                guard let self, let scrollView else { return }
                self.handleBoundsChange(scrollView: scrollView)
            }
        }

        /// 用户手动滚动时更新贴底状态：滚离底部即停止自动跟随，滚回底部附近才恢复。
        private func handleBoundsChange(scrollView: NSScrollView) {
            guard let tv = textView else { return }
            let originY = scrollView.contentView.bounds.origin.y
            let now = CACurrentMediaTime()
            if now - lastProgrammaticScrollTime < 0.12, abs(originY - lastProgrammaticScrollY) < 2 {
                return
            }
            let maxY = max(0, tv.frame.height - scrollView.contentSize.height)
            let distanceFromBottom = maxY - originY
            let atBottom = distanceFromBottom <= 32
            if stickToBottom != atBottom { stickToBottom = atBottom }
            if lastHoverState != nil { reportHover(nil) }
            if viewport?.isAtBottom != atBottom {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if self.viewport?.isAtBottom != atBottom { self.viewport?.isAtBottom = atBottom }
                }
            }
        }

        // MARK: 消息 hover 与回到最新

        func cancelPendingHoverHide() {
            pendingHoverHide?.cancel()
            pendingHoverHide = nil
        }

        func scheduleHoverHide() {
            cancelPendingHoverHide()
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                guard self.hoverController?.isBarHovered != true else { return }
                self.reportHover(nil)
            }
            pendingHoverHide = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: item)
        }

        private func reportHover(_ state: MessageHoverState?) {
            if lastHoverState == state { return }
            lastHoverState = state
            onMessageHover?(state)
        }

        func pointerExitedHoverArea() {
            if hoverController?.isBarHovered == true { return }
            scheduleHoverHide()
        }

        /// SwiftUI 坐标（NativeReadingView 左上原点）→ 正文文档坐标 → 统一命中逻辑。
        func handleHover(atViewPoint point: CGPoint) {
            guard let tv = textView, let scroll = tv.enclosingScrollView else { return }
            let clipBounds = scroll.contentView.bounds
            guard point.x >= 0, point.y >= 0,
                  point.x <= clipBounds.width, point.y <= clipBounds.height else {
                scheduleHoverHide()
                return
            }
            let docPoint = CGPoint(x: point.x + clipBounds.origin.x, y: point.y + clipBounds.origin.y)
            resolveHover(at: docPoint, in: tv)
        }

        func handleHoverMouseMoved(in tv: NSTextView, event: NSEvent) {
            resolveHover(at: tv.convert(event.locationInWindow, from: nil), in: tv)
        }

        /// 按「消息纵向区间」命中，而不是按字符索引：鼠标停在段落空白、右侧留白或
        /// 消息分隔线上时仍归属最近的消息，长消息顶部滚出视口时操作条贴住可见区顶部。
        private func rebuildAnchorBandsIfNeeded(in tv: NSTextView) {
            guard let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            let width = tv.bounds.width
            if !anchorBandsDirty, abs(width - anchorBandsWidth) < 0.5, anchorBands.count == messageAnchors.count {
                return
            }
            lm.ensureLayout(for: tc)
            let origin = tv.textContainerOrigin
            anchorBands = messageAnchors.compactMap { anchor in
                guard anchor.range.length > 0 else { return nil }
                let glyphs = lm.glyphRange(forCharacterRange: anchor.range, actualCharacterRange: nil)
                guard glyphs.length > 0 else { return nil }
                var rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
                rect.origin.x += origin.x
                rect.origin.y += origin.y
                return AnchorBand(anchor: anchor, top: rect.minY, bottom: rect.maxY)
            }
            anchorBandsDirty = false
            anchorBandsWidth = width
        }

        private func resolveHover(at point: CGPoint, in tv: NSTextView) {
            guard let scroll = tv.enclosingScrollView else { return }
            guard !messageAnchors.isEmpty else {
                scheduleHoverHide()
                return
            }
            rebuildAnchorBandsIfNeeded(in: tv)
            let visibleHeight = scroll.contentView.bounds.height
            let scrollY = scroll.contentView.bounds.origin.y
            guard point.x >= 0, point.x <= tv.bounds.width, point.y >= 0, point.y <= tv.bounds.height else {
                scheduleHoverHide()
                return
            }
            let hit = anchorBands.first(where: { point.y >= $0.top - 2 && point.y <= $0.bottom + 2 })
            guard let band = hit else {
                scheduleHoverHide()
                return
            }
            let visibleTop = band.top - scrollY
            let visibleBottom = band.bottom - scrollY
            guard visibleBottom > 18, visibleTop < visibleHeight - 12 else {
                scheduleHoverHide()
                return
            }
            cancelPendingHoverHide()
            let anchor = band.anchor
            let clampedTop = min(max(6, visibleTop + 2), max(6, visibleHeight - 44))
            reportHover(MessageHoverState(
                id: anchor.id,
                index: anchor.index,
                role: anchor.role,
                anchorY: clampedTop,
                canRegenerate: anchor.canRegenerate,
                versionIndex: anchor.versionIndex,
                versionCount: anchor.versionCount
            ))
        }

        func handleHoverMouseExited() {
            pointerExitedHoverArea()
        }

        /// 用户从「回到最新」按钮触发：恢复贴底跟随并立即定位，不使用隐式滚动动画。
        func jumpToBottom() {
            guard let tv = textView, let scroll = tv.enclosingScrollView else { return }
            stickToBottom = true
            scrollToBottom(textView: tv, scrollView: scroll, animated: false)
            cancelPendingHoverHide()
            reportHover(nil)
            DispatchQueue.main.async { [weak self] in
                self?.viewport?.isAtBottom = true
            }
        }

        /// 合并同一轮主循环里的多次宽度/滚动同步，推迟到当前布局/约束 pass 结束后再执行。
        func scheduleFrameSync(textView tv: NSTextView, scrollView scroll: NSScrollView) {
            guard !frameSyncScheduled else { return }
            frameSyncScheduled = true
            DispatchQueue.main.async { [weak self, weak tv, weak scroll] in
                guard let self, let tv, let scroll else { return }
                self.frameSyncScheduled = false
                self.fitWidth(textView: tv, scrollView: scroll)
                self.scrollToBottomIfNeeded(textView: tv, scrollView: scroll)
            }
        }

        /// 角色卡前端区块在正文里的入口提示：不展示原始脚本，点击链接在隔离 sheet 中打开互动页面。
        private func cardFrontendNotice(block: MessageTextSanitizer.CardFrontendBlock, token: String, accentColor: NSColor, fontSize: Double) -> NSAttributedString {
            let out = NSMutableAttributedString()
            let headerStyle = NSMutableParagraphStyle()
            headerStyle.lineSpacing = 3
            headerStyle.paragraphSpacing = 2
            out.append(NSAttributedString(string: "【角色卡互动页面】\n", attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: accentColor,
                .paragraphStyle: headerStyle
            ]))
            let hostNote = block.hosts.isEmpty ? "" : "（\(block.hosts.joined(separator: "、"))）"
            out.append(NSAttributedString(
                string: "此消息包含需要酒馆前端脚本渲染的页面\(hostNote)，已隔离保护；点击下方链接可打开互动页面。\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: max(11.5, fontSize - 1.5)),
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: headerStyle
                ]
            ))
            let linkStyle = NSMutableParagraphStyle()
            linkStyle.lineSpacing = 4
            linkStyle.paragraphSpacing = 12
            let linkText = NSMutableAttributedString(string: "打开互动页面 →\n", attributes: [
                .font: NSFont.systemFont(ofSize: max(12, fontSize - 0.5), weight: .semibold),
                .foregroundColor: accentColor,
                .paragraphStyle: linkStyle
            ])
            var components = URLComponents()
            components.scheme = "atelier-card"
            components.host = "open"
            components.path = "/\(token)"
            if let url = components.url {
                linkText.addAttribute(.link, value: url, range: NSRange(location: 0, length: (linkText.string as NSString).length))
            }
            out.append(linkText)
            return out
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
            let partChar = (view.character?.name ?? "") + "|" + (view.groupName ?? "") + "|" + (view.pendingSpeakerName ?? "") + "|" + view.personaName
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
            let structureChanged = view.messages.count > previousCount
                || (last?.id ?? "") != previousLastId
                || (last?.versionIndex ?? 0) != previousVersionIndex
            let generationStarted = view.isGenerating && !wasGenerating
            // 只有切换会话、新增/重生成消息或刚开始生成时才回到底部；
            // 流式输出、窗口尺寸变化等重绘不再强行打断用户向上翻阅。
            if !isSameSession || structureChanged || generationStarted {
                stickToBottom = true
            }
            lastSignature = sig
            previousSessionKey = view.sessionKey
            previousCount = view.messages.count
            previousLastId = last?.id ?? ""
            previousVersionIndex = last?.versionIndex ?? 0

            let attr = NSMutableAttributedString()
            messageAnchors.removeAll(keepingCapacity: true)
            anchorBands.removeAll(keepingCapacity: true)
            anchorBandsDirty = true
            let bodyFont: NSFont = view.useSerifFont
                ? (NSFont(name: "Songti SC", size: view.fontSize) ?? NSFont(name: "Times New Roman", size: view.fontSize) ?? .systemFont(ofSize: view.fontSize))
                : .systemFont(ofSize: view.fontSize, weight: .regular)
            let metaFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
            let speakerFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            let secondary = NSColor.secondaryLabelColor
            let tertiary = NSColor.tertiaryLabelColor
            let dialogueColor: NSColor? = view.dialogueHighlight ? view.dialogueHighlightColor : nil
            var cardPagesForRender: [String: CardFrontendPage] = [:]
            var cardPageCounter = 0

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
                    let msgStart = attr.length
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
                    // P2-01：显示本条回复的 Token 用量（输入 / 输出 / 合计）。
                    if !isUser && !isIllustration && (msg.inputTokens > 0 || msg.outputTokens > 0) {
                        metaParts.append("Token 输入 \(msg.inputTokens) / 输出 \(msg.outputTokens) · 合计 \(msg.totalTokens)")
                    }
                    attr.append(NSAttributedString(string: speaker + "\n", attributes: [
                        .font: speakerFont,
                        .foregroundColor: isUser ? NSColor.labelColor : view.accentColor
                    ]))
                    attr.append(NSAttributedString(string: metaParts.joined(separator: "  ·  ") + "\n", attributes: [
                        .font: metaFont,
                        .foregroundColor: tertiary
                    ]))

                    // P1-01：思考过程（reasoning_content）以次要色块展示，附带 Token 估算。
                    let savedReasoning = msg.reasoningContent.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !isUser && !isIllustration && !savedReasoning.isEmpty {
                        let rStyle = NSMutableParagraphStyle()
                        rStyle.lineSpacing = 3.5
                        rStyle.paragraphSpacing = 8
                        rStyle.headIndent = 10
                        rStyle.firstLineHeadIndent = 10
                        rStyle.tailIndent = -3
                        rStyle.lineBreakMode = .byWordWrapping
                        let rFont = NSFont.systemFont(ofSize: max(11, bodyFont.pointSize - 2))
                        let rText = NSMutableAttributedString()
                        rText.append(NSAttributedString(string: "▎思考过程 · 约 \(TokenEstimator.estimate(savedReasoning)) token\n", attributes: [
                            .font: NSFont.systemFont(ofSize: max(10.5, rFont.pointSize - 0.5), weight: .medium),
                            .foregroundColor: NSColor.secondaryLabelColor,
                            .paragraphStyle: rStyle
                        ]))
                        rText.append(NSAttributedString(string: savedReasoning + "\n\n", attributes: [
                            .font: rFont,
                            .foregroundColor: NSColor.secondaryLabelColor,
                            .paragraphStyle: rStyle
                        ]))
                        attr.append(rText)
                    }

                    let style = NSMutableParagraphStyle()
                    style.lineSpacing = 5.5
                    style.paragraphSpacing = 12
                    style.lineBreakMode = .byWordWrapping
                    let sanitizedRaw = MessageTextSanitizer.displayText(msg.content, renderOptions: true, preserveCardBlocks: true)
                    let regexChar = view.groupName != nil ? (msg.speakerName.isEmpty ? (view.groupName ?? "角色") : msg.speakerName) : (view.character?.name ?? "角色")
                    let sanitized = MacroEngine.resolveIdentity(
                        sanitizedRaw,
                        charName: regexChar,
                        userName: view.personaName
                    )
                    let ruledText = RegexTextEngine.applyDisplay(
                        sanitized,
                        rules: view.displayRules,
                        role: msg.role,
                        depth: view.messages.count - 1 - idx,
                        charName: regexChar,
                        userName: view.personaName
                    )
                    let segments = MessageTextSanitizer.displaySegmentsAfterRules(ruledText)
                    for segment in segments {
                        switch segment {
                        case .text(let plain):
                            let shown = plain.trimmingCharacters(in: .newlines)
                            guard !shown.isEmpty else { continue }
                            attr.append(self.dialogueStyledString(shown + "\n", font: bodyFont, color: NSColor.labelColor, paragraphStyle: style, dialogueColor: dialogueColor))
                        case .cardFrontend(let block):
                            let token = "p\(cardPageCounter)"
                            cardPageCounter += 1
                            let pageTitle = (view.groupName != nil ? (view.groupName ?? "角色") : (view.character?.name ?? "角色")) + " · 角色卡互动页面"
                            cardPagesForRender[token] = CardFrontendPage(
                                title: pageTitle,
                                hosts: block.hosts,
                                html: block.html,
                                messageId: msg.id,
                                messageIndex: idx
                            )
                            attr.append(self.cardFrontendNotice(block: block, token: token, accentColor: view.accentColor, fontSize: view.fontSize))
                        }
                    }
                    if !msg.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let tStyle = NSMutableParagraphStyle()
                        tStyle.lineSpacing = 3
                        tStyle.paragraphSpacing = 12
                        tStyle.lineBreakMode = .byWordWrapping
                        let tFont = NSFont.systemFont(ofSize: max(11, bodyFont.pointSize - 1.5))
                        attr.append(NSAttributedString(string: "【译文】\(msg.translation)\n", attributes: [
                            .font: tFont,
                            .foregroundColor: NSColor.secondaryLabelColor,
                            .paragraphStyle: tStyle
                        ]))
                    }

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

                    messageAnchors.append(MessageAnchor(
                        id: msg.id,
                        index: idx,
                        role: msg.role,
                        range: NSRange(location: msgStart, length: max(0, attr.length - msgStart)),
                        canRegenerate: msg.role == "assistant" && !isIllustration,
                        versionIndex: msg.versionIndex,
                        versionCount: msg.versionCount
                    ))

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
                    let liveReasoning = view.streamingReasoning.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !liveReasoning.isEmpty {
                        let rStyle = NSMutableParagraphStyle()
                        rStyle.lineSpacing = 3.5
                        rStyle.paragraphSpacing = 8
                        rStyle.headIndent = 10
                        rStyle.firstLineHeadIndent = 10
                        rStyle.tailIndent = -3
                        rStyle.lineBreakMode = .byWordWrapping
                        let rFont = NSFont.systemFont(ofSize: max(11, bodyFont.pointSize - 2))
                        let rText = NSMutableAttributedString()
                        rText.append(NSAttributedString(string: "▎思考过程 · 约 \(TokenEstimator.estimate(liveReasoning)) token\n", attributes: [
                            .font: NSFont.systemFont(ofSize: max(10.5, rFont.pointSize - 0.5), weight: .medium),
                            .foregroundColor: NSColor.secondaryLabelColor,
                            .paragraphStyle: rStyle
                        ]))
                        rText.append(NSAttributedString(string: liveReasoning + "\n\n", attributes: [
                            .font: rFont,
                            .foregroundColor: NSColor.secondaryLabelColor,
                            .paragraphStyle: rStyle
                        ]))
                        attr.append(rText)
                    }
                    let style = NSMutableParagraphStyle()
                    style.lineSpacing = 5.5
                    style.paragraphSpacing = 12
                    style.lineBreakMode = .byWordWrapping
                    let live: String
                    let streamChar = view.groupName != nil ? (view.pendingSpeakerName ?? view.groupName ?? "角色") : (view.character?.name ?? "角色")
                    let streamRuled = RegexTextEngine.applyDisplay(
                        MacroEngine.resolveIdentity(
                            MessageTextSanitizer.displayText(view.streamingText, renderOptions: true, preserveCardBlocks: true),
                            charName: streamChar,
                            userName: view.personaName
                        ),
                        rules: view.displayRules,
                        role: "assistant",
                        depth: 0,
                        charName: streamChar,
                        userName: view.personaName
                    )
                    let streamSegments = MessageTextSanitizer.displaySegmentsAfterRules(streamRuled)
                    var streamParts: [String] = []
                    for segment in streamSegments {
                        switch segment {
                        case .text(let plain):
                            let shown = plain.trimmingCharacters(in: .newlines)
                            if !shown.isEmpty { streamParts.append(shown) }
                        case .cardFrontend:
                            streamParts.append("【角色卡互动页面】\n页面生成完成后，可点击正文中的“打开互动页面”入口。")
                        }
                    }
                    let cleanedStream = streamParts.joined(separator: "\n")
                    if cleanedStream.isEmpty {
                        live = view.isStreaming && !view.streamingText.isEmpty ? "…" : (view.streamingText.isEmpty ? "…" : "")
                    } else {
                        live = view.isStreaming ? cleanedStream + "▍" : cleanedStream
                    }
                    attr.append(self.dialogueStyledString(live + "\n", font: bodyFont, color: NSColor.labelColor, paragraphStyle: style, dialogueColor: dialogueColor))
                }
            }

            cardPagePayloads = cardPagesForRender
            tv.textStorage?.setAttributedString(attr)
            tv.typingAttributes = [.font: bodyFont, .foregroundColor: NSColor.labelColor]

            if let hovered = lastHoverState, !messageAnchors.contains(where: { $0.id == hovered.id }) {
                lastHoverState = nil
                DispatchQueue.main.async { [weak self] in self?.onMessageHover?(nil) }
            }

            let wantsBottom = stickToBottom && (!view.messages.isEmpty || view.isGenerating)
            // 布局尺寸与滚动统一合并到下一拍执行：不在 SwiftUI updateNSView（render pass）内改 NSTextView frame。
            if let scroll = tv.enclosingScrollView {
                scheduleFrameSync(textView: tv, scrollView: scroll)
            }
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv, let scroll = tv.enclosingScrollView else { return }
                if wantsBottom {
                    // 若这期间用户已向上滚动，尊重用户位置，不再拉回底部。
                    if self.stickToBottom {
                        self.scrollToBottom(textView: tv, scrollView: scroll, animated: false)
                    }
                } else if !isSameSession {
                    self.setScrollOffset(.zero, in: scroll)
                }
                // 同会话且未处于贴底状态时保持用户当前滚动位置不动。
            }
        }

        private func scrollToBottomIfNeeded(textView tv: NSTextView, scrollView scroll: NSScrollView) {
            guard stickToBottom else { return }
            scrollToBottom(textView: tv, scrollView: scroll, animated: false)
        }

        /// 贴底滚动：使用无隐式动画的直接定位。
        /// AppKit `allowsImplicitAnimation` + `animator().setBoundsOrigin` 会在 CA Transaction commit / display link
        /// 回调里持续驱动 bounds 变化，与 SwiftUI 6.5 的 NSHostingView 异步 DisplayLink 争抢 Update.lock 并反复触发
        /// layout/constraints pass（Update Constraints in Window 超限崩溃），故统一改为瞬时定位。
        private func scrollToBottom(textView tv: NSTextView, scrollView scroll: NSScrollView? = nil, animated: Bool = false) {
            guard let scroll = scroll ?? tv.enclosingScrollView else { return }
            let maxY = max(0, tv.frame.height - scroll.contentSize.height)
            setScrollOffset(NSPoint(x: 0, y: maxY), in: scroll)
        }

        /// 统一记录程序化滚动，避免被误判成用户手动滚动而关闭贴底跟随。
        private func setScrollOffset(_ point: NSPoint, in scroll: NSScrollView) {
            lastProgrammaticScrollTime = CACurrentMediaTime()
            lastProgrammaticScrollY = point.y
            scroll.contentView.scroll(to: point)
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        private func fitWidth(textView tv: NSTextView, scrollView scroll: NSScrollView) {
            let w = scroll.contentSize.width
            guard w > 1 else { return }
            let minH = scroll.contentSize.height
            let targetMin = NSSize(width: 0, height: minH)
            if tv.minSize != targetMin {
                tv.minSize = targetMin
            }
            if abs(tv.frame.width - w) > 0.5 || tv.frame.height < minH - 0.5 {
                tv.setFrameSize(NSSize(width: w, height: max(tv.frame.height, minH)))
            }
        }
    }
}
