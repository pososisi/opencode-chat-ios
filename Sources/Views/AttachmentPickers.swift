import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DocumentPicker: UIViewControllerRepresentable {
    var allowsMultipleSelection = true
    var onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        controller.allowsMultipleSelection = allowsMultipleSelection
        controller.delegate = context.coordinator
        controller.shouldShowFileExtensions = true
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        controller.allowsEditing = false
        return controller
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onImage: (UIImage) -> Void

        init(onImage: @escaping (UIImage) -> Void) {
            self.onImage = onImage
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                onImage(image)
            }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
        }
    }
}

struct AttachmentPickerModifier: ViewModifier {
    @Binding var showMenu: Bool
    @Binding var showDocuments: Bool
    @Binding var showCamera: Bool
    @Binding var showPhotos: Bool
    @Binding var photoItems: [PhotosPickerItem]

    var onPickURLs: ([URL]) -> Void
    var onCameraImage: (UIImage) -> Void
    var onPhotos: ([PhotosPickerItem]) -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Прикрепить", isPresented: $showMenu, titleVisibility: .visible) {
                Button {
                    showPhotos = true
                } label: {
                    Label("Фото из галереи", systemImage: "photo.on.rectangle")
                }

                Button {
                    showDocuments = true
                } label: {
                    Label("Файлы", systemImage: "folder")
                }

                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        showCamera = true
                    } label: {
                        Label("Камера", systemImage: "camera")
                    }
                }

                Button("Отмена", role: .cancel) {}
            }
            .sheet(isPresented: $showDocuments) {
                DocumentPicker { urls in
                    showDocuments = false
                    onPickURLs(urls)
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker { image in
                    showCamera = false
                    onCameraImage(image)
                }
                .ignoresSafeArea()
            }
            .photosPicker(
                isPresented: $showPhotos,
                selection: $photoItems,
                maxSelectionCount: 6,
                matching: .images
            )
            .onChange(of: photoItems) { items in
                guard !items.isEmpty else { return }
                onPhotos(items)
            }
    }
}
