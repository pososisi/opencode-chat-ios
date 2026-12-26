"""Source regressions for the direct single-XIP picker and local file fallback."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
view=(root/'Sources/Views/XtoolImportControl.swift').read_text()
reader=(root/'Sources/App/XtoolArchiveReader.swift').read_text()
project=(root/'project.yml').read_text()
pickers=(root/'Sources/Views/AttachmentPickers.swift').read_text()
assert 'UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: asCopy)' in pickers
assert 'controller.allowsMultipleSelection = allowsMultipleSelection' in pickers
assert 'DocumentPicker(allowsMultipleSelection: true, contentTypes: [xipContentType], asCopy: true)' in view
assert '.sheet(isPresented: $choosing)' in view and '.fileImporter(' not in view
assert 'urls.count == 1' in view and 'startAccessingSecurityScopedResource()' in view
assert 'didDeliver' in pickers and 'deliver(urls)' in pickers
assert 'LSSupportsOpeningDocumentsInPlace: true' in project
assert 'UIFileSharingEnabled: true' in project
assert 'appendingPathComponent("Xcode", isDirectory: true)' in view
assert 'values.isExcludedFromBackup = true' in view
assert 'url.pathExtension.lowercased() == "xip"' in view
assert 'detail.isRegularFile == true && detail.isSymbolicLink != true' in view
assert 'receipt.url.pathExtension.lowercased() == "xip"' in view
assert 'withTaskCancellationHandler' in reader and 'coordination.cancel()' in reader
assert '32 * 1024 * 1024 * 1024' in reader
assert 'read(upToCount: 4)' in reader and '0x78, 0x61, 0x72, 0x21' in reader
assert 'hash.update(data: bytes)' in reader and 'hash.finalize()' in reader
print('XIP: working shared copy picker, one XIP accepted, local XIP fallback, cancellable coordinated stream')
