#!/usr/bin/env python3
"""Cyanide-terminus Beta 12 fixes (official Samae 3.9.10), adapted: engine
and tweak implementations match upstream; the wrapper/UI wiring follows this
fork's split One-Shot / Home Screen options pages. No JinSB native runtime,
no hotd0g, no dynamic device admission, no new top-level tools."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TERM = ROOT / "Sources/Access/Terminus"
KRW = TERM / "Engine/sources/krw"


def text(path):
    return Path(path).read_text(errors="ignore")


# Engine: H18 guard, 24A5390f one-map carrier, A14 clone fallback.
duo = text(KRW / "duo_milestone.m")
target = text(KRW / "target.m")
assert "static BOOL RCGuardPrepareSnapshot(" in duo
assert duo.count("guardSnapshotReady = RCGuardPrepareSnapshot(") == 2
assert 'strcmp(osBuild, "24A5390f") == 0' in target
assert "configured.zeroMapCount = 1;" in target
assert "A14 legacy on 24B119 / 24B156" in target

# Engine: bounded Duo waits, stalled state, worker listener/abort/log sink.
assert "kRCDuoGeneralStartTimeoutSeconds = 90" in duo
assert "kRCDuoGeneralStopTimeoutSeconds = 20" in duo
assert "krw_duo_general_session_start_stalled" in duo
assert "krw_duo_general_session_start_stalled" in text(KRW / "duo_milestone.h")
stop_body = duo[duo.index("void krw_duo_general_session_stop"):
                duo.index("BOOL krw_duo_general_session_active")]
assert "pthread_join" not in stop_body
worker = text(KRW / "duo_worker_io.m")
assert "kRCDuoWorkerListenerMaxRetries = 5" in worker
assert "SO_REUSEADDR" in worker
assert "RCDuoWorkerIOAbort" in worker
assert "RCDuoWorkerIOAbort" in text(KRW / "duo_worker_io.h")
selftest = text(TERM / "Kernel/terminus_duo_selftest.m")
assert "TerminusDuoWorkerLogSink" in selftest
assert "krw_duo_general_session_start_stalled()" in selftest

# Engine: batched live resolver, sparse kstackptr proof, widened slide scan.
rc = text(KRW / "rc_layout.m")
assert "static BOOL RCSnapPointer(" in rc
assert "uint8_t threadBuf[0x600]" in rc and "uint8_t troBuf[0x30]" in rc
assert "static BOOL RCResolveKstackPtrOffset(" in rc
assert "fileOffsetsReady" not in rc and "proc_p_textvp" not in rc

# No dynamic admission / new profiles / JinSB / hotd0g brought back.
backend = text(TERM / "Kernel/terminus_backend.m")
for forbidden in ("TerminusDynamicFileToolsOnly",
                  "terminus_backend_force_dynamic_offsets",
                  "CyanideTerminusForceDynamicOffsets"):
    assert forbidden not in backend, forbidden
assert not (KRW / "kernel_identity.h").exists()
assert not (ROOT / "Sources/Access/SamaeNative").exists()
assert "hotd0g" not in text(ROOT / "Sources/App/AppModel.swift")

# Tweak fixes.
locked = text(TERM / "Tweaks/SamaeTerminusLockedPreviews.m")
assert "lp_locked_predicate" in locked and "isLocked == YES" in locked
oneshot = text(TERM / "Tweaks/SamaeTerminusOneShotTweaks.m")
assert "ds_fix_dots_without_today_view" in oneshot
assert "SamaeTerminusTweakNoSpotlightReturnInSession" in oneshot
assert "SamaeTerminusTweakColorDockInSession" in oneshot
carplay = text(TERM / "Tweaks/SamaeTerminusCarPlaySiri.m")
assert "cps_keep_running" in carplay and "os_transaction_create" in carplay
circle_h = text(TERM / "Tweaks/SamaeTerminusCircleIcons.h")
for name in ("HOME", "DOCK", "FOLDERS", "LIBRARY"):
    assert f"SAMAETERMINUS_CIRCLE_ICONS_{name}" in circle_h
layout = text(TERM / "Tweaks/SamaeTerminusLayoutExtras.m")
assert "ds_layout26_scale_badges" in layout
backup = text(TERM / "Tweaks/SamaeTerminusIconLayoutBackup.m")
assert "SamaeTerminusIconLayoutBackupRestoreImportedInSession" in backup
assert (TERM / "Tweaks/SamaeTerminusIconLayoutFile.h").exists()

# Wrapper wiring.
tweaks_h = text(TERM / "SamaeTerminusTweaks.h")
tweaks_m = text(TERM / "SamaeTerminusTweaks.m")
for name in ("SamaeTerminusSetIPadDockDistance",
             "SamaeTerminusIconLayoutBackupRestoreImported",
             "SamaeTerminusIconLayoutBackupRead",
             "SamaeTerminusIconLayoutBackupImport"):
    assert name in tweaks_h and name in tweaks_m, name
assert "dockColorEnabled" in tweaks_m and "spotlightDismiss" in tweaks_m
assert "circleIconsPlaces" in tweaks_m
assert "homeBadgeScale, double dockBadgeScale" in tweaks_m

# UI wiring on this fork's pages; no new top-level rows.
home = text(ROOT / "Sources/App/HomeScreenOptionsTool.swift")
for label in ("Use a Dock color", "Don't Return to Spotlight", "Open folders",
              "Export Saved Layout", "Import Icon Layout",
              "Restore Imported Layout", "Badges match icon scale"):
    assert label in home, label
selection = text(TERM / "UI/SamaeTerminusOneShotTool.swift")
assert "circleIconsPlaces" in selection and "spotlightDismiss" in selection
extras = text(TERM / "UI/SamaeTerminusExtrasTool.swift")
assert "Dock distance from bottom" in extras
assert "SamaeTerminusSetIPadDockDistance" in extras
device = text(TERM / "UI/SamaeTerminusDeviceTweaksTool.swift")
assert "stay running after the car disconnects" in device

print("cyanide beta12 checks passed")
