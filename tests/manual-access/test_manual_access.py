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
assert "beginManualAccessSession()\n        isTestingAccess = true" in model
assert "guard Hotd0g.isManualAccessAuthorized else { return false }" in model
assert "guard isManualAccessAuthorized else { return false }" in hotd0g
assert "guard isManualAccessAuthorized else {" in hotd0g
assert "guard isManualAccessAuthorized else { return (0, []) }" in hotd0g
assert "guard Hotd0g.isManualAccessAuthorized else { return false }" in terminus
assert "guard Hotd0g.isManualAccessAuthorized else { return false }" in mcm

assert "enteredBackground = true" in root_view
assert "model.requireManualAccess()" in root_view
assert "func requireManualAccess()" in model
release = next(v for v in history if v["version"] == "3.9.3.5")
assert "设置访问权限" in release["notes"]
assert "3.9.3.5 (45)" in release["notes"]

print("manual access session checks passed")
