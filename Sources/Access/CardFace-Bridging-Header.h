#import "StatusBar.h"
#import "Hotd0gShim.h"
#import "CacheTokenAccess.h"
#import "Terminus/SamaeTerminusBridge.h"
#import "Terminus/SamaeTerminusTweaks.h"
#import "Terminus/Tweaks/SamaeTerminusIconThemeMap.h"
#import "Terminus/Utils/SamaeTerminusProcessTelemetry.h"
#import "Terminus/Tweaks/SamaeTerminusAppDecrypt.h"
#import "CCBitmapWriter.h"
#import "../Core/CSStore.h"
#import "../Core/MGQuery.h"
#import "../Core/SamaeTerminusCarIcon.h"
#import "../Core/SamaeTerminusCarIconWriter.h"
#import "../Core/SamaeTerminusClockFontEngine.h"
#import "../Core/SamaeTerminusFontPatcher.h"
#import "../Core/SamaeStatusBarLive.h"
#import "../Core/SamaeCallToneAudio.h"
#import "../SamaeStudio/Bridge/CAPackageHost.h"
#import "../SamaeStudio/Bridge/CSStoreResolver.h"
#import "SystemAppIcons.h"
#import "../Gestalt/worse_query.h"
#import "../Gestalt/MGImageReader.h"
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
typedef struct CF_BRIDGED_TYPE(id) __SecTask *SecTaskRef;
SecTaskRef _Nullable SecTaskCreateFromSelf(CFAllocatorRef _Nullable allocator) CF_RETURNS_RETAINED;
CFTypeRef _Nullable SecTaskCopyValueForEntitlement(SecTaskRef _Nonnull task, CFStringRef _Nonnull entitlement, CFErrorRef _Nullable * _Nullable error) CF_RETURNS_RETAINED;
