// Kernel.m - the kernel side of Samae's native hook runtime.
//
// This used to carry JinSB's own copy of Terminus. Samae already has the
// newer Terminus engine, so this file is now only an adapter: it opens
// Samae's engine, exposes the small read/write surface Inject.m needs, and
// closes the session again after the hook has run. The hook channel itself
// lives in SpringBoard and does not need kernel access once it is installed.
#import "SamaeNativeKernel.h"
#import "SamaeTerminusBridge.h"
#import "SamaeTerminusTweaks.h"
#import "krw.h"
#import "krw_private.h"
#import "krw_util.h"
#import "kutils.h"
#import "terminus_sbx.h"
#import "xpaci.h"
#import <UIKit/UIKit.h>
#include <unistd.h>

extern void app_log(const char *line);
static void L(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    app_log(line.UTF8String);
}

static KRWInfo gInfo;
static uint64_t gProc, gTask;
static int gSocket;
static double gStarted;

// The models a session loads with an ANE statistics mask leave patched copies
// in aned's storage after unload. Ask the ANE client to remove them once the
// session is closed; the engine remembers the client and models for this.
extern NSUInteger KRWExtPurgeLoadedModels(void);
static void purge_models(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("samae.native.purge", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_UTILITY, 0)); });
    dispatch_async(q, ^{
        double t0 = CFAbsoluteTimeGetCurrent();
        NSUInteger n = KRWExtPurgeLoadedModels();
        L(@"[K] %lu model copies of the session removed in %.1f s", (unsigned long)n, CFAbsoluteTimeGetCurrent() - t0);
    });
}

// Some of Inject.m's pointers come from fields that still carry a signature.
// Use Samae's pointer decoder rather than a bare XPAC instruction: the newer
// engine also handles MTE-tagged, wide-VA pointers.
uint64_t fc_strip(uint64_t pointer) {
    return kutils_decode_kernel_ptr(pointer);
}

int fc_kernel_39bit(void) {
    uint64_t base = kptr_untag_for_range_check(gInfo.kernelBase);
    return (base >> 40) == 0xffffff;
}

static int addr_ok(uint64_t address) {
    uint64_t value = kptr_untag_for_range_check(address);
    if (!KRWIsCanonicalKernelAddress(value)) return 0;
    if (fc_kernel_39bit()) {
        uint64_t base = kptr_untag_for_range_check(gInfo.kernelBase);
        if (value >= base - 0x4000000ULL && value < base + 0x10000000ULL) return 1;
        if (gProc) {
            uint64_t heap = kptr_untag_for_range_check(gProc);
            return (value > heap ? value - heap : heap - value) < (96ULL << 30);
        }
        return 0;
    }
    return 1;
}

int fc_kread(uint64_t address, void *out, uint32_t size) {
    if (!out) return -1;
    if (size == 0) return 0;
    if (!addr_ok(address) || !addr_ok(address + (uint64_t)size - 1)) {
        static int said;
        if (said++ < 4)
            L(@"[K] read of 0x%llx refused: not an address of kernel memory", address);
        return -1;
    }
    return krw_kreadbuf(address, out, size) == KRWStatusOK ? 0 : -1;
}

static int kptr(uint64_t pointer) {
    return KRWIsCanonicalKernelAddress(kptr_untag_for_range_check(pointer));
}

int fc_kwrite64(const char *what, uint64_t address, uint64_t value, int live) {
    uint64_t old = 0, now = 0;
    if ((address & 7) || fc_kread(address, &old, 8)) {
        L(@"[K] %s: cannot read 0x%llx", what, address);
        return -1;
    }
    if (old == value) return 0;
    for (int attempt = 0; attempt < 3; attempt++) {
        int status;
        if (gSocket) {
            status = krw_kwritebuf(address, &value, sizeof(value));
        } else if (!value) {
            status = krw_kwrite64_exact(address, value);
        } else if (value > old) {
            status = krw_kmax64(address, value);
        } else {
            status = krw_kwrite64_exact(address, value);
        }
        if (status != KRWStatusOK) {
            L(@"[K] %s: store at 0x%llx failed: %@", what, address, krw_last_error());
            return -1;
        }
        if (live) return 0;
        // A store can become visible a little after the call returns.
        for (int i = 0; i < 40; i++) {
            if (fc_kread(address, &now, 8)) return -1;
            if (now == value) return 0;
            usleep(5000);
        }
        L(@"[K] %s: 0x%llx reads 0x%llx, wanted 0x%llx (was 0x%llx), attempt %d",
          what, address, now, value, old, attempt);
        old = now;
    }
    return -1;
}

uint64_t fc_proc(void) { return gProc; }
uint64_t fc_task(void) { return gTask; }

