from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
def text(path): return (ROOT / path).read_text()

tool = text("Sources/App/WalletCardTool.swift")
model = text("Sources/App/AppModel.swift")
store = text("Sources/Core/CardStore.swift")

# The page scans on entry; it must not render its initial empty list as
# "no cards", and the entry scan must not start Terminus by itself.
assert "await model.rescan(showSpinner: false)" in tool
assert "model.hasScannedCards" in tool
assert tool.index("model.hasScannedCards") < tool.index('L("No Wallet cards found")')
assert 'L("Could not scan Wallet cards")' in tool
assert "startTerminus" not in tool

# Scan state: error only on a real failure, empty only after a scan ran,
# and overlapping scans are refused instead of racing.
assert "hasScannedCards = true" in model
assert "guard !isScanningCards else { return }" in model
rescan = model.split("func rescan(", 1)[1].split("func apply(", 1)[0]
assert "self.errorText = nil" in rescan
assert "self.errorText = error.localizedDescription" in rescan

# Enabling Terminus in Settings refreshes the wallet list on both paths.
start = model.split("func startTerminus(", 1)[1].split("func testAccess()", 1)[0]
assert "await self.rescan(showSpinner: false)" in start

# A successfully read but empty Cards directory is a result, not an error;
# access/list failures throw with their real reason.
assert "noCards" not in store
assert "throw CardStoreError.list" in store
assert 'name.hasSuffix(".pkpass")' in store
assert "isDir.boolValue else { continue }" in store
assert "/private/var/mobile/Library/Passes/Cards" in store

# Scan logs carry counts only, never card names or ids.
scan = store.split("func scan()", 1)[1].split("// MARK: - 写入卡面", 1)[0]
assert "displayName" not in scan
assert "card.id" not in scan

# Terminus only: no removed fallback routes come back with this fix.
for gone in ("hotd0g", "worse_query"):
    assert gone not in store and gone not in tool and gone not in rescan

print("wallet card scan checks passed")
