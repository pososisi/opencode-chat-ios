#!/usr/bin/env python3
"""Native menu tint is explicit, contrast-aware, and a semantic update only."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
source = (root / "Sources/Views/PersistentNativeMenu.swift").read_text()
for field in (r"@Environment(\.paletteRevision)", r"@Environment(\.colorScheme)",
              r"@Environment(\.colorSchemeContrast)",
              "AccentActionForeground.color(", "contrast == .increased ? 4.5 : 3"):
    assert field in source, field
# The native button uses the chosen tint but doesn't reconstruct during polling.
assert "let accentChanged = context.coordinator.updateAccent(accent)" in source
assert "guard accent?.isEqual(color) != true else { return false }" in source
accent_update = source.split("if accentChanged {", 1)[1].split("let changed = driver.update", 1)[0]
assert "configuration.baseForegroundColor = accent" in accent_update
assert "button.configuration = configuration" in accent_update and "button.tintColor = accent" in accent_update
assert "baseBackgroundColor" not in accent_update
assert "driver.update(scope: scope, tree: tree, enabled: enabled) || accentChanged" in source
assert "button.menu = UIMenu(" in source and source.count("button.menu = UIMenu(") == 1
assert "if changed {" in source
# Only ordinary interactive symbols adopt explicit palette colour. UIKit retains
# control of native menu text, destructive/disabled states, and checkmarks.
assert "accentEnabled: enabled && !destructive" in source
assert "accentEnabled: false), attributes: .disabled" in source
assert "accentEnabled: enabled), children:" in source
assert ".withTintColor(accent, renderingMode: .alwaysOriginal)" in source
assert "image.withRenderingMode(.alwaysTemplate)" in source
assert "attributes.insert(.destructive)" in source and "attributes.insert(.disabled)" in source
assert "state: checked ? .on : .off" in source
assert "button.showsMenuAsPrimaryAction = true" in source
assert "revision.perform(id, generation: generation)" in source
# Shared ellipsis still uses the contrast-aware SwiftUI action glyph.
chat = (root / "Sources/Views/ChatView.swift").read_text()
glyph = chat.split("struct ChatHeaderButtonGlyph: View",1)[1].split("struct ChatHeaderChrome",1)[0]
assert ".accentActionForeground()" in glyph
print("Native menu accent: palette-aware original images, native text and roles, unchanged menu identity on equivalent colour and tree")

assert "@Environment(\\.isEnabled) private var ancestorEnabled" in source
assert "let effectiveEnabled = enabled && ancestorEnabled" in source
assert "enabled: effectiveEnabled, onOpen: onOpen" in source

assert "button.accessibilityValue = selectedAccessibilityValue" in source
