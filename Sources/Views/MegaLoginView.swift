import SwiftUI

struct MegaLoginView: View {
    @ObservedObject var controller: MegaCloudController
    @Environment(\.dismiss) private var dismiss

    @State private var email: String
    @State private var password = ""
    @State private var secondFactorCode = ""
    @State private var isSubmitting = false
    @State private var errorText: String?

    init(controller: MegaCloudController) {
        self.controller = controller
        _email = State(initialValue: controller.rememberedEmail)
        _password = State(initialValue: KeychainStore.read("mega.account.password") ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Аккаунт MEGA") {
                    TextField("E-mail", text: $email)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)

                    SecureField("Пароль", text: $password)

                    TextField("Код 2FA (если включён)", text: $secondFactorCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            if isSubmitting {
                                ProgressView()
                            }
                            Text(LocalizedStringKey(isSubmitting ? "Входим…" : "Войти"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(!canSubmit)
                } footer: {
                    Text(verbatim: CatalogLanguage.text("Пароль сохраняется в защищённой связке ключей iCloud. Код 2FA не сохраняется. Для MEGA используется встроенный megajs.", "The password is stored in iCloud Keychain; the 2FA code is never saved. MEGA uses embedded megajs.", "Пароль зберігається у захищеній В’язці ключів iCloud. Код 2FA не зберігається. Для MEGA використовується вбудований megajs."))
                }
            }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .navigationTitle("MEGA")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }
                }
            }
        }
    }

    private var canSubmit: Bool {
        !isSubmitting
            && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    private func submit() {
        guard canSubmit else { return }

        isSubmitting = true
        errorText = nil

        let emailValue = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let passwordValue = password
        let codeValue = secondFactorCode.trimmingCharacters(in: .whitespacesAndNewlines)

        Task { @MainActor in
            let success = await controller.login(
                email: emailValue,
                password: passwordValue,
                secondFactorCode: codeValue
            )
            isSubmitting = false

            if success {
                dismiss()
            } else {
                errorText = controller.errorMessage
                controller.errorMessage = nil
            }
        }
    }
}
