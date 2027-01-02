// SPDX-License-Identifier: AGPL-3.0-only
//
//  SamaeTerminusSpringBoardActions.h
//  Samae
//
//  The SpringBoard runtime tweaks from Terminus's pe/rc.m that Samae's
//  Terminus tools expose. The rest of rc.m (status bar, JIT, XPC helpers,
//  Photos-backed options) is intentionally not vendored.

#import <Foundation/Foundation.h>
#import "SamaeTerminusRemoteCallShim.h"


bool SamaeTerminusSpringBoardStatusBarTimeFormat(RemoteCall *proc, const char *dateFormat,
                                                 bool liveSeconds);
int SamaeTerminusSpringBoardEnableUpsideDown(RemoteCall *proc);
int SamaeTerminusSpringBoardEnableDebugOverlay(RemoteCall *proc);
int SamaeTerminusSpringBoardGetPerformanceHUD(RemoteCall *proc);
int SamaeTerminusSpringBoardSetPerformanceHUD(RemoteCall *proc, int selection);
bool SamaeTerminusSpringBoardPatchHomeScreenGrid(RemoteCall *proc, int cols, int rows);
