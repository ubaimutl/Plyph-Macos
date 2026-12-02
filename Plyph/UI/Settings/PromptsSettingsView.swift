import SwiftUI

struct PromptsSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        SettingsPage(
            title: "Personalization & Prompts",
            subtitle: "Share background context with your AI, customize variables, and tune built-in instructions."
        ) {
            personalizationGroup
            variablesGroup
            builtInGroup
        }
    }

    private var personalizationGroup: some View {
        SettingsSection(
            "Personal context",
            subtitle: "Optional background about you (role, preferred dialect, writing style). Used only when relevant."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                PromptEditor(
                    label: "About you & preferences",
                    placeholder: "e.g. I am a macOS software engineer. Prefer concise British English.",
                    text: $settings.personalPreferences)

                Divider()

                Text("Include personal context in built-in actions")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                SettingsToggleRow(
                    title: "Ask AI",
                    subtitle: "Use your personal context when answering questions in Ask.",
                    isOn: $settings.askUsePersonalPreferences)
                Divider()
                SettingsToggleRow(
                    title: "Correct selected text",
                    subtitle: "Apply your spelling/dialect preferences when correcting.",
                    isOn: $settings.correctUsePersonalPreferences)
                Divider()
                SettingsToggleRow(
                    title: "Rewrite selected text",
                    subtitle: "Reflect your writing style preferences when rewriting.",
                    isOn: $settings.rewriteUsePersonalPreferences)
                Divider()
                SettingsToggleRow(
                    title: "Run selected prompt",
                    subtitle: "Include your personal context when running selected text as a prompt.",
                    isOn: $settings.promptUsePersonalPreferences)
            }
        }
    }

    private var variablesGroup: some View {
        SettingsSection(
            "Prompt variables",
            subtitle: "Reuse these values in any custom or built-in prompt without repeating them."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Language") {
                    TextField("Language", text: $settings.variableLanguage)
                        .textFieldStyle(.roundedBorder)
                }
                LabeledContent("Tone") {
                    TextField("Tone", text: $settings.variableTone)
                        .textFieldStyle(.roundedBorder)
                }
                LabeledContent("Style") {
                    TextField("Style", text: $settings.variableStyle)
                        .textFieldStyle(.roundedBorder)
                }
                Text("Available in prompts as ${language}, ${tone}, ${style}, and ${selection}.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var builtInGroup: some View {
        SettingsSection(
            "Built-in prompts",
            subtitle: "Changes apply the next time the corresponding action runs."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                PromptEditor(
                    label: "Correction prompt",
                    text: $settings.promptCorrect)
                Divider()
                PromptEditor(
                    label: "Rewrite prompt",
                    text: $settings.promptRewrite)
                Divider()
                PromptEditor(
                    label: "Run-prompt system guidance",
                    text: $settings.promptRun)

                Divider()
                HStack {
                    Spacer()
                    Button("Reset Built-in Prompts") {
                        settings.promptCorrect = SettingsStore.defaultPromptCorrect
                        settings.promptRewrite = SettingsStore.defaultPromptRewrite
                        settings.promptRun = SettingsStore.defaultPromptRun
                    }
                    .plyphGlassButton(prominent: false)
                    .controlSize(.small)
                }
            }
        }
    }
}

struct PromptEditor: View {
    let label: String
    var placeholder: String = ""
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .frame(minHeight: 64, maxHeight: 120)
                    .font(.body)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                    }

                if text.isEmpty && !placeholder.isEmpty {
                    Text(placeholder)
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}
