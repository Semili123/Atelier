import SwiftUI

// MARK: - 设置页通用布局组件

struct SettingsPageScaffold<Content: View>: View {
    let title: String
    let subtitle: String
    let content: Content

    init(_ title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 20, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let subtitle: String?
    let icon: String?
    let content: Content

    init(_ title: String, subtitle: String? = nil, icon: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                        .frame(width: 18)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

struct SettingsTag: View {
    let text: String
    var color: Color = Brand.accent

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.13)))
            .fixedSize()
    }
}

struct SettingsStatTile: View {
    let label: String
    let value: String
    let icon: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Brand.accent)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.accent.opacity(0.11)))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

struct SettingsNotice: View {
    let text: String
    var isError: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(isError ? Color.red : Color.green)
                .padding(.top, 1)
            Text(text)
                .font(.caption)
                .foregroundStyle(isError ? Color.red : .secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

struct SettingsFieldBackground: ViewModifier {
    var focused: Bool = false
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(focused ? Brand.accent.opacity(0.65) : Color(nsColor: .separatorColor).opacity(0.75), lineWidth: focused ? 1.4 : 1)
            )
    }
}

extension View {
    func settingsFieldBackground(focused: Bool = false) -> some View {
        modifier(SettingsFieldBackground(focused: focused))
    }
}

// MARK: - 主流 Agent 工具风格的自定义提供商模板

struct ProviderTemplate: Identifiable, Hashable {
    let id: String
    let name: String
    let protocolName: String
    let baseURL: String
    let models: [String]
    let symbol: String
    let hint: String

    static let all: [ProviderTemplate] = [
        ProviderTemplate(id: "deepseek", name: "DeepSeek", protocolName: "deepseek", baseURL: "https://api.deepseek.com/v1", models: ["deepseek-chat", "deepseek-reasoner"], symbol: "sparkle", hint: "DeepSeek 官方直连"),
        ProviderTemplate(id: "azure", name: "Azure OpenAI", protocolName: "azure", baseURL: "https://your-resource.openai.azure.com", models: ["gpt-4o", "gpt-4.1"], symbol: "cloud.fill", hint: "Azure 部署与 api-key 认证"),
        ProviderTemplate(id: "vertex", name: "Google Vertex AI", protocolName: "vertex", baseURL: "https://aiplatform.googleapis.com/v1/publishers/google", models: ["gemini-2.5-pro", "gemini-2.5-flash"], symbol: "triangle.fill", hint: "Vertex AI Express / Gemini 接口"),
        ProviderTemplate(id: "openai", name: "OpenAI", protocolName: "openai", baseURL: "https://api.openai.com/v1", models: ["gpt-4.1", "gpt-4.1-mini", "gpt-4o"], symbol: "circle.hexagongrid.fill", hint: "官方 OpenAI 接口"),
        ProviderTemplate(id: "anthropic", name: "Anthropic", protocolName: "anthropic", baseURL: "https://api.anthropic.com", models: ["claude-sonnet-4-5", "claude-haiku-4-5"], symbol: "a.circle.fill", hint: "Claude 原生协议"),
        ProviderTemplate(id: "openrouter", name: "OpenRouter", protocolName: "openrouter", baseURL: "https://openrouter.ai/api/v1", models: ["openai/gpt-4o-mini", "anthropic/claude-3.5-sonnet", "deepseek/deepseek-chat"], symbol: "arrow.triangle.branch", hint: "聚合多家模型（带归属头）"),
        ProviderTemplate(id: "gemini", name: "Google Gemini", protocolName: "gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta", models: ["gemini-2.5-pro", "gemini-2.5-flash", "gemini-2.0-flash"], symbol: "diamond.fill", hint: "Gemini 原生 generateContent 协议"),
        ProviderTemplate(id: "siliconflow", name: "硅基流动", protocolName: "openai", baseURL: "https://api.siliconflow.cn/v1", models: ["deepseek-ai/DeepSeek-V3", "Qwen/Qwen2.5-72B-Instruct"], symbol: "bolt.fill", hint: "国内 OpenAI 兼容"),
        ProviderTemplate(id: "groq", name: "Groq", protocolName: "openai", baseURL: "https://api.groq.com/openai/v1", models: ["llama-3.3-70b-versatile", "openai/gpt-oss-120b"], symbol: "waveform.path.ecg", hint: "Groq 高速推理（OpenAI 兼容）"),
        ProviderTemplate(id: "xai", name: "xAI", protocolName: "openai", baseURL: "https://api.x.ai/v1", models: ["grok-3-mini", "grok-4"], symbol: "xmark.circle.fill", hint: "Grok 系列（OpenAI 兼容）"),
        ProviderTemplate(id: "mistral", name: "Mistral AI", protocolName: "openai", baseURL: "https://api.mistral.ai/v1", models: ["mistral-large-latest", "mistral-small-latest"], symbol: "wind", hint: "Mistral 官方（OpenAI 兼容）"),
        ProviderTemplate(id: "moonshot", name: "Moonshot / Kimi", protocolName: "openai", baseURL: "https://api.moonshot.cn/v1", models: ["kimi-latest", "moonshot-v1-128k"], symbol: "moon.fill", hint: "Kimi 国内站（OpenAI 兼容）"),
        ProviderTemplate(id: "zai", name: "Z.AI / GLM", protocolName: "openai", baseURL: "https://api.z.ai/api/paas/v4", models: ["glm-4.6", "glm-4.5-air"], symbol: "sparkles", hint: "智谱 GLM 国际站（OpenAI 兼容）"),
        ProviderTemplate(id: "perplexity", name: "Perplexity", protocolName: "openai", baseURL: "https://api.perplexity.ai", models: ["sonar", "sonar-pro"], symbol: "magnifyingglass.circle.fill", hint: "联网搜索 Sonar 系列"),
        ProviderTemplate(id: "ollama", name: "Ollama", protocolName: "ollama", baseURL: "http://localhost:11434", models: ["qwen2.5:7b", "llama3.1:8b"], symbol: "desktopcomputer", hint: "本地推理，无需 Key"),
        ProviderTemplate(id: "lmstudio", name: "LM Studio", protocolName: "openai", baseURL: "http://localhost:1234/v1", models: [], symbol: "cube.transparent.fill", hint: "本地 OpenAI 兼容"),
        ProviderTemplate(id: "custom", name: "自定义提供商", protocolName: "openai", baseURL: "", models: [], symbol: "plus.circle.fill", hint: "手动填写连接信息")
    ]
}

