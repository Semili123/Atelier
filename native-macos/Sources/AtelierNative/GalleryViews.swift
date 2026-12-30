import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GalleryStyleSection: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("画风提示词会追加到每次生图提示词前，适合固定统一画风；反向词用于排除不想要的画面元素。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: 10) {
                Text("生图渠道").font(.caption).foregroundStyle(.secondary)
                Picker("生图渠道", selection: Binding(
                    get: { store.galleryProviderKind },
                    set: { store.galleryProviderKind = $0; _ = store.persistMetaSettings() }
                )) {
                    ForEach(ImageProviderKind.allCases) { k in Text(k.label).tag(k.rawValue) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 170)
                if store.galleryProviderKind != ImageProviderKind.openai.rawValue {
                    Text(store.galleryProviderKind == ImageProviderKind.comfyui.rawValue ? "ComfyUI 地址与工作流 JSON 可在下方填写" : "接口地址 / API Key（当前模型与 API 通道）")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if store.galleryProviderKind == ImageProviderKind.comfyui.rawValue {
                HStack(spacing: 8) {
                    TextField("", text: $store.galleryComfyEndpoint, prompt: Text("ComfyUI 地址，如 http://127.0.0.1:8188/prompt"))
                        .textFieldStyle(.roundedBorder).font(.caption)
                    TextField("", text: $store.galleryComfyModel, prompt: Text("ckpt_name"))
                        .textFieldStyle(.roundedBorder).font(.caption).frame(width: 130)
                }
                TextField("", text: $store.galleryComfyWorkflow, prompt: Text("工作流 JSON（可含 {{prompt}} {{negative}} {{width}} {{height}} {{reference_image}} {{lora_name}} {{lora_strength}} 占位；留空用默认 txt2img）"), axis: .vertical)
                    .textFieldStyle(.roundedBorder).font(.caption).lineLimit(1...3)
                HStack(spacing: 8) {
                    TextField("", text: $store.galleryComfyReferenceImagePath, prompt: Text("参考图路径（ComfyUI LoadImage，可选）"))
                        .textFieldStyle(.roundedBorder).font(.caption)
                    Button("选择…") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.image]
                        panel.allowsMultipleSelection = false
                        panel.canChooseDirectories = false
                        if panel.runModal() == .OK, let url = panel.url {
                            store.galleryComfyReferenceImagePath = url.path
                            _ = store.persistMetaSettings()
                        }
                    }
                    .font(.caption)
                    if !store.galleryComfyReferenceImagePath.isEmpty {
                        Button("清除") {
                            store.galleryComfyReferenceImagePath = ""
                            _ = store.persistMetaSettings()
                        }
                        .font(.caption)
                    }
                }
                HStack(spacing: 8) {
                    TextField("", text: $store.galleryComfyLoRAName, prompt: Text("LoRA 文件名（可选，如 styles/anime.safetensors）"))
                        .textFieldStyle(.roundedBorder).font(.caption)
                    Text(String(format: "%.2f", store.galleryComfyLoRAStrength))
                        .font(.caption2).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                    Slider(value: $store.galleryComfyLoRAStrength, in: 0...2, step: 0.05)
                        .frame(width: 110)
                        .help("LoRA 强度（strength_model / strength_clip）")
                }
            } else if store.galleryProviderKind == ImageProviderKind.novelai.rawValue || store.galleryProviderKind == ImageProviderKind.gemini.rawValue || store.galleryProviderKind == ImageProviderKind.customHTTP.rawValue {
                TextField("", text: Binding(
                    get: {
                        if store.galleryProviderKind == ImageProviderKind.novelai.rawValue { return store.galleryNovelAIEndpoint }
                        if store.galleryProviderKind == ImageProviderKind.gemini.rawValue { return store.galleryGeminiEndpoint }
                        return store.galleryImageCustomEndpoint
                    },
                    set: { v in
                        if store.galleryProviderKind == ImageProviderKind.novelai.rawValue { store.galleryNovelAIEndpoint = v }
                        else if store.galleryProviderKind == ImageProviderKind.gemini.rawValue { store.galleryGeminiEndpoint = v }
                        else { store.galleryImageCustomEndpoint = v }
                    }
                ), prompt: Text("接口地址 URL"))
                .textFieldStyle(.roundedBorder).font(.caption)
                if store.galleryProviderKind == ImageProviderKind.customHTTP.rawValue {
                    TextField("", text: $store.galleryImageCustomBody, prompt: Text("自定义 JSON 请求体模板（支持 {{prompt}} {{negative}} {{size}} {{model}}），留空用默认"), axis: .vertical)
                        .textFieldStyle(.roundedBorder).font(.caption).lineLimit(1...2)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("画风提示词")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("", text: $store.galleryStylePrompt, prompt: Text("如 anime illustration, soft lighting, film grain"), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...2)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("反向词（negative prompt）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("", text: $store.galleryNegativePrompt, prompt: Text("如 lowres, bad anatomy, extra fingers, watermark"), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...2)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onChange(of: store.galleryComfyReferenceImagePath) { _, _ in _ = store.persistMetaSettings() }
        .onChange(of: store.galleryComfyLoRAName) { _, _ in _ = store.persistMetaSettings() }
        .onChange(of: store.galleryComfyLoRAStrength) { _, _ in _ = store.persistMetaSettings() }
        .onChange(of: store.galleryComfyWorkflow) { _, _ in _ = store.persistMetaSettings() }
        .onChange(of: store.galleryComfyEndpoint) { _, _ in _ = store.persistMetaSettings() }
    }
}

struct GalleryTile: View {
    let item: GalleryItem
    let store: Store
    let openPreview: (GalleryPreviewItem) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var isRedrawing: Bool {
        store.galleryRedrawingId == item.messageId
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                Color.secondary.opacity(0.08)
                if let img = store.cachedImage(for: item.url, maxPixel: 800) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(hovered && !reduceMotion ? 1.035 : 1)
                } else {
                    Text("图片无法读取").font(.caption).foregroundStyle(.secondary)
                }
                if isRedrawing {
                    Color.black.opacity(0.48)
                    VStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("重绘中…").font(.caption).foregroundStyle(.white)
                    }
                    .transition(.opacity)
                }
                if hovered && !isRedrawing {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        Spacer()
                    }
                    .padding(8)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 220)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(hovered ? Brand.accent.opacity(0.38) : Color.black.opacity(0.06), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if let img = store.cachedImage(for: item.url, maxPixel: 1600) {
                    openPreview(GalleryPreviewItem(
                        url: item.url,
                        image: img,
                        title: item.title,
                        subtitle: item.subtitle,
                        prompt: item.prompt
                    ))
                }
            }

            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.callout)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    store.startGalleryGeneration(reusePrompt: item.prompt, replaceMessageId: item.messageId)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .lmCircleButton(.neutral, diameter: 24)
                .disabled(store.isGeneratingImage || item.prompt.isEmpty)
                .help("用原提示词重新生成并替换这张配图")
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(hovered ? 0.055 : 0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(hovered ? 0.10 : 0.04), lineWidth: 1)
        )
        .shadow(color: .black.opacity(hovered ? 0.10 : 0.045), radius: 5, x: 0, y: 2)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovered)
        .motion(Motion.fade, value: isRedrawing)
        .help("点击预览 \(item.url.lastPathComponent)；标题：\(item.title)")
        .contextMenu {
            Button("预览大图") {
                if let img = store.cachedImage(for: item.url, maxPixel: 1600) {
                    openPreview(GalleryPreviewItem(
                        url: item.url,
                        image: img,
                        title: item.title,
                        subtitle: item.subtitle,
                        prompt: item.prompt
                    ))
                }
            }
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
            Button("复制原提示词") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.prompt, forType: .string)
                store.galleryNotice = "已复制生图提示词。"
            }
            .disabled(item.prompt.isEmpty)
            Divider()
            Button("用原提示词重绘并替换") {
                store.startGalleryGeneration(reusePrompt: item.prompt, replaceMessageId: item.messageId)
            }
            .disabled(store.isGeneratingImage || item.prompt.isEmpty)
        }
    }
}
