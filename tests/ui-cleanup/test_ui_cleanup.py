#!/usr/bin/env python3
"""Tools/Settings cleanup: one Fonts hub, one SpringBoard hub, merged icon tools."""
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "Sources"
ok = True


def check(condition, message):
    global ok
    print(("ok   " if condition else "FAIL "), message)
    ok = ok and condition


def text(path):
    return pathlib.Path(path).read_text(errors="ignore")


tools_view = text(SRC / "App/ToolsView.swift")
fonts = text(SRC / "App/FontsHubView.swift")
icon_tool = text(SRC / "App/IconThemeTool.swift")
themes = text(SRC / "App/ThemesView.swift")

start = tools_view.index("private var groups: [ToolGroup]")
end = tools_view.index("private func matches", start)
catalog = tools_view[start:end]
group_titles = re.findall(r'ToolGroup\(title: "([^"]+)"', catalog)
check(group_titles == [
    "Display & Interface", "Home Screen", "System Tweaks", "Software Updates",
    "Maintenance", "Utilities", "Native Tweaks", "App Tweaks",
], "Tools groups are ordered consistently")
check("FontsHubView()" in catalog,
      "Tools links to the Fonts hub")
removed = [
    "SamaeFontStoreView()", "SamaeFontPacksTool()", "SamaeTerminusSystemFontTool()",
    "SamaeTerminusLockScreenClockTool()", "SamaeTerminusKeyboardSkinTool()",
    "SnowBoardThemeTool()", "SamaeTerminusAppIconTool()",
    "SamaeTerminusSpringBoardTweakTool(", "SamaeTerminusRemoteTweaksTool()",
    "SamaeTerminusExtrasTool()", "SamaeDaemonManagerTool()", "SamaeTerminusCylinderTool()",
    "SamaeTerminusOneShotTool()", "SamaeTerminusDeviceTweaksTool()",
    "SamaeTerminusLiveTweaksTool()",
]
check(all(item not in catalog for item in removed),
      "Tools no longer duplicates font, icon, SnowBoard or SpringBoard child tools")
check(catalog.count('title: L("Fonts")') == 1
      and catalog.count('title: L("SpringBoard Tweaks")') == 1
      and "if model.isTerminusUser" in catalog,
      "Fonts is one row and SpringBoard appears only while Terminus access is active")

check("title: L(\"Fonts\")" in fonts
      and all(destination in fonts for destination in [
          "SamaeFontStoreView()", "SamaeTerminusSystemFontTool()", "SamaeFontPacksTool()",
          "SamaeTerminusLockScreenClockTool()", "SamaeTerminusKeyboardSkinTool()",
      ])
      and all(section in fonts for section in ["Font Store", "System Fonts", "Keyboard"]),
      "the Fonts hub contains every font, clock-font and keyboard-font surface")


check("SnowBoardThemeTool()" in icon_tool and "SamaeTerminusAppIconTool()" in icon_tool
      and "Icon Themes" in icon_tool
      and "App icons, SnowBoard themes, real icons and Home Screen presets" in themes,
      "SnowBoard Lite and Real App Icon are merged under Icon Themes")
check("Font Store" not in catalog and "SnowBoard Lite" not in catalog
      and "Real App Icon" not in catalog and "Keyboard Skin" not in catalog,
      "the removed duplicate labels no longer appear as top-level Tools rows")

raise SystemExit(0 if ok else 1)