int kernel_run(void (*hook)(void)) {
    if (!hook) return -1;
    static NSRecursiveLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSRecursiveLock new]; lock.name = @"Samae.NativeKernel"; });
    [lock lock];

    int rc = -1;
    BOOL sessionStarted = NO;
    BOOL bulkOpened = NO;
    UIApplication *application = UIApplication.sharedApplication;
    __block UIBackgroundTaskIdentifier backgroundTask = UIBackgroundTaskInvalid;
    backgroundTask = [application beginBackgroundTaskWithName:@"Samae native kernel session" expirationHandler:^{
        L(@"[K] background time is over while the kernel session is open");
        [application endBackgroundTask:backgroundTask];
        backgroundTask = UIBackgroundTaskInvalid;
    }];
    gStarted = CFAbsoluteTimeGetCurrent();

    do {
        // Samae's Terminus entry point. It is already the one that records
        // the active backend mode, opens the ANE/socket carrier and chooses
        // the exact target profile for this device.
        if (!terminus_warm_kernel_backend()) {
            L(@"[K] RESULT: Terminus kernel read/write could not start");
            break;
        }
        sessionStarted = YES;

        NSString *sandboxError = nil;
        if (!terminus_sbx_escape(&sandboxError)) {
            L(@"[K] RESULT: no root sandbox extensions (%@)", sandboxError ?: @"unknown error");
            break;
        }

        if (!krw_is_ready()) {
            L(@"[K] RESULT: Terminus kernel access is not ready (%@)", krw_last_error());
            break;
        }
        gInfo = krw_info();
        gSocket = krw_uses_socket_carrier() ? 1 : 0;
        L(@"[K] %.1f s: kernel read/write ready (slide 0x%llx, %s carrier)",
          CFAbsoluteTimeGetCurrent() - gStarted, gInfo.kernelSlide, gSocket ? "socket" : "ANE");

        // The ANE carrier is faster with an open bulk read session. The
        // socket carrier reads directly and does not need one. Never touch a
        // session the engine already owns.
        if (!gSocket && !krw_kread_bulk_session_active()) {
            if (krw_kread_bulk_session_begin() != KRWStatusOK) {
                L(@"[K] RESULT: fast kernel reads are not available (%@)", krw_last_error());
                break;
            }
            bulkOpened = YES;
        }

        gProc = proc_self();
        gTask = task_self();
        if (!gProc || !gTask || !kptr(gProc) || !kptr(gTask)) {
            L(@"[K] RESULT: own proc / task not found (proc 0x%llx task 0x%llx)", gProc, gTask);
            gProc = gTask = 0;
            break;
        }
        L(@"[K] %.1f s: proc 0x%llx task 0x%llx",
          CFAbsoluteTimeGetCurrent() - gStarted, gProc, gTask);

        hook();
        rc = 0;
    } while (0);

    if (bulkOpened) {
        int status = krw_kread_bulk_session_end();
        if (status != KRWStatusOK) L(@"[K] bulk read session close failed: %@", krw_last_error());
    }
    if (sessionStarted) {
        // Match JinSB's original flow: the native hook channel is installed,
        // but the kernel/ANE session is not left open for the rest of the run.
        // Samae's full cleanup restores the Terminus socket queue and mode.
        SamaeTerminusReleaseKernelSession();
        L(@"[K] %.1f s: kernel session closed", CFAbsoluteTimeGetCurrent() - gStarted);
    }
    purge_models();
    if (backgroundTask != UIBackgroundTaskInvalid) {
        [application endBackgroundTask:backgroundTask];
        backgroundTask = UIBackgroundTaskInvalid;
    }
    [lock unlock];
    return rc;
}

static void selftest_hook(void) {
    static uint8_t a[0x400], b[0x400];
    double t0 = CFAbsoluteTimeGetCurrent();
    int bad = fc_kread(gTask & ~0xfull, a, sizeof a) || fc_kread(gTask & ~0xfull, b, sizeof b);
    uint64_t back = 0;
    if (!bad) memcpy(&back, a + 0, 8);
    L(@"[K] self test: 2 x 0x400 bytes of the own task in %.0f ms (%d qwords differ between the two reads)",
      (CFAbsoluteTimeGetCurrent() - t0) * 1e3,
      ({ int d = 0; for (int i = 0; i < 0x400; i += 8) d += memcmp(a + i, b + i, 8) != 0; d; }));
    L(@"[K] RESULT: kernel self test %s (task - proc = 0x%llx)", bad ? "FAILED" : "passed", gTask - gProc);
}

int kernel_selftest(void) { return kernel_run(selftest_hook); }
