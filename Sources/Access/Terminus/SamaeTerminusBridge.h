#ifndef SAMAETERMINUS_BRIDGE_H
#define SAMAETERMINUS_BRIDGE_H

#include <stdbool.h>
#import <Foundation/Foundation.h>

// iOS 27.0 - 27.2.1 path: Terminus (ANE kernel read/write, kernel
// patchfinder) instead of the legacy exploit.
//
// The bridge is adapted from FilzaJailed27's Terminus integration. It keeps
// the cached sandbox tokens private (Application Support) instead of putting
// them in the user-visible Documents directory. Status and the crash-attempt
// counter remain in Documents for diagnostics/recovery.

// True on builds 24Axxx / 24Bxxx (27.0 through 27.2.1). 27.3 fixed both the
// ANE parser bug and the KASLR disclosure.
bool terminus_os_supported(void);

// True when the running machine/build has an imported manifest profile with a
// supported ANE plan but is not on the default safety allowlist. The user can
// opt in from Settings after seeing the restart warning.
bool terminus_experimental_available(void);
bool terminus_experimental_enabled(void);
void terminus_set_experimental_enabled(bool enabled);
NSString *terminus_experimental_identifier(void);

// True on A18, A18 Pro and M4 devices. Terminus treats these as requiring an
// explicitly user-started fresh chain because a run can restart the iPhone.
bool terminus_requires_manual_start(void);

// Consume the sandbox tokens cached by an earlier run in this boot. Returns
// true when the process can now write outside its container. Cheap: no
// kernel work at all.
bool terminus_consume_cached_tokens(void);

// Re-issue/cache export tokens when root access is already live but the
// cache is missing. Never starts the kernel chain.
bool terminus_sbx_ensure_token_cache(void);
NSDictionary<NSString *, NSString *> *terminus_sbx_export_tokens(void);
NSString * _Nullable terminus_sbx_token_cache_error(void);

// Full run: kernel read/write, read-write sandbox extension tokens for "/"
// and the data volume, consume them, cache them for the rest of the boot.
// Returns 0 on success.
//
// Only file access is provided on this path. The kernel-write helpers used
// on older systems (apfs_own, sandbox_elevate_to_root) stay off: Terminus'
// non-zero store is not safe on MTE-tagged heap objects.
int terminus_sandbox_escape(void);

// Clear the unfinished-run safeguard so an explicit retry can start Terminus.
void terminus_reset_unfinished_attempts(void);

// Start (or reuse) the full Terminus kernel/ANE backend for tweaks. Safe to
// call from any thread; serialized with the same helper the Terminus tools
// use. This is a background warm-up, not required just to consume tokens.
bool terminus_warm_kernel_backend(void);

// Root paths (typically "/" and "/private/var") whose tokens were consumed by
// the most recent successful cached/full run. Empty before a successful run.
NSArray<NSString *> *terminus_consumed_paths(void);

// Last bridge status line ("OK: ...", "krw_init failed ...", "disabled: ...").
// Empty before a run.
NSString *terminus_last_status(void);

#endif
