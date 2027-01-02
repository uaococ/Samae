// SPDX-License-Identifier: AGPL-3.0-only
//
//  SamaeTerminusSpringBoardActions.m
//  Samae
//
//  Trimmed from Terminus Terminus/Kernel/pe/rc.m (AGPL-3.0); runs through
//  Terminus's TaskRop RemoteCall session.

#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <pthread.h>
#import <stdint.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#import <sys/mman.h>
#import <objc/runtime.h>

#import "SamaeTerminusSpringBoardActions.h"
#import "SamaeTerminusRemoteCallShim.h"
#import "SamaeTerminusPrivateAPI.h"
#import "SamaeTerminusRemoteObjC.h"

static bool rc_runtime_is_ios16(void) {
    NSString *version = [[UIDevice currentDevice] systemVersion];
    return [version compare:@"16.0" options:NSNumericSearch] != NSOrderedAscending &&
           [version compare:@"17.0" options:NSNumericSearch] == NSOrderedAscending;
}

static bool rc_ios16_require(const char *context, const char *name, uint64_t value) {
    if (value) return true;
    printf("(rc) iOS16: %s missing %s\n", context, name);
    fflush(stdout);
    return false;
}

// MARK: - Additional Terminus Terminus RemoteCall actions

static uint64_t rc_remote_symbol(RemoteCall *proc, const char *name) {
    uint64_t string = remote_NSString(proc, name);
    if (!string) return 0;
    uint64_t utf8Sel = remote_sel(proc, "UTF8String");
    uint64_t cstring = utf8Sel
        ? remote_msg(proc, string, utf8Sel, 0, 0, 0, 0) : 0;
    uint64_t symbol = 0;
    if (cstring) {
        symbol = r_dlsym_call(R_TIMEOUT, "dlsym",
            (uint64_t)(intptr_t)RTLD_DEFAULT, cstring,
            0, 0, 0, 0, 0, 0);
    }
    RemoteArbCall(proc, CFRelease, string);
    return symbol;
}

static void rc_remove_second_ticker(uint64_t aggregator, uint64_t updateSelector) {
    if (!aggregator || !updateSelector) return;
    uint64_t source = r_dlsym_call(R_TIMEOUT, "objc_getAssociatedObject",
        aggregator, updateSelector, 0, 0, 0, 0, 0, 0);
    if (!source) return;
    r_dlsym_call(R_TIMEOUT, "dispatch_source_cancel",
        source, 0, 0, 0, 0, 0, 0, 0);
    r_dlsym_call(R_TIMEOUT, "objc_setAssociatedObject",
        aggregator, updateSelector, 0, 0, 0, 0, 0, 0);
}

// RemoteCall's ABI passes integer x0-x7 arguments, so NSTimer (whose interval
// lives in d0) cannot be called. A GCD source timer uses only integers. Attach
// it to the aggregator under the _updateTimeItems selector so repeated applies
// do not stack timers.
static bool rc_install_second_ticker(RemoteCall *proc, uint64_t aggregator, uint64_t updateSelector) {
    if (!aggregator || !updateSelector) return false;
    uint64_t existing = r_dlsym_call(R_TIMEOUT, "objc_getAssociatedObject",
        aggregator, updateSelector, 0, 0, 0, 0, 0, 0);
    if (existing) return true;

    uint64_t methodSel = remote_sel(proc, "methodForSelector:");
    uint64_t updateIMP = methodSel
        ? remote_msg(proc, aggregator, methodSel, updateSelector, 0, 0, 0) : 0;
    if (!updateIMP) return false;

    uint64_t timerType = rc_remote_symbol(proc, "_dispatch_source_type_timer");
    uint64_t mainQueue = rc_remote_symbol(proc, "_dispatch_main_q");
    if (!timerType || !mainQueue) return false;

    uint64_t source = r_dlsym_call(R_TIMEOUT, "dispatch_source_create",
        timerType, 0, 0, mainQueue, 0, 0, 0, 0);
    if (!source) return false;
    (void)r_dlsym_call(R_TIMEOUT, "dispatch_set_context",
        source, aggregator, 0, 0, 0, 0, 0, 0);
    (void)r_dlsym_call(R_TIMEOUT, "dispatch_source_set_event_handler_f",
        source, updateIMP, 0, 0, 0, 0, 0, 0);
    // DISPATCH_TIME_NOW = 0; one second period; 10 ms leeway.
    (void)r_dlsym_call(R_TIMEOUT, "dispatch_source_set_timer",
        source, 0, 1000000000ULL, 10000000ULL, 0, 0, 0, 0);
    (void)r_dlsym_call(R_TIMEOUT, "dispatch_resume",
        source, 0, 0, 0, 0, 0, 0, 0);
    // OBJC_ASSOCIATION_ASSIGN = 0. The timer's +1 reference is intentionally
    // never released, so it stays alive for SpringBoard's lifetime.
    (void)r_dlsym_call(R_TIMEOUT, "objc_setAssociatedObject",
        aggregator, updateSelector, source, 0, 0, 0, 0, 0);
    return true;
}

