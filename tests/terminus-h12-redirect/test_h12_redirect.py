#!/usr/bin/env python3
"""A13/H12 redirect carrier and device-failure reporting.

iPhone 11 on iOS 27.0.1 (24A446) derives the redirected A13 plane geometry
(reads 237/238, writes 93/94). The native H12 read model is baked for the
legacy planes, so this target must use the generic read graph, the H12 one-map
zero graph and the H12 compiler-clone transport. The max write completes with
a live program, and the exact-write caller procedure moves to plane 163.

These are the carrier choices validated on a physical iPhone 11. The
acknowledgement cache only redirects after the max write actually lands, so a
regression here shows up as the generic "could not start" message.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
KRW = ROOT / "Sources/Access/Terminus/Engine/sources/KRW"
ok = True


def check(condition, message):
    global ok
    print(("ok   " if condition else "FAIL "), message)
    ok = ok and condition


def text(path):
    return pathlib.Path(path).read_text(errors="ignore")


header = text(KRW / "target.h")
target = text(KRW / "target.m")
ane = text(KRW / "krw_ane_write.m")
krw = text(KRW / "krw.m")
bridge = text(ROOT / "Sources/Access/Terminus/SamaeTerminusBridge.m")

# The capability is part of the sealed target plan, not a global workaround.
check("BOOL writeMaxCompletes;" in header,
      "KRWTarget records max-write completion acceptance")

# Isolate the subtype 3 redirect arm so legacy behavior and other subtypes
# cannot satisfy the checks.
start = target.index("} else if (redirectGeometry) {")
# The first redirect arm in the switch is subtype 3.
switch_start = target.index("switch (hwxCPUSubtype) {")
check(switch_start < start, "the redirect arm is inside the subtype switch")
end = target.index("}\n            break;", start)
branch = target[start:end]

check("read = &kReadH12" not in branch,
      "A13 redirect keeps the generic read graph, not the legacy H12 read")
check("read = " not in branch,
      "A13 redirect does not select any other native read carrier")
check("const KRWTemplate *read = &kReadGeneric;" in target,
      "the switch defaults to the generic read graph")
check('zero = &kZeroH12;' in branch,
      "A13 redirect uses the H12 one-map zero graph")
check("configured.zeroMapCount = 1;" in branch,
      "A13 redirect zero carrier has one map")
check('configured.cloneArchitecture = "h12";' in branch,
      "A13 redirect uses the H12 compiler-clone transport")
check("configured.writeMaxCompletes = YES;" in branch,
      "A13 redirect accepts a live max-write completion")
check("readCarrierKind" not in branch and "acceptsCompletedLoad" not in branch,
      "A13 redirect uses the validated generic carrier set")

# The exact-write caller procedure is at plane 163 on the redirected consumer,
# not the default 165. This must be scoped to subtype 3 redirect geometry.
plane_guard = '''if (hwxCPUSubtype == 3 && redirectGeometry) {
        configured.exactCallerProcedureLowPlane = 163;
    }'''
check(plane_guard in target,
      "A13 redirect sets the exact caller procedure plane to 163")
check(target.index("configured.exactCallerProcedureLowPlane =") <
      target.index(plane_guard) < target.index("KRWUseTemplates(&configured"),
      "the plane override applies before the target plan is sealed")

# A max write is complete only when the load returned a live program and no
# load error. The direct precompiled H12 model returns ANE error 53 here.
required_shape = '''const BOOL completedShape = !result.exceptionRaised && result.loaded &&
        result.programHandle != 0 && result.numInputs == 7 &&
        result.numOutputs == 1 && !result.loadError;'''
check(required_shape in ane,
      "max-write completion rejects a load error and requires 7->1 planes")
check("const BOOL a13RedirectCompleted =\n        _target.writeMaxCompletes && completedShape;" in ane,
      "A13 redirect max writes are accepted through writeMaxCompletes")
check(ane.index("const BOOL a13RedirectCompleted") <
      ane.index("expectedFailResult:result op:@\"write64_max\""),
      "a non-completed A13 max write follows the failure classification path")

# The acknowledgement-cache redirect depends on the max write. The H12 clone
# transport is what made the program load succeed on the physical device.
check('_target.cloneArchitecture' in
      text(KRW / "transport.m") or 'target->cloneArchitecture' in
      text(KRW / "transport.m"),
      "the transport honors the selected clone architecture")

# Device-only probes must not ship. S9_STORE_PROOF is a real diagnostic for
# subtype 9 and stays available there; it must not be triggered on A13.
check("MAX_RESULT" not in ane, "no device max-write result probe is in the tree")
check("ACK_PROBE" not in text(KRW / "krw_bulk.m"),
      "no device acknowledgement probe is in the tree")
proof = krw[krw.index("- (BOOL)needsS9StoreProof {"):]
proof = proof[:proof.index("}") + 1]
check("hwxCPUSubtype == 9" in proof and "readPostObjectLinkOffset == 0" in proof
      and "== 3" not in proof,
      "the store proof stays limited to subtype 9 and is not triggered on A13")

# A failed warm-up must report the engine's last error, with the short generic
# hint kept for gates that fail before KRW records an error.
check('#import "../Engine/sources/KRW/krw.h"' in bridge,
      "the bridge imports the dynamic KRW API explicitly")
check("NSString *detail = krw_last_error();" in bridge and
      '? [NSString stringWithFormat:@"Terminus could not start: %@", detail]' in bridge
      and "Terminus could not start. Check the kernelcache, network and device support."
      in bridge,
      "Terminus reports the real backend error and keeps the generic fallback")

# The 24A446 iPhone 11 profile is the exact build used for validation.
import json
profile = json.loads((ROOT / "tools/terminus/device_profiles/iphone12,1-24a446.json").read_text())
check(profile.get("runtime_validated") is True,
      "the iPhone 11 24A446 profile records physical-device validation")
check(str(profile.get("hwx_cpu_subtype")) == "3",
      "the validated profile is the A13 subtype")
templates = profile.get("templates", [])
check("read_template" in templates and "zero_h12_template" in templates
      and "read_h12_template" not in templates,
      "the profile identifies the generic read and H12 zero templates")

# Release notes must say which part is validated, not claim the whole release.
readme = text(ROOT / "README.md")
changelog = text(ROOT / "CHANGELOG.md")
check("iPhone 11" in readme and "24A446" in readme and "Terminus" in readme,
      "README records the iPhone 11 24A446 Terminus validation")
check("compile and static checks only, with no physical device available" not in
      readme[readme.index("## What’s new in 3.9.3"):readme.index("## What’s new in 3.9.2")],
      "3.9.3 no longer claims the whole release is device-unvalidated")

raise SystemExit(0 if ok else 1)
