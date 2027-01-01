#!/usr/bin/env python3
"""Terminus store-visibility calibration ported from JinSB.

The fixed ANE/socket waits are safe but expensive. The calibration may shorten
them only after three probes prove the measured bound; every incomplete or
inconclusive path must keep the original waits.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
KRW = ROOT / "Sources/Access/Terminus/Engine/sources/krw"
STORE_TIMING = ROOT / "Sources/Access/Terminus/Engine/sources/KRW"
ok = True


def check(condition, message):
    global ok
    print(("ok   " if condition else "FAIL "), message)
    ok = ok and condition


def text(path):
    return pathlib.Path(path).read_text(errors="ignore")


header = text(STORE_TIMING / "SamaeTerminusStoreTiming.h")
impl = text(STORE_TIMING / "SamaeTerminusStoreTiming.m")
bulk = text(KRW / "krw_bulk.m")
ane = text(KRW / "krw_ane_write.m")
socket = text(KRW / "krw_socket.m")
transport = text(KRW / "transport.m")
provenance = text(ROOT / "Sources/Access/Terminus/Engine/PROVENANCE.txt")
notices = text(ROOT / "THIRD_PARTY_NOTICES.md")
readme = text(ROOT / "README.md")

# The module and its contract.
check("SamaeTerminusStoreTimingCalibrate" in header
      and "SamaeTerminusStoreTimingSettleAsyncStores" in header
      and "SamaeTerminusStoreTimingUnloadDelayNS" in header,
      "the timing module exports calibration, settle and unload-delay APIs")
check("--no-store-calibration" in impl,
      "calibration has an explicit disable path")
check("const unsigned trials = 3;" in impl
      and "completed != trials" in impl
      and "gStoresCalibrated = YES;" in impl,
      "timing is trusted only after all three probes complete")
check("gStoresCalibrated = YES" in impl
      and impl.index("completed != trials") < impl.index("gStoresCalibrated = YES"),
      "an incomplete calibration cannot mark the timing known")
check("keeping fixed waits" in impl,
      "an inconclusive probe keeps the original waits")
check("measured < wait" in impl and "measured < fallback" in impl
      and "return fallback" in impl and "return 0" in impl,
      "both calibrated waits are capped and fall back to their original values")
check("releaseObservedLoadResult" in impl,
      "calibration releases its observed model load results")

# The probe is made on the frozen acknowledgement cache, then the existing
# setup continues unchanged.
check('#import "SamaeTerminusStoreTiming.h"' in bulk
      and "SamaeTerminusStoreTimingCalibrate(self, _target.bulkReadAckFlavor" in bulk
      and "ackOriginalData, ackFrozen" in bulk,
      "the bulk session calibrates from its frozen acknowledgement record")
check(bulk.index("ackFrozen = freezeAckCurrent")
      < bulk.index("SamaeTerminusStoreTimingCalibrate(")
      < bulk.index("_bulk.ackPointerUncertain = YES;"),
      "calibration runs after the freeze and before the pointer redirect")

for name, source in [("bulk", bulk), ("ANE write", ane), ("socket", socket)]:
    check("usleep(1200 * 1000)" not in source,
          name + " no longer hardcodes the 1.2 s store wait")
check("SamaeTerminusStoreTimingSettleAsyncStores(1200);" in bulk
      and "SamaeTerminusStoreTimingSettleAsyncStores(1200);" in ane
      and "SamaeTerminusStoreTimingSettleAsyncStores(1200);" in socket,
      "every former 1.2 s wait now asks the calibrated timing state")

# The socket tail must be visible before the kernel's send consumes it.
call = "SamaeTerminusStoreTimingSettleAsyncStores(1200);"
send = "send(fds[0], installQueue"
check(call in socket
      and socket.index("write64MaxAtAddress:socketAddress + 0x90")
          < socket.index(call)
          < socket.index(send),
      "the socket receive-tail wait runs before the queue-install send")

# The one-shot unload scheduling keeps its original fallback and asks for a
# calibrated shorter delay only after measurement.
check("SamaeTerminusStoreTimingUnloadDelayNS(KRWUnloadDelayNS)" in transport
      and "#import \"SamaeTerminusStoreTiming.h\"" in transport,
      "transport uses the calibrated unload delay with its 1.5 s fallback")
check("KRWUnloadDelayNS = 1500 * NSEC_PER_MSEC" in transport,
      "the original 1.5 s unload delay remains the fallback")

# Attribution is part of the GPL-3.0 port.
check("34306/jinsb" in provenance and "krw_ext" in provenance
      and "GPL-3.0" in provenance,
      "provenance records the JinSB GPL-3.0 extension")
check("JinSB Terminus extensions" in notices
      and "SamaeTerminusStoreTiming" in notices
      and "34306/jinsb" in notices,
      "third-party notices credit the JinSB timing extension")
check("34306 — jinsb" in readme,
      "README credits JinSB")

raise SystemExit(0 if ok else 1)
