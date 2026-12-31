#!/usr/bin/env python3
"""The status-bar live helper must return a valid NSError after its call.

The 3.8.0 crash was a use-after-free: a local @autoreleasepool drained the
NSError before the Swift caller read it. This test compiles the helper for
macOS, where SystemStatus is unavailable, and exercises that exact error path.
"""
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import textwrap

ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPER = ROOT / "Sources" / "Core" / "SamaeStatusBarLive.m"
INCLUDE = ROOT / "Sources" / "Core"
ok = True


def check(condition, message):
    global ok
    print(("ok   " if condition else "FAIL "), message)
    ok = ok and condition


helper_text = HELPER.read_text(errors="ignore")
check("BOOL SamaeStatusBarPublishLiveArchive(NSString *archivePath, NSError **error) {\n"
      "    @autoreleasepool" not in helper_text,
      "the live helper has no local autorelease pool around its NSError out-parameter")
check("SamaeStatusBarHasPublisherEntitlement" in helper_text,
      "the live helper checks the publisher entitlement before setData")
check("com.apple.systemstatus.publisher.domains" in helper_text
      and "com.apple.systemstatus.domains" in helper_text
      and "com.apple.UIKit.status-bar-override-allow" in helper_text,
      "the entitlement preflight checks all required permissions")

changelog = (ROOT / "CHANGELOG.md").read_text(errors="ignore")
versions = json.loads(
    (ROOT / "Sources" / "Resources" / "changelog.json").read_text())["versions"]
check("## 3.8.1 (" in changelog,
      "CHANGELOG has the 3.8.1 crash-fix entry")
check(any(v.get("version") == "3.8.1" and "Reset status bar" in v.get("notes", "")
          for v in versions),
      "in-app release history describes the 3.8.1 reset/restore crash fix")

source = textwrap.dedent("""
    #import <Foundation/Foundation.h>
    #import "SamaeStatusBarLive.h"
    #include <stdio.h>

    int main(void) { @autoreleasepool {
        NSError *error = nil;
        BOOL live = SamaeStatusBarPublishLiveArchive(nil, &error);
        if (live || error == nil || error.localizedDescription.length == 0) {
            puts("live helper did not return its expected error");
            return 1;
        }
        printf("live helper failed safely: %s\\n",
               error.localizedDescription.UTF8String);
        return 0;
    } }
""")

if sys.platform != "darwin" or shutil.which("clang") is None:
    print("SKIP: Objective-C Foundation runtime test requires macOS and clang")
    raise SystemExit(0 if ok else 1)

with tempfile.TemporaryDirectory(prefix="samae-status-live-") as directory:
    directory = pathlib.Path(directory)
    main = directory / "main.m"
    binary = directory / "status-live-test"
    main.write_text(source)
    build = subprocess.run([
        "clang", "-fobjc-arc", "-framework", "Foundation",
        "-I", str(INCLUDE), str(HELPER), str(main), "-o", str(binary),
    ], capture_output=True, text=True)
    check(build.returncode == 0,
          "the live helper compiles for the macOS error-path test")
    if build.returncode != 0:
        print(build.stderr[-2000:])
    else:
        result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=15)
        output = result.stdout + result.stderr
        check(result.returncode == 0,
              "the helper returns its error without an NSError use-after-free")
        check("live helper failed safely" in output,
              "the caller can read the returned NSError after the helper returns")

raise SystemExit(0 if ok else 1)
