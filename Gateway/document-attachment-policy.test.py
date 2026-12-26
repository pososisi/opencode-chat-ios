from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(p):return (root/p).read_text()
picker=read('Sources/Views/AttachmentPickers.swift')
oc=read('Sources/Views/ChatView.swift')
desk=read('Sources/Views/CodexDesk.swift')
api=read('Sources/Network/CodexGateway.swift')
assert 'var contentTypes: [UTType] = [.item]' in picker and 'var asCopy = true' in picker
assert 'ComposerDocumentReader.readAttachment(at: url)' in oc
assert 'ComposerDocumentReader.readAttachment(at: url)' in desk
assert '.sheet(isPresented: $showFile)' in desk and '.fileImporter(isPresented: $showFile' not in desk
assert 'DocumentPicker { urls in' in desk
assert 'Task.detached(priority: .userInitiated)' in desk
assert 'let size = info.fileSize, size <= 20 * 1024 * 1024' in picker
assert 'TelegramSessionAttachment.looksLikeSession' in picker
assert 'ForEach(documentAttachments)' in desk and 'documentAttachments.removeAll' in desk
assert 'documentAttachments.isEmpty' in desk and '20 - documentAttachments.count' in desk
assert 'api.uploadChatAttachment(file, directory: directory' in desk
assert 'documentReceipts[file.id]' in desk and 'User attached a file in the project:' in desk
assert 'status["fileAttachments"] as? Bool == true' in api
assert 'fileName": name' in api and 'OpenedChatAttachments/' in api and 'SHA256.hash(data: file.data)' in api
assert 'if !api.supportsFileAttachments' in desk and 'bytes <= 48000' in desk
print('Shared Files importer; bounded multiple attachments, binary upload with hash, scoped receipt and old-server UTF8 fallback')
