import SwiftUI

/// Bundled reference catalog only. No credentials, installer or remote hooks.
struct AgentSkillsSettings: View {
    private func tr(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    private var groups: [(String, [String])] {
        [
            (tr("Выбор навыка", "Skill selection", "Вибір навички"), ["using-agent-skills"]),
            (tr("Требования и план", "Requirements & planning", "Вимоги та план"), ["interview-me", "idea-refine", "spec-driven-development", "constraint-driven-development", "planning-and-task-breakdown"]),
            (tr("Разработка", "Implementation", "Розробка"), ["incremental-implementation", "test-driven-development", "context-engineering", "source-driven-development", "doubt-driven-development", "frontend-ui-engineering", "api-and-interface-design"]),
            (tr("Проверка", "Verification", "Перевірка"), ["browser-testing-with-devtools", "debugging-and-error-recovery"]),
            (tr("Ревью и безопасность", "Review & security", "Рев’ю та безпека"), ["code-review-and-quality", "code-simplification", "security-and-hardening", "performance-optimization", "accessibility-engineering"]),
            (tr("Подготовка к релизу", "Release preparation", "Підготовка до релізу"), ["git-workflow-and-versioning", "ci-cd-and-automation", "deprecation-and-migration", "documentation-and-adrs", "observability-and-instrumentation", "shipping-and-launch"])
        ]
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Agent Skills", detail: tr("26 навыков разработки. Агент видит краткий каталог и запрашивает полный текст только нужного навыка.", "26 engineering skills. The agent sees a short catalog and reads only the selected skill.", "26 навичок розробки. Агент бачить короткий каталог і запитує повний текст лише потрібної навички."), symbol: "list.bullet.rectangle", metadata: .service("agent-skills"))
                Text(verbatim: tr("Без API-ключей, глобальных хуков и автоматических пушей. Доступно после обновления сервера или каталога OpenCode.", "No API keys, global hooks or automatic pushes. Available after updating the server or OpenCode catalog.", "Без API-ключів, глобальних хуків та автоматичних пушів. Доступно після оновлення сервера або каталогу OpenCode."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(groups.indices, id: \.self) { index in
                DisclosureGroup {
                    ForEach(groups[index].1, id: \.self) { skill in
                        Text(verbatim: skill).font(.subheadline.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } label: {
                    LabeledContent(groups[index].0, value: String(groups[index].1.count))
                }
            }
            Section {
                IntegrationDocumentationLink(title: "GitHub · MIT", destination: URL(string: "https://github.com/addyosmani/agent-skills/tree/702dac3bb2282d8c88c003acb15070e21331cd08")!)
            }
        }
        .integrationSurface().navigationTitle("Agent Skills").navigationBarTitleDisplayMode(.inline)
    }
}
