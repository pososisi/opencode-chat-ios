"""Source-level guard for the view-based CLI route; real stack animation needs iOS."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
catalog = (root / "Sources/Views/CodexIntegrations.swift").read_text()
assert "case .cli: CLIHubSettings(api: api, directory: directory)" in catalog
cli = (root / "Sources/Views/CLIHubSettings.swift").read_text()
listing, detail = cli.split("private struct CLIHubDetail:", 1)
# CLI arrives through destination-based links. Do not push a value onto
# SwiftUI's separate value path or tie the destination to a row that moves.
assert "NavigationLink(value:" not in listing
assert ".navigationDestination(for:" not in listing
assert "@State private var selectedTool: CLIHubTool?" in listing
assert "@State private var toolPresented = false" in listing
assert ".navigationDestination(isPresented: $toolPresented)" in listing
assert "CLIHubDetail(tool: selectedTool, api: api, directory: directory)" in listing
assert ".id(selectedTool.id)" in listing
row = listing.split("private func row(", 1)[1].split("private func inventoryLabel(", 1)[0]
assert "guard !toolPresented else { return }" in row
assert row.index("selectedTool = tool") < row.index("toolPresented = true")
# Retain the destination content during the native pop transition; merely
# dismissing the Boolean must not rebuild or briefly blank the destination.
assert "selectedTool = nil" not in listing
assert "String(toolPresented)" in listing
assert "guard !toolPresented else { return }" in listing.split(".task(id:", 1)[1]
assert ".refreshable { if connected && !checkingInventory && !toolPresented { await refreshInventory() } }" in listing
assert "Task { await refreshInventory() }" not in listing
# Catalog inventory changes must not own or reset the selection.
refresh = listing.split("private func refreshInventory()", 1)[1]
assert "selectedTool =" not in refresh
assert "inventoryScope != original" in refresh
assert "inventoryScope == scope && connected" in listing
# The immutable render snapshot must never shadow the mutable @State
# inventory captured by the .task. Xcode rejected the former let assignment.
assert "let inventory = scopedInventory" not in listing
assert "let inventorySnapshot = scopedInventory" in listing
assert "self.inventory = [:]; inventoryChecked = false" in listing.split(".task(id:",1)[1]
assert "inventorySnapshot[tool.id]" in listing
assert ".task(id:" in detail
print("CLI navigation structural policy: view-based stable detail, independent inventory and scope passed")
