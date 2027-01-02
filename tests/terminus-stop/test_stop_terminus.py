#!/usr/bin/env python3
"""Stop Terminus (official 3.9.10) adapted to this fork: manual access gate,
Gestalt-overlay respring and the access-check subpage stay as they are.
A stopped session is not re-warmed and does not resume after a respring;
Run Terminus starts it again. Test Access never enables Terminus."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def text(path):
    return (ROOT / path).read_text()


model = text("Sources/App/AppModel.swift")
settings = text("Sources/App/SettingsView.swift")

# State and stop action.
assert "@Published private(set) var isTerminusStopped = false" in model
assert "@Published private(set) var isStoppingTerminus = false" in model
assert "func stopTerminus()" in model
stop = model.split("func stopTerminus() {", 1)[1].split(
    "/// A kernel/ANE session cannot be kept alive", 1)[0]
assert "isTerminusStopped = true" in stop
assert "terminusWarmGeneration += 1" in stop
assert "await warm.value" in stop, "stop waits for an in-flight warm-up"
assert "SamaeTerminusLiveMode.shared.stop()" in stop
assert "SamaeTerminusReleaseKernelSession()" in stop
assert "removeObject(forKey: Self.terminusResumeBootKey)" in stop

# No automatic recovery while stopped.
warm = model.split("private func warmTerminusKernelInBackground() {", 1)[1].split(
    "func stopTerminus()", 1)[0]
assert "!isTerminusStopped" in warm
assert "generation == self.terminusWarmGeneration" in warm
respring = model.split("func respring() {", 1)[1].split(
    "// MARK: - Terminus resume", 1)[0]
assert "!isTerminusStopped" in respring, "stopped session notes no resume"
resume = model.split("func resumeTerminusAfterRespring() {", 1)[1].split(
    "var cardsRoot", 1)[0]
assert "if isTerminusStopped" in resume

# Run Terminus clears the stopped state; nothing else does.
start = model.split("func startTerminus(", 1)[1].split(
    "/// Safe write probe", 1)[0]
assert "isTerminusStopped = false" in start
# One declaration plus the single clearing site in startTerminus.
assert model.count("isTerminusStopped = false") == 2
test_access = model.split("func testAccess() {", 1)[1]
assert "isTerminusStopped = false" not in test_access
assert "beginManualAccessSession" not in test_access

# Settings: Stop row only while a kernel session is live, Run row returns
# after a stop, confirmation before stopping.
assert "case stop" in settings
assert "model.isTerminusMode && kernelSessionActive" in settings
assert 'title: L("Stop Terminus")' in settings
assert "(model.isTerminusStopped && !kernelSessionActive)" in settings
assert "model.stopTerminus()" in settings
assert 'pendingTerminusIntent == .stop ? L("Stop Terminus?")' in settings
# The access-check subpage and manual gate are untouched.
assert "AccessCheckView()" in settings
assert "model.beginManualAccessSession()" in settings

print("stop terminus checks passed")