bool SamaeTerminusSpringBoardStatusBarTimeFormat(RemoteCall *proc, const char *dateFormat,
                                                 bool liveSeconds) {
    if (!proc || !dateFormat) {
        printf("(rc) RemoteCall not initialized\n");
        return false;
    }

    uint64_t fmtNSStr = remote_NSString(proc, dateFormat);

    uint64_t selSharedApp   = remote_sel(proc, "sharedApplication");
    uint64_t selAggregator  = remote_sel(proc, "statusBarStateAggregator");
    uint64_t selValueForKey = remote_sel(proc, "valueForKey:");
    uint64_t selSetDateFmt  = remote_sel(proc, "setDateFormat:");
    uint64_t selUpdateTime  = remote_sel(proc, "_updateTimeItems");

    uint64_t uiAppCls = remote_getClass(proc, "UIApplication");
    uint64_t app = remote_msg(proc, uiAppCls, selSharedApp, 0, 0, 0, 0);
    printf("(rc) app = 0x%llx\n", app);

    uint64_t agg = remote_msg(proc, app, selAggregator, 0, 0, 0, 0);
    printf("(rc) aggregator = 0x%llx\n", agg);

    if (agg) {
        uint64_t keyStr = remote_NSString(proc, "_timeItemDateFormatter");
        uint64_t fmtr = remote_msg(proc, agg, selValueForKey, keyStr, 0, 0, 0);
        RemoteArbCall(proc, CFRelease, keyStr);
        printf("(rc) _timeItemDateFormatter = 0x%llx\n", fmtr);

        if (fmtr) {
            remote_msg(proc, fmtr, selSetDateFmt, fmtNSStr, 0, 0, 0);
            printf("(rc) Set format: HH:mm\n");
        }

        uint64_t key2Str = remote_NSString(proc, "_shortTimeItemDateFormatter");
        uint64_t fmtr2 = remote_msg(proc, agg, selValueForKey, key2Str, 0, 0, 0);
        RemoteArbCall(proc, CFRelease, key2Str);
        if (fmtr2) {
            remote_msg(proc, fmtr2, selSetDateFmt, fmtNSStr, 0, 0, 0);
            printf("(rc) Also patched _shortTimeItemDateFormatter\n");
        }

        uint64_t selPerform = remote_sel(proc, "performSelectorOnMainThread:withObject:waitUntilDone:");
        remote_msg(proc, agg, selPerform, selUpdateTime, 0 /*nil*/, 0 /*NO*/, 0);

        bool hasSeconds = strchr(dateFormat, 's') != NULL ||
                          strchr(dateFormat, 'S') != NULL;
        if (liveSeconds && hasSeconds) {
            if (!rc_install_second_ticker(proc, agg, selUpdateTime)) {
                RemoteArbCall(proc, CFRelease, fmtNSStr);
                printf("(rc) second ticker could not be installed\n");
                return false;
            }
            printf("(rc) second ticker installed\n");
        } else {
            // No live seconds requested (or the format has none): make sure a
            // ticker installed by an earlier apply cannot keep running.
            rc_remove_second_ticker(agg, selUpdateTime);
        }
    }

    RemoteArbCall(proc, CFRelease, fmtNSStr);
    printf("(rc) done\n");
    return agg != 0;
}

// only works on processes with get_task_allow

