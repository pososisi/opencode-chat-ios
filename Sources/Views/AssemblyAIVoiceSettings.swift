import SwiftUI

/// Legacy entry retained only for old references. Never mutate previously
/// stored credentials; the actual recognizer is now exclusively TinyASR.
struct AssemblyAIVoiceSettings: View {
    var body: some View {
        List {
            Section {
                Text(verbatim: CatalogLanguage.text(
                    "Распознавание голосовых работает локально через TinyASR. Ранее сохранённый ключ AssemblyAI не используется и не удалён.",
                    "Voice transcription runs locally through TinyASR. The previously saved AssemblyAI key is not used or deleted.",
                    "Розшифрування голосових працює локально через TinyASR. Раніше збережений ключ AssemblyAI не використовується й не видалений."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .integrationSurface()
        .navigationTitle("AssemblyAI")
    }
}
