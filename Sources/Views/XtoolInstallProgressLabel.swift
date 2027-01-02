import SwiftUI

extension XtoolInstallProgress.Stage {
    var title: String {
        switch self {
        case .swiftDownload: return CatalogLanguage.text("Загрузка Swift", "Downloading Swift", "Завантаження Swift")
        case .xtoolDownload: return CatalogLanguage.text("Загрузка xtool", "Downloading xtool", "Завантаження xtool")
        case .extractingXIP: return CatalogLanguage.text("Распаковка XIP", "Extracting XIP", "Розпакування XIP")
        }
    }
}

/// Always beside the setup action; no need to expand the installer journal.
struct XtoolInstallProgressLabel: View {
    let progress: XtoolInstallProgress?
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(verbatim: CatalogLanguage.text("Подождите…", "Please wait…", "Зачекайте…"))
                .font(.body.weight(.semibold))
            if let progress {
                Text("\(progress.percent)%").monospacedDigit()
                    .font(.body.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}