int SamaeTerminusSpringBoardEnableUpsideDown(RemoteCall *proc) {
    bool isIOS16 = rc_runtime_is_ios16();

    uint64_t clsSBAlertItemRootViewController = remote_getClass(proc, "SBAlertItemRootViewController");
    uint64_t clsSBHomeScreenViewController = remote_getClass(proc, "SBHomeScreenViewController");
    uint64_t clsSBCoverSheetPrimarySlidingViewController = remote_getClass(proc, "SBCoverSheetPrimarySlidingViewController");
    uint64_t clsSBShelfExpansionSwitcherModifier = remote_getClass(proc, "SBShelfExpansionSwitcherModifier");
    uint64_t clsSBTraitsSceneParticipantDelegate = remote_getClass(proc, "SBTraitsSceneParticipantDelegate");
    
    uint64_t selAllowed = remote_sel(proc, "_isAllowedToHavePortraitUpsideDown");
    uint64_t selOrientations = remote_sel(proc, "supportedInterfaceOrientations");
    uint64_t selOrientationMode = remote_sel(proc, "_orientationMode");
    uint64_t selSupportedOrientations = remote_sel(proc, "_supportedOrientations");
    uint64_t selReturn1 = remote_sel(proc, "_canShowWhileLocked");
    uint64_t selReturn6 = remote_sel(proc, "transactionCompletionOptions");
    
    uint64_t methodAllowed = RemoteArbCall(proc, class_getInstanceMethod, clsSBTraitsSceneParticipantDelegate, selAllowed);
    uint64_t methodHomeScreen = RemoteArbCall(proc, class_getInstanceMethod, clsSBHomeScreenViewController, selOrientations);
    uint64_t methodLockScreen = RemoteArbCall(proc, class_getInstanceMethod, clsSBCoverSheetPrimarySlidingViewController, selOrientations);
    uint64_t methodOrientationMode = RemoteArbCall(proc, class_getInstanceMethod, clsSBTraitsSceneParticipantDelegate, selOrientationMode);
    uint64_t methodSupportedOrientations = RemoteArbCall(proc, class_getInstanceMethod, clsSBTraitsSceneParticipantDelegate, selSupportedOrientations);
    uint64_t methodReturn1 = RemoteArbCall(proc, class_getInstanceMethod, clsSBCoverSheetPrimarySlidingViewController, selReturn1);
    uint64_t methodReturn6 = RemoteArbCall(proc, class_getInstanceMethod, clsSBShelfExpansionSwitcherModifier, selReturn6);
    uint64_t methodReturn0x1E = RemoteArbCall(proc, class_getInstanceMethod, clsSBAlertItemRootViewController, selOrientations);

    if (isIOS16) {
        if (!methodAllowed || !methodHomeScreen || !methodLockScreen ||
            !methodOrientationMode || !methodSupportedOrientations ||
            !methodReturn1 || !methodReturn6 || !methodReturn0x1E) {
            printf("(rc) iOS16: SamaeTerminusSpringBoardEnableUpsideDown missing method; aborting before method_setImplementation\n");
            fflush(stdout);
            return -1;
        }
    }
    
    // swizzle these to a return 6 gadget aka UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskPortraitUpsideDown
    // -[SBShelfExpansionSwitcherModifier transactionCompletionOptions]:
    //    mov    w0, #0x6
    //    ret
    uint64_t return6Imp = RemoteArbCall(proc, method_getImplementation, methodReturn6);
    if (isIOS16 && !return6Imp) {
        printf("(rc) iOS16: SamaeTerminusSpringBoardEnableUpsideDown missing return6 IMP\n");
        fflush(stdout);
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodHomeScreen, (uint64_t)return6Imp);
    RemoteArbCall(proc, method_setImplementation, methodLockScreen, (uint64_t)return6Imp);
    
    // swizzle these to a return 1 gadget
    uint64_t return1Imp = RemoteArbCall(proc, method_getImplementation, methodReturn1);
    if (isIOS16 && !return1Imp) {
        printf("(rc) iOS16: SamaeTerminusSpringBoardEnableUpsideDown missing return1 IMP\n");
        fflush(stdout);
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodAllowed, (uint64_t)return1Imp);
    
    // forward _orientationMode to 0x1e //_supportedOrientations
    //uint64_t supportedImp = RemoteArbCall(proc, method_getImplementation, methodSupportedOrientations);
    uint64_t return0x1EImp = RemoteArbCall(proc, method_getImplementation, methodReturn0x1E);
    if (isIOS16 && !return0x1EImp) {
        printf("(rc) iOS16: SamaeTerminusSpringBoardEnableUpsideDown missing return0x1E IMP\n");
        fflush(stdout);
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodOrientationMode, (uint64_t)return0x1EImp);
    RemoteArbCall(proc, method_setImplementation, methodSupportedOrientations, (uint64_t)return0x1EImp);
    
    
    /*
     UIInterfaceOrientationMaskPortraitUpsideDown =  1<<2
     find return 6 gadget
     
     SpringBoard`-[SBAlertItemRootViewController supportedInterfaceOrientations]:
         0x21f3392a8    mov    w0, #0x1e
         0x21f3392ac    ret

     
     SpringBoard`-[SBSystemApertureCurtainViewController supportedInterfaceOrientations]:
     ->  0x22e534d78 <+0>: mov    w0, #0x2 ; =2
         0x22e534d7c <+4>: ret
     
     SpringBoard`-[SBSystemApertureViewController supportedInterfaceOrientations]:
     ->  0x22e762134 <+0>: mov    w0, #0x2 ; =2
         0x22e762138 <+4>: ret
     */
    return 0;
}