enum ProviderBranding {
    static func symbol(name: String, protocolName: String, baseURL: String) -> String {
        let n = name.lowercased()
        let u = baseURL.lowercased()
        if n.contains("deepseek") { return "sparkle" }
        if n.contains("anthropic") || n.contains("claude") { return "a.circle.fill" }
        if n.contains("openrouter") { return "arrow.triangle.branch" }
        if n.contains("gemini") || n.contains("google") || n.contains("vertex") { return "diamond.fill" }
        if n.contains("azure") { return "cloud.fill" }
        if n.contains("openai") { return "circle.hexagongrid.fill" }
        if n.contains("硅基") || n.contains("siliconflow") { return "bolt.fill" }
        if protocolName.lowercased() == "ollama" || u.contains("11434") { return "desktopcomputer" }
        if u.contains("localhost") || u.contains("127.0.0.1") { return "cube.transparent.fill" }
        if protocolName.lowercased() == "anthropic" { return "a.circle.fill" }
        return "cpu"
    }

    static func color(name: String, protocolName: String, baseURL: String) -> Color {
        let n = name.lowercased()
        let u = baseURL.lowercased()
        if n.contains("deepseek") { return Color(red: 0.25, green: 0.48, blue: 0.96) }
        if n.contains("anthropic") || n.contains("claude") { return Color(red: 0.84, green: 0.45, blue: 0.26) }
        if n.contains("openrouter") { return Color(red: 0.56, green: 0.38, blue: 0.92) }
        if n.contains("gemini") || n.contains("google") { return Color(red: 0.20, green: 0.52, blue: 0.95) }
        if n.contains("openai") { return Color(red: 0.08, green: 0.62, blue: 0.46) }
        if n.contains("硅基") || n.contains("siliconflow") { return Color(red: 0.90, green: 0.36, blue: 0.28) }
        if protocolName.lowercased() == "ollama" || u.contains("11434") { return Color(red: 0.38, green: 0.42, blue: 0.48) }
        if u.contains("localhost") || u.contains("127.0.0.1") { return Color(red: 0.16, green: 0.58, blue: 0.58) }
        return Brand.accent
    }
}
