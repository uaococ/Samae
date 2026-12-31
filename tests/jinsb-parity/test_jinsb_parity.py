#!/usr/bin/env python3
"""JinSB feature audit decisions and the 5 App Dock parity fix.

Samae already has most JinSB features. The GPL-3.0 Terminus store-timing
extension is imported into Samae's Terminus core; the native hook runtime is
compiled into the Samae app on that same single engine. The standalone 5 App Dock action
must use the all-scene dock patch so it reaches the Duo floating Dock.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "Sources"
KRW = SRC / "Access/Terminus/Engine/sources/krw"
ok = True


def check(condition, message):
    global ok
    print(("ok   " if condition else "FAIL "), message)
    ok = ok and condition


def text(path):
    return pathlib.Path(path).read_text(errors="ignore")


customizer = text(SRC / "Access/Terminus/Tweaks/SamaeTerminusSBCustomizer.m")
customizer_h = text(SRC / "Access/Terminus/Tweaks/SamaeTerminusSBCustomizer.h")
tweaks = text(SRC / "Access/Terminus/SamaeTerminusTweaks.m")
doc = text(ROOT / "docs/jinsb-review.md")

# Standalone 5 App Dock now uses the same per-scene floating-dock code as the
# SBCustomizer screen instead of only the classic dockListView.
check("bool SamaeTerminusSBCustomizerSetDockIconsInSession(int dockIcons);" in customizer_h,
      "SBCustomizer exports a dock-only session entry point")
check("bool SamaeTerminusSBCustomizerSetDockIconsInSession(int dockIcons) {" in customizer
      and "patch_dock(iconCtrl, dockIcons)" in customizer,
      "the dock-only entry point uses the all-scene patch_dock helper")
check("SamaeTerminusSBCustomizerSetDockIconsInSession((int)count)" in tweaks
      and "count >= 4 && count <= 7" in tweaks,
      "the 5 App Dock action routes 4-7 icon counts through the floating-dock path")
check("SamaeTerminusSpringBoardSetDockIconCount(proc, (int)count)" in tweaks,
      "counts outside the 4-7 dock range keep the existing generic path")

# Samae keeps its newer Terminus core. JinSB's older/extra KRW fork is not
# vendored; its native hook runtime is compiled into Samae Native Runtime and
# uses Samae's engine.
check(not (KRW / "krw_ext.m").exists()
      and not (KRW / "kpf" / "kpf.c").exists()
      and not (SRC / "Access/Terminus/Inject.m").exists(),
      "JinSB's KRW fork and injection runtime are not copied into Samae")
check("ab98ffe002422df52f26d3480f6e839ac982f51f" in text(KRW.parents[1] / "PROVENANCE.txt"),
      "Samae's documented Terminus provenance remains the core baseline")
check("SamaeTerminusStoreTiming" in text(KRW.parents[1] / "PROVENANCE.txt"),
      "the imported GPL-3.0 store-timing extension has provenance")
check("did not copy the native runtime" in doc and "MilkyWay" in doc and "Atria" in doc
      and "SamaeNativeKernel" in doc and "never active at the same time" in doc,
      "the audit records why the hook runtime was deferred and how it now uses one engine")

raise SystemExit(0 if ok else 1)