int SamaeTerminusSpringBoardEnableDebugOverlay(RemoteCall *proc) {
    if (!proc) {
        printf("(rc) RemoteCall not initialized\n");
        return -1;
    }
    bool isIOS16 = rc_runtime_is_ios16();
    uint64_t clsDebugOverlayWindow = remote_getClass(proc, "UIDebuggingInformationOverlay");
    uint64_t clsDebugOverlayHandler = remote_getClass(proc, "UIDebuggingInformationOverlayInvokeGestureHandler");
    uint64_t clsUIApplication = remote_getClass(proc, "UIApplication");
    uint64_t clsUITapGestureRecognizer = remote_getClass(proc, "UITapGestureRecognizer");
    uint64_t clsUIWindow = remote_getClass(proc, "UIWindow");
    
    uint64_t selAddGestureRecognizer = remote_sel(proc, "addGestureRecognizer:");
    uint64_t selHandleActivation = remote_sel(proc, "_handleActivationGesture:");
    uint64_t selInit = remote_sel(proc, "init");
    uint64_t selInitWithTargetAction = remote_sel(proc, "initWithTarget:action:");
    uint64_t selMainHandler = remote_sel(proc, "mainHandler");
    uint64_t selOverlay = remote_sel(proc, "overlay");
    uint64_t selPerform = remote_sel(proc, "performSelectorOnMainThread:withObject:waitUntilDone:");
    uint64_t selSetNumberOfTapsRequired = remote_sel(proc, "setNumberOfTapsRequired:");
    uint64_t selSetWindowScene = remote_sel(proc, "setWindowScene:");
    uint64_t selSharedApplication = remote_sel(proc, "sharedApplication");
    uint64_t selStatusBar = remote_sel(proc, "statusBarForEmbeddedDisplay");
    
    // Swizzle -[UIDebuggingInformationOverlay init] to -[UIWindow init] to bypass internal check
    uint64_t methodWindowInit = RemoteArbCall(proc, class_getInstanceMethod, clsUIWindow, selInit);
    uint64_t methodOverlayInit = RemoteArbCall(proc, class_getInstanceMethod, clsDebugOverlayWindow, selInit);
    if (isIOS16 &&
        (!rc_ios16_require("debug overlay", "UIDebuggingInformationOverlay", clsDebugOverlayWindow) ||
         !rc_ios16_require("debug overlay", "UIDebuggingInformationOverlayInvokeGestureHandler", clsDebugOverlayHandler) ||
         !rc_ios16_require("debug overlay", "UIApplication", clsUIApplication) ||
         !rc_ios16_require("debug overlay", "UITapGestureRecognizer", clsUITapGestureRecognizer) ||
         !rc_ios16_require("debug overlay", "UIWindow", clsUIWindow) ||
         !rc_ios16_require("debug overlay", "UIWindow init method", methodWindowInit) ||
         !rc_ios16_require("debug overlay", "overlay init method", methodOverlayInit))) {
        return -1;
    }
    uint64_t impWindowInit = RemoteArbCall(proc, method_getImplementation, methodWindowInit);
    if (isIOS16 && !rc_ios16_require("debug overlay", "UIWindow init IMP", impWindowInit)) {
        return -1;
    }
    RemoteArbCall(proc, method_setImplementation, methodOverlayInit, impWindowInit);
    
    // Set windowScene
    // iOS 27 removed -[SBMainWorkspace mainWindowScene]. The shared helper
    // tries that selector first and then uses UIApplication's embedded scene.
    uint64_t mainWindowScene = r_main_window_scene();
    remote_msg(proc, clsDebugOverlayWindow, selPerform, selOverlay, 0, 1,0); // init window
    uint64_t debugOverlay = remote_msg(proc, clsDebugOverlayWindow, selOverlay, 0,0,0,0);
    if (isIOS16 &&
        (!rc_ios16_require("debug overlay", "main window scene", mainWindowScene) ||
         !rc_ios16_require("debug overlay", "overlay", debugOverlay))) {
        return -1;
    }
    remote_msg(proc, debugOverlay, selPerform, selSetWindowScene, mainWindowScene, 1,0);
    
    // register gesture recognizer to the status bar
    uint64_t target = remote_msg(proc, clsDebugOverlayHandler, selMainHandler, 0,0,0,0);
    uint64_t doubleTapGesture = RemoteArbCall(proc, objc_alloc, clsUITapGestureRecognizer);
    doubleTapGesture = remote_msg(proc, doubleTapGesture, selInitWithTargetAction, target, selHandleActivation, 0,0);
    remote_msg(proc, doubleTapGesture, selSetNumberOfTapsRequired, 2, 0,0,0);
    uint64_t app = remote_msg(proc, clsUIApplication, selSharedApplication, 0,0,0,0);
    uint64_t statusBar = remote_msg(proc, app, selStatusBar, 0,0,0,0);
    if (isIOS16 &&
        (!rc_ios16_require("debug overlay", "main handler", target) ||
         !rc_ios16_require("debug overlay", "tap gesture", doubleTapGesture) ||
         !rc_ios16_require("debug overlay", "sharedApplication", app) ||
         !rc_ios16_require("debug overlay", "statusBarForEmbeddedDisplay", statusBar))) {
        return -1;
    }
    remote_msg(proc, statusBar, selPerform, selAddGestureRecognizer, doubleTapGesture, 1,0);
    RemoteArbCall(proc, objc_release, doubleTapGesture);
    
    return 0;
}

