"""Source regressions for the direct single-XIP picker and local file fallback."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
view=(root/'Sources/Views/XtoolImportControl.swift').read_text()
reader=(root/'Sources/App/XtoolArchiveReader.swift').read_text()
project=(root/'project.yml').read_text()
assert 'UIDocumentPickerViewController(forOpeningContentTypes: [type], asCopy: false)' in view
assert 'controller.allowsMultipleSelection = false' in view
assert 'presenter.present(controller, animated: true)' in view
assert '.sheet(isPresented: $choosing' not in view and '.fileImporter(' not in view
assert 'urls.count == 1' in view and 'startAccessingSecurityScopedResource()' in view
assert 'guard picker === controller, let callback = completion' in view
assert 'completion = nil' in view and 'callback(receipt)' in view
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
print('XIP: direct single-file open-in-place, one receipt, local XIP fallback, cancellable coordinated stream')
