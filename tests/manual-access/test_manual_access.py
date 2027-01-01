from pathlib import Path
import json
ROOT = Path(__file__).resolve().parents[2]
def text(path): return (ROOT / path).read_text()
model = text("Sources/App/AppModel.swift")
root_view = text("Sources/App/RootView.swift")
settings = text("Sources/App/SettingsView.swift")
app = text("Sources/App/CardFaceApp.swift")
core = text("Sources/Core/SamaeAccessCore.swift")
terminus = text("Sources/Access/Terminus/SamaeTerminusAccess.swift")
tools = text("Sources/App/ToolsView.swift")
history = json.loads(text("Sources/Resources/changelog.json"))["versions"]
bootstrap = model.split("func bootstrap() async {",1)[1].split("func startTerminus",1)[0]
assert "automatic startup setup skipped" in bootstrap
assert "startTerminus(" not in bootstrap
assert "ensureAccessReady()" not in bootstrap
assert "consumeSavedTokens()" not in app
assert "func beginManualAccessSession()" in model
assert "model.beginManualAccessSession()" in settings
test_access = model.split("func testAccess() {",1)[1].split("func startTerminus",1)[0]
assert "beginManualAccessSession" not in test_access
assert "hotd0g" not in test_access and "worse_query" not in test_access
assert "probeTarget(root: ContainerLookup.dataRoot" in test_access
assert '"/Applications/Preferences.app"' in test_access
assert "guard SamaeAccessCore.isManualAccessAuthorized else { return false }" in terminus
assert not (ROOT/"Sources/Core/Hotd0g.swift").exists()
assert not (ROOT/"Sources/Core/MCMExploit.swift").exists()
assert not (ROOT/"Sources/Gestalt/WorseQuerySwift.swift").exists()
assert "SnowBoardThemeTool" not in tools
assert "Terminus required" not in tools
assert "enteredBackground = true" in root_view
assert "model.requireManualAccess()" in root_view
require_manual = model.split("func requireManualAccess() {",1)[1].split("nonisolated static func forceEstablishAccess",1)[0]
assert require_manual.index("SamaeTerminusAccess.isActive") < require_manual.index("SamaeAccessCore.requireManualAccess()")
release = next(v for v in history if v["version"] == "3.9.3.5")
assert "3.9.3.5 (45)" in release["notes"]
print("manual access session checks passed")
