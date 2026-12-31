#!/usr/bin/env python3
"""Samae issue 70: Chinese Font Overwrite must ship and validate its PingFang name table."""
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "Sources"
RESOURCE = SRC / "Resources/PingFangUI-names.json"
PORTER = SRC / "Core/SamaeTerminusFontPorter.swift"
TOOL = SRC / "Access/Terminus/UI/SamaeTerminusSystemFontTool.swift"
ok = True


def check(condition, message):
    global ok
    print(("ok   " if condition else "FAIL "), message)
    ok = ok and condition


def text(path):
    return pathlib.Path(path).read_text(errors="ignore")


# ---------------------------------------------------------------------------
# The resource itself.
# ---------------------------------------------------------------------------
check(RESOURCE.is_file(), "Sources/Resources/PingFangUI-names.json is checked in")
if RESOURCE.is_file():
    raw = RESOURCE.read_bytes()
    names = json.loads(raw)
    fields = {"nameID", "platformID", "platEncID", "langID", "value"}
    valid_sets = all(
        isinstance(record_set, list) and record_set
        and all(isinstance(record, dict) and fields <= record.keys()
                and isinstance(record["value"], str) for record in record_set)
        for record_set in names
    )
    check(len(names) == 232 and valid_sets,
          "the resource has 232 complete face name sets")
    postscript = [r["value"] for record_set in names for r in record_set if r["nameID"] == 6]
    check(len(set(postscript)) == 232,
          "each face has a unique PostScript name")
    required = {
        ".PingFangUITextSC-Regular", ".PingFangUITextSC-Heavy",
        ".PingFangUITextTC-Regular", ".PingFangUITextHK-Regular",
        ".PingFangUIDisplaySC-Regular", ".PingFangUIWatchDisplayMO-Medium",
        "PingFangSC-Regular", ".PingFangWatchMO-Heavy",
    }
    check(required <= set(postscript),
          "the names cover the Text, Display and Watch faces the converter creates")
    check(len(raw) > 500_000,
          "the full name table, not a stub, is bundled")

# ---------------------------------------------------------------------------
# The loader and the specific user-facing error.
# ---------------------------------------------------------------------------
porter = text(PORTER)
tool = text(TOOL)
check("Bundle.main.url(forResource: \"PingFangUI-names\", withExtension: \"json\")" in porter,
      "the loader resolves PingFangUI-names.json from the app bundle")
check("enum PingFangNameResourceError" in porter
      and "case missing, unreadable, invalid" in porter
      and "PingFangUI-names.json is missing from the app bundle. Reinstall this build." in porter
      and "PingFangUI-names.json could not be read. Reinstall this build." in porter
      and "PingFangUI-names.json is empty or invalid. Reinstall this build." in porter,
      "missing, unreadable and invalid names resources have specific error messages")
check("static func loadPingFangNameSetsThrowing" in porter
      and "throw PingFangNameResourceError.missing" in porter
      and "throw PingFangNameResourceError.unreadable" in porter
      and "throw PingFangNameResourceError.invalid" in porter
      and "static func pingFangNamesError() -> String?" in porter,
      "the throwing loader distinguishes the failure modes")
check("if let namesError = SamaeTerminusFontPorter.pingFangNamesError()" in tool
      and tool.index("pingFangNamesError()") < tool.index("pingFangCollection("),
      "Chinese preparation checks the resource and reports its error before conversion")
check('return L("PingFangUI-names.json is missing from the app bundle. Reinstall this build.")' in porter,
      "the missing-resource message names the file and the remedy")

# ---------------------------------------------------------------------------
# The build must verify the archived app, not only the source tree.
# ---------------------------------------------------------------------------
build = text(ROOT / "scripts/build-ipa.sh")
check("PingFangUI-names.json" in build
      and "zipfile.ZipFile" in build
      and "IPA resource check failed" in build
      and "len(names) != 232" in build
      and "unique PostScript names" in build,
      "the IPA builder reads and validates PingFangUI-names.json from the finished archive")
check("PingFangUI-names.json" in text(ROOT / ".github/workflows/build.yml")
      or "./scripts/build-ipa.sh" in text(ROOT / ".github/workflows/build.yml"),
      "CI runs the IPA builder that performs the archive check")
check("PingFangUI-names.json" in text(ROOT / "README.md")
      and "PingFangUI_TTCMaker" in text(ROOT / "README.md")
      and "PingFangUI-names.json" in text(ROOT / "THIRD_PARTY_NOTICES.md"),
      "the bundled name fixture is credited in the README and third-party notices")

raise SystemExit(0 if ok else 1)
