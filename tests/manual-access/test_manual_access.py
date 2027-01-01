from pathlib import Path
import json

ROOT = Path(__file__).resolve().parents[2]

def text(path):
    return (ROOT / path).read_text()

model = text("Sources/App/AppModel.swift")
root_view = text("Sources/App/RootView.swift")
settings = text("Sources/App/SettingsView.swift")
app = text("Sources/App/CardFaceApp.swift")
hotd0g = text("Sources/Core/Hotd0g.swift")
terminus = text("Sources/Access/Terminus/SamaeTerminusAccess.swift")
mcm = text("Sources/Core/MCMExploit.swift")
history = json.loads(text("Sources/Resources/changelog.json"))["versions"]

bootstrap = model.split("func bootstrap() async {", 1)[1].split("private func prepareHotd0gAccess", 1)[0]
assert "automatic startup setup skipped" in bootstrap
assert "startTerminus(" not in bootstrap
assert "ensureAccessReady()" not in bootstrap
assert "prepareHotd0gAccess()" not in bootstrap
assert "consumeSavedTokens()" not in app

assert "func beginManualAccessSession()" in model
assert "model.beginManualAccessSession()" in settings
assert 'L("Tap to obtain access for this session")' in settings
test_access = model.split("func testAccess() {", 1)[1].split("private func runSamaeSelfTestIfNeeded", 1)[0]
assert "beginManualAccessSession" not in test_access
assert "requireManualAccess" not in test_access
assert "mgTestHotd0gRoute()" in test_access
assert "mgTestWorseQueryRoute()" in test_access
assert 'L("hotd0g route")' in test_access
assert 'L("worse_query route")' in test_access
# worse_query covers three container paths, each probed on its own.
assert "wqTestRoute(path: path)" in test_access
assert "ContainerLookup.dataRoot, true" in test_access
assert "ContainerLookup.appGroupRoot, true" in test_access
assert '"/Applications", false' in test_access
assert "Hotd0g.testRouteGrant(path)" in test_access
assert "guard Hotd0g.isManualAccessAuthorized else { return false }" in model
assert "guard isManualAccessAuthorized else { return false }" in hotd0g
assert "guard isManualAccessAuthorized else {" in hotd0g
assert "guard Hotd0g.isManualAccessAuthorized else { return false }" in terminus
# Splork/hotd0g route has its own switch: acquireSplorkOnly is not
# behind the Terminus manual gate, but acquireAutoToken still is.
splork_only = mcm.split("static func acquireSplorkOnly()",1)[1].split("static func acquireAutoToken",1)[0]
assert "isManualAccessAuthorized" not in splork_only
assert "guard Hotd0g.isManualAccessAuthorized else { return false }" in mcm

assert "enteredBackground = true" in root_view
assert "model.requireManualAccess()" in root_view
assert "func requireManualAccess()" in model
# Foreground return keeps a live session connected (real state); only a
# session that never established access goes back behind the manual gate.
require_manual = model.split("func requireManualAccess() {", 1)[1].split("nonisolated static func forceEstablishAccess", 1)[0]
assert "SamaeTerminusAccess.isActive" in require_manual
assert "accessEstablished" in require_manual
assert require_manual.index("SamaeTerminusAccess.isActive") < require_manual.index("Hotd0g.requireManualAccess()")
release = next(v for v in history if v["version"] == "3.9.3.5")
assert "设置访问权限" in release["notes"]
assert "3.9.3.5 (45)" in release["notes"]

print("manual access session checks passed")