int SamaeTerminusSpringBoardGetPerformanceHUD(RemoteCall *proc) {
    uint64_t flags = RemoteArbCall(proc, CARenderServerGetDebugFlags, 0);
    if (flags & CA_DEBUG_FLAG_PERFORMANCE_HUD) {
        return (int)RemoteArbCall(proc, CARenderServerGetDebugValue, 0, 1);
    }
    return -1;
}

int SamaeTerminusSpringBoardSetPerformanceHUD(RemoteCall *proc, int selection) {
    BOOL enabled = selection >= 0;
    uint64_t flags = RemoteArbCall(proc, CARenderServerGetDebugFlags, 0);
    if (enabled) {
        flags |= CA_DEBUG_FLAG_PERFORMANCE_HUD;
        RemoteArbCall(proc, CARenderServerSetDebugValue, 0, 1, selection);
    } else {
        flags &= ~CA_DEBUG_FLAG_PERFORMANCE_HUD;
    }
    RemoteArbCall(proc, CARenderServerSetDebugFlags, 0, CA_DEBUG_FLAG_PERFORMANCE_HUD, flags);
    return 0;
}

bool SamaeTerminusSpringBoardPatchHomeScreenGrid(RemoteCall *proc, int cols, int rows) {
    if (!proc) return false;
    
    uint64_t selShared      = remote_sel(proc, "sharedInstance");
    uint64_t selIconMgr     = remote_sel(proc, "iconManager");
    uint64_t selProvider    = remote_sel(proc, "listLayoutProvider");
    uint64_t selLayout      = remote_sel(proc, "layoutForIconLocation:");
    uint64_t selLayoutCfg   = remote_sel(proc, "layoutConfiguration");
    uint64_t selSetCols     = remote_sel(proc, "setNumberOfPortraitColumns:");
    uint64_t selSetRows     = remote_sel(proc, "setNumberOfPortraitRows:");
    uint64_t selSetLandCols = remote_sel(proc, "setNumberOfLandscapeColumns:");
    uint64_t selSetLandRows = remote_sel(proc, "setNumberOfLandscapeRows:");
    uint64_t selRootFolder  = remote_sel(proc, "rootFolderController");
    uint64_t selViewCount   = remote_sel(proc, "iconListViewCount");
    uint64_t selViewAtIndex = remote_sel(proc, "iconListViewAtIndex:");
    uint64_t selDockLV      = remote_sel(proc, "dockListView");
    uint64_t selSetAutoFit  = remote_sel(proc, "setAutomaticallyAdjustsLayoutMetricsToFit:");
    uint64_t selGridGet     = remote_sel(proc, "gridSize");
    uint64_t selGridSet     = remote_sel(proc, "setGridSize:");
    uint64_t selModel       = remote_sel(proc, "model");
    uint64_t selModel2      = remote_sel(proc, "iconListModel");
    
    uint64_t cls = remote_getClass(proc, "SBIconController");
    if (!cls) return false;
    uint64_t ctrl = remote_msg(proc, cls, selShared, 0, 0, 0, 0);
    if (!ctrl) return false;
    uint64_t mgr = remote_msg(proc, ctrl, selIconMgr, 0, 0, 0, 0);
    if (!mgr) return false;
    
    uint64_t provider = remote_msg(proc, mgr, selProvider, 0, 0, 0, 0);
    if (provider) {
        uint64_t locStr = remote_NSString(proc, "SBIconLocationRoot");
        if (locStr) {
            uint64_t layout = remote_msg(proc, provider, selLayout, locStr, 0, 0, 0);
            if (layout) {
                uint64_t cfg = remote_msg(proc, layout, selLayoutCfg, 0, 0, 0, 0);
                if (cfg) {
                    remote_msg(proc, cfg, selSetCols,     (uint64_t)cols, 0, 0, 0);
                    remote_msg(proc, cfg, selSetRows,     (uint64_t)rows, 0, 0, 0);
                    remote_msg(proc, cfg, selSetLandCols, (uint64_t)rows, 0, 0, 0);
                    remote_msg(proc, cfg, selSetLandRows, (uint64_t)cols, 0, 0, 0);
                    printf("(rc) layout config patched\n");
                }
            }
        }
    }
    
    uint64_t rootFolder = remote_msg(proc, mgr, selRootFolder, 0, 0, 0, 0);
    if (!rootFolder) return false;
    
    uint64_t newGrid = (((uint64_t)rows & 0xFFFF) << 16) | ((uint64_t)cols & 0xFFFF);
    
    uint64_t viewCount = remote_msg(proc, rootFolder, selViewCount, 0, 0, 0, 0);
    if (viewCount > 64) viewCount = 64;
    
    for (uint64_t i = 0; i < viewCount; i++) {
        uint64_t lv = remote_msg(proc, rootFolder, selViewAtIndex, i, 0, 0, 0);
        if (!lv) continue;
        
        remote_msg(proc, lv, selSetAutoFit, 0, 0, 0, 0);
        
        uint64_t pageModel = remote_msg(proc, lv, selModel, 0, 0, 0, 0);
        if (!pageModel) pageModel = remote_msg(proc, lv, selModel2, 0, 0, 0, 0);
        if (pageModel) {
            uint64_t oldGrid = remote_msg(proc, pageModel, selGridGet, 0, 0, 0, 0) & 0xFFFFFFFF;
            remote_msg(proc, pageModel, selGridSet, newGrid, 0, 0, 0);
            printf("(rc) page %llu model gridSize 0x%llx -> 0x%llx\n", i, oldGrid, newGrid);
        }
    }
    
    uint64_t dockLV = remote_msg(proc, mgr, selDockLV, 0, 0, 0, 0);
    if (dockLV) {
        remote_msg(proc, dockLV, selSetAutoFit, 0, 0, 0, 0);
        uint64_t dockModel = remote_msg(proc, dockLV, selModel, 0, 0, 0, 0);
        if (!dockModel) dockModel = remote_msg(proc, dockLV, selModel2, 0, 0, 0, 0);
        if (dockModel) {
            uint64_t oldGrid = remote_msg(proc, dockModel, selGridGet, 0, 0, 0, 0) & 0xFFFFFFFF;
            remote_msg(proc, dockModel, selGridSet, newGrid, 0, 0, 0);
            printf("(rc) dock model gridSize 0x%llx -> 0x%llx\n", oldGrid, newGrid);
        }
    }
    
    printf("(rc) SamaeTerminusSpringBoardPatchHomeScreenGrid done\n");
    return true;
}
