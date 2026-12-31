#!/usr/bin/env python3
"""Samae 3.9.1: every Tools row has a unique identity and no section repeats a tool."""
import pathlib
import re
from collections import Counter, defaultdict

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "Sources"
ok = True


def check(condition, message):
    global ok
    print(("ok   " if condition else "FAIL "), message)
    ok = ok and condition


def text(path):
    return pathlib.Path(path).read_text(errors="ignore")


tools_swift = text(SRC / "App/ToolsView.swift")
about_swift = text(SRC / "App/AboutView.swift")
settings_swift = text(SRC / "App/SettingsView.swift")

# The row identity must not be the icon alone: Real App Icon and 3 App Bypass
# both use app.badge.checkmark. SwiftUI reuses one row when two ids match.
check('var id: String { "\\(icon)|\\(title)|\\(detail)" }' in tools_swift
      and "var id: String { icon }" not in tools_swift,
      "Tools rows use icon, title and detail as their SwiftUI identity")

start = tools_swift.index("private var groups: [ToolGroup]")
end = tools_swift.index("private func matches", start)
catalog = tools_swift[start:end]

group_starts = [(m.start(), m.group(1))
                for m in re.finditer(r'ToolGroup\(title: "([^"]+)"', catalog)]
group_titles = [title for _, title in group_starts]
check(len(group_titles) == 10 and len(set(group_titles)) == len(group_titles),
      "the Tools catalog has 10 differently named sections")

tool_pattern = re.compile(
    r'ToolDef\(icon: "([^"]+)",.*?title: L\("([^"]+)"\),\s*'
    r'detail: L\("([^"]+)"\)', re.S)
tools = []
for match in tool_pattern.finditer(catalog):
    before = [title for pos, title in group_starts if pos < match.start()]
    group = before[-1] if before else "?"
    tools.append((group, match.group(2), match.group(1), match.group(3)))

check(len(tools) == catalog.count("ToolDef(icon:"),
      "all ToolDef entries were readable by the audit")
check(len(tools) == 39, "the Tools catalog has 39 entries")

by_group = defaultdict(list)
for group, title, icon, detail in tools:
    by_group[group].append((title, icon, detail))

check(set(by_group) == set(group_titles) - {"Utilities"},
      "every section except the dynamic Utilities section has tools")
check(all(title for _, title, _, _ in tools),
      "every tool has a non-empty visible title")

for group, items in by_group.items():
    titles = [t for t, _, _ in items]
    ids = [f"{icon}|{title}|{detail}" for title, icon, detail in items]
    check(len(titles) == len(set(titles))
          and len(ids) == len(set(ids)),
          f"{group}: all rows have unique titles and identities")

all_titles = [title for _, title, _, _ in tools]
check(len(all_titles) == len(set(all_titles)),
      "no tool title appears twice anywhere in Tools")

app_tweaks = by_group["App Tweaks"]
expected = ["App Decrypt", "Real App Icon", "Keyboard Skin", "3 App Bypass",
            "Font Overwrite", "Lock Screen Clock Font", "SnowBoard Lite"]
check([t for t, _, _ in app_tweaks] == expected,
      "App Tweaks lists every tool once, in order")
check(sum(1 for t, _, _ in app_tweaks if t == "Real App Icon") == 1
      and sum(1 for t, _, _ in app_tweaks if t == "3 App Bypass") == 1,
      "Real App Icon and 3 App Bypass each appear exactly once")
check(sum(1 for _, icon, _ in app_tweaks if icon == "app.badge.checkmark") == 2,
      "the two rows that share a symbol now have distinct identities")
check(len({f"{icon}|{title}|{detail}" for title, icon, detail in app_tweaks}) == 7,
      "all seven App Tweaks rows have distinct IDs despite the shared symbol")

# The app's in-app Credits & Licenses view is intentionally removed; project
# license and attribution files remain in the repository.
check("struct CreditsView" not in about_swift
      and "CreditsView" not in settings_swift
      and "Credits & Licenses" not in settings_swift,
      "the in-app Credits & Licenses view and Settings entry are removed")
check("struct DiagnosticsView" in about_swift and "DiagnosticsView()" in settings_swift,
      "Diagnostics remains available from Settings")
check('LabeledContent(L("Version"), value: "\\(Brand.version) (\\(Brand.build))")' in settings_swift,
      "Settings retains the app version and build number")

raise SystemExit(0 if ok else 1)
