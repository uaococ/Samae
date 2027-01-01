// SPDX-License-Identifier: GPL-3.0-only
//
//  SpringBoard.swift
//  Catalog of SpringBoard / global-domain preference switches and the model
//  that reads, toggles and applies them.
//
//  Key names and target domains are taken from leminlimez/Nugget's tweak_loader
//  (GPL-3.0). Nugget delivers them through the Managed Preferences domain via a
//  backup restore; Samae writes the matching user-domain preference file through
//  Terminus instead. These are private keys: a project using one does not mean it
//  is honored on every iOS version or device.
//

import Foundation
import SwiftUI

/// One boolean preference switch. "On" means the key is present and true; "off"
/// means the key is removed.
struct SBTweak: Identifiable {
    let key: String
    /// Optional actual preference key name written/read on disk when it must
    /// differ from `key`. `key` stays globally unique (it keys per-tweak
    /// state); several tweaks may share one `prefKey` across different
    /// domains (e.g. SBIconVisibility written to each app's own domain).
    var prefKey: String? = nil
    var effectiveKey: String { prefKey ?? key }
    let domain: PlistDomain
    let group: String
    let titleKey: String
    let detailKey: String
    /// Bound with BSDefaultDomainOptionInternalOnly (0x4) in iOS 27 SpringBoardFoundation;
    /// ignored on customer builds unless internal UI is enabled.
    var internalOnly: Bool = false
    /// Optional non-boolean value to write when toggled on (nil writes `true`).
    var onValue: Any? = nil
    /// Minimum major iOS version this tweak applies to; hidden on older systems.
    var minOSMajor: Int? = nil
    /// Maximum major iOS version this tweak applies to; hidden on newer systems.
    var maxOSMajor: Int? = nil
    /// Companion boolean keys in the same domain toggled alongside `key`.
    var companionKeys: [String] = []
    /// When set, this is a numeric value driven by a slider instead of a plain
    /// boolean. The value written on "on" is `sliderMinutes * spec.secondsMultiplier`.
    var slider: SBSliderSpec? = nil
    /// When true this tweak is a free-text string value rendered as a text
    /// field. An empty value removes the key; any other value is written as a
    /// string to the plist.
    var textField: Bool = false
    /// Optional placeholder key shown inside the text field.
    var placeholderKey: String? = nil
    /// When set, the string value is picked from these options (segmented picker)
    /// instead of a free text field. Values are written verbatim.
    var stringOptions: [String]? = nil
    /// When true (with textField), the entered value is written as an Int
    /// instead of a String — for integer-valued preferences.
    var numericField: Bool = false
    /// Extra domains the same key/value is also written to on Apply (mirror),
    /// in addition to `domain`. Empty for the usual single-domain case.
    var mirrorDomains: [PlistDomain] = []
    /// When true this key is a three-state control: unset / true / false.
    /// It starts unset (nothing written) and is only written once the user
    /// picks true or false; picking unset again removes the key.
    var explicitTriState: Bool = false

    var id: String { key }
}

/// Describes a numeric slider for an `SBTweak`. The slider is shown in the
/// tweak's own units (e.g. minutes); the value written to disk is the slider
/// value multiplied by `secondsMultiplier`.
struct SBSliderSpec {
    let minValue: Double
    let maxValue: Double
    let defaultValue: Double
    let step: Double
    /// Short unit label key shown next to the value (e.g. "min").
    let unitKey: String
    /// Written value = slider value × this. Use 60 to store minutes as seconds.
    let secondsMultiplier: Double
    /// When true the value is written as a real (Double) instead of an Int.
    var isFloat: Bool = false
}

enum SBCatalog {
    static let groups: [String] = [
        "Dynamic Island", "Lock Screen", "Power", "Date & Time",
        "Control Center", "AirDrop", "Writing Direction", "Liquid Glass", "Animations", "Experimental", "Gestures", "Diagnostics", "Camera", "Demo Mode",
        "Display", "Safari", "Clipboard", "Accessibility", "Wi-Fi", "Spotlight", "Alerts", "Hardware Buttons", "Notifications", "Home Screen", "Developer", "Hidden Apps", "Settings", "Phone", "Photos", "Call History", "Glass Debug", "Control Center Debug",
    ] + [ControlCenterPreferences.visibilityGroup] + SBProfileCatalog.groups

    static let tweaks: [SBTweak] = [
        // Settings (com.apple.Preferences) — keys the Settings app reads from its
        // own preference domain. Toggling writes true; off removes the key. Most
        // take effect the next time Settings is opened (or after a respring).
        SBTweak(key: "kInternalPreferencesLoadsAllSettingsBundles", domain: .preferences, group: "Settings",
                titleKey: "Load all settings bundles",
                detailKey: "Shows Settings panels for apps that ship a settings bundle but are normally hidden."),
        SBTweak(key: "PSShouldIndexInternalSettings", domain: .preferences, group: "Settings",
                titleKey: "Index internal settings for search",
                detailKey: "Lets Spotlight index internal and hidden Settings pages so they appear in search."),
        SBTweak(key: "UseDesktopNavigationBar", domain: .preferences, group: "Settings",
                titleKey: "Desktop-style navigation bar",
                detailKey: "Uses the wide desktop-style navigation bar layout in Settings. On by default on some layouts — turn off to force the standard bar."),
        SBTweak(key: "PSCoreSpolightIndexerAlwaysIndex", domain: .preferences, group: "Settings",
                titleKey: "Always re-index settings search",
                detailKey: "Forces the Settings Spotlight indexer to rebuild its index on every launch."),
        SBTweak(key: "PSCoreSpolightIndexerNeverIndex", domain: .preferences, group: "Settings",
                titleKey: "Disable settings search indexing",
                detailKey: "Stops the Settings Spotlight indexer from running. Don't combine with the Always option."),
        SBTweak(key: "kDontUseOldAction", domain: .preferences, group: "Settings",
                titleKey: "Skip legacy specifier actions",
                detailKey: "Advanced: makes Settings ignore legacy specifier actions. Some rows may stop responding — leave off unless you need it."),
        SBTweak(key: "ClassNameForListControllersAndCellsOverlayEnabled", domain: .preferences, group: "Settings",
                titleKey: "Show class-name overlay",
                detailKey: "Overlays the private class name on each Settings list and cell. Only visible on internal (debug) builds."),
        SBTweak(key: "PSTableCellVisualLabelDebugging", domain: .preferences, group: "Settings",
                titleKey: "Highlight cell text labels",
                detailKey: "Tints Settings cell title and detail labels to debug their layout."),
        SBTweak(key: "PSCoreSpolightIndexerWriteFedStatsStrings", domain: .preferences, group: "Settings",
                titleKey: "Write federated-stats strings",
                detailKey: "Developer flag that makes the Settings indexer emit federated-statistics strings."),
        SBTweak(key: "AlwaysShowWeibo", domain: .preferences, group: "Settings",
                titleKey: "Always show Weibo settings",
                detailKey: "Forces the Weibo sharing settings to appear regardless of region."),
        SBTweak(key: "PSSearchShowSectionInDetailText", domain: .preferences, group: "Settings",
                titleKey: "Section path in search results",
                detailKey: "Shows the section breadcrumb under each Settings search result. On by default — turn off to hide it."),
        SBTweak(key: "PSSearchIsEnabled", domain: .preferences, group: "Settings",
                titleKey: "Settings search",
                detailKey: "Search is on by default — turn off to disable it. Only read on internal (debug) builds; no effect on release iOS."),
        SBTweak(key: "PSSearchShowToggles", domain: .preferences, group: "Settings",
                titleKey: "Show toggles in search results",
                detailKey: "Shows inline switches in Settings search results. Only read on internal (debug) builds."),
        SBTweak(key: "PSTestIsPearlInterlocked", domain: .preferences, group: "Settings",
                titleKey: "Force Face ID interlock (test)",
                detailKey: "Makes Settings treat Face ID as bio-locked out (affects the passcode/Face ID flow). Only read on internal (debug) builds — no effect on release iOS.",
                internalOnly: true),
        // Phone (com.apple.mobilephone — keys the Phone app itself reads; most others live in Settings > Phone or in call daemons)
        SBTweak(key: "suppressMultiwayRecentCalls", domain: .mobilePhone, group: "Phone",
                titleKey: "Hide conference calls in Recents",
                detailKey: "Leaves multiway (conference) calls out of the Recents list. Mainly affects the CarPlay Recents view."),
        SBTweak(key: "StarkForceHardwareInterface", domain: .mobilePhone, group: "Phone",
                titleKey: "Force CarPlay hardware interface",
                detailKey: "CarPlay (Stark) debug flag that forces the hardware interface. No effect unless connected to CarPlay."),
        SBTweak(key: "incomingCallRaiseToAnswerEnabledKey", domain: .coreTelephony, group: "Phone",
                titleKey: "Raise to answer",
                detailKey: "Answer an incoming call by raising the phone to your ear. Read by callservicesd from the telephony defaults — domain may vary by build."),
        SBTweak(key: "ForceDisableCallProximity", domain: .coreTelephony, group: "Phone",
                titleKey: "Disable call proximity sensor",
                detailKey: "Keeps the screen on during a call instead of blanking it near your face. Only read on internal (debug) builds — no effect on release iOS.",
                internalOnly: true),
        // Hidden Apps — reveal a preinstalled app icon by writing SBIconVisibility=1
        // to the app's OWN preference domain (what SpringBoard checks per app, e.g.
        // -[WAUtil isPreinstalledWiFiAppVisible] reads SBIconVisibility from
        // com.apple.wifi.app). Each shares the SBIconVisibility pref key but keeps a
        // unique catalog key so their state never collides. Off removes the key
        // (restores the default hidden state).
        SBTweak(key: "SBIconVisibilityTapToRadar", prefKey: "SBIconVisibility", domain: .tapToRadar,
                group: "Hidden Apps",
                titleKey: "TapToRadar",
                detailKey: "Reveal Apple's internal bug-reporter app icon on the Home Screen.",
                onValue: 1),
        SBTweak(key: "SBIconVisibilityWiFiApp", prefKey: "SBIconVisibility", domain: .wifiApp,
                group: "Hidden Apps",
                titleKey: "Wi-Fi Diagnostics app",
                detailKey: "Reveal the hidden Wi-Fi diagnostics app icon on the Home Screen.",
                onValue: 1),
        // Dynamic Island
        SBTweak(key: "SBAlwaysRenderSystemApertureFillOnGPU", domain: .globalPreferences, group: "Dynamic Island",
                titleKey: "Always render aperture fill on GPU",
                detailKey: "Forces the system aperture (Dynamic Island) fill to always render on the GPU."),
        SBTweak(key: "SBNeverRenderSystemApertureFillOnGPU", domain: .globalPreferences, group: "Dynamic Island",
                titleKey: "Never render aperture fill on GPU",
                detailKey: "Forces the system aperture (Dynamic Island) fill to never render on the GPU."),
        SBTweak(key: "SBAlwaysShowSystemApertureOnClonedDisplays", domain: .globalPreferences, group: "Dynamic Island",
                titleKey: "Show aperture on cloned displays",
                detailKey: "Keeps the system aperture (Dynamic Island) visible when the display is mirrored/cloned."),
        SBTweak(key: "SBAlwaysShowSystemApertureInSnapshots", domain: .globalPreferences, group: "Dynamic Island",
                titleKey: "Show Dynamic Island in screenshots",
                detailKey: "On a device with a Dynamic Island, screenshots keep showing it even with no Live Activity.",
                internalOnly: true),
        SBTweak(key: "SBSuppressDynamicIslandCompletely", domain: .globalPreferences, group: "Dynamic Island",
                titleKey: "Hide the Dynamic Island UI",
                detailKey: "Suppresses the software Dynamic Island while using the device. The physical cutout stays.",
                internalOnly: true),
        SBTweak(key: "SBEnableSystemApertureStateCollection", domain: .globalPreferences, group: "Dynamic Island",
                titleKey: "Dynamic Island state logging",
                detailKey: "Diagnostics flag that adds the system aperture to state captures (sysdiagnose). On by default — turn off to stop collecting it."),
        // Lock Screen
        SBTweak(key: "SBShowAuthenticationEngineeringUI", domain: .globalPreferences, group: "Lock Screen",
                titleKey: "Show authentication debug lines",
                detailKey: "Draws the red/green engineering indicators during Lock Screen authentication.",
                internalOnly: true),
        SBTweak(key: "SBNeverBreadcrumb", domain: .globalPreferences, group: "Lock Screen",
                titleKey: "Hide the back-to-app breadcrumb",
                detailKey: "Removes the top-left “back to …” chip after following a link into another app."),
        SBTweak(key: "SBShowSupervisionTextOnLockScreen", domain: .globalPreferences, group: "Lock Screen",
                titleKey: "Show supervision text on Lock Screen",
                detailKey: "Shows the device-supervision line on the Lock Screen."),
        SBTweak(key: "SBDontLockAfterCrash", domain: .globalPreferences, group: "Lock Screen",
                titleKey: "Don’t lock after a crash",
                detailKey: "Keeps the device unlocked after a SpringBoard crash instead of returning to the Lock Screen."),
        SBTweak(key: "SBMinimumLockscreenIdleTime", domain: .globalPreferences, group: "Lock Screen",
                titleKey: "Minimum Lock Screen idle time",
                detailKey: "Minimum time the Lock Screen stays idle before it dims/locks. Stored in seconds; set it in seconds below.",
                slider: SBSliderSpec(minValue: 0, maxValue: 300, defaultValue: 300, step: 5, unitKey: "sec", secondsMultiplier: 1)),
        // Power
        SBTweak(key: "SBDisableAutoDim", domain: .globalPreferences, group: "Power",
                titleKey: "Disable auto-dim",
                detailKey: "Stops the screen from automatically dimming before it locks."),
        SBTweak(key: "SBHideACPower", domain: .globalPreferences, group: "Power",
                titleKey: "Hide the charging banner",
                detailKey: "Hides the on-screen charging notice. Charging itself is unchanged."),
        SBTweak(key: "SBDontDimOrLockOnAC", domain: .globalPreferences, group: "Power",
                titleKey: "Stay awake while charging",
                detailKey: "Keeps the screen from auto-dimming and locking while connected to power."),
        SBTweak(key: "SBHideLowPowerAlerts", domain: .globalPreferences, group: "Power",
                titleKey: "Hide low power alerts",
                detailKey: "Hides the low-battery prompts. It does not turn on Low Power Mode."),
        SBTweak(key: "SBScreenLongevityDimInterval", domain: .globalPreferences, group: "Power",
                titleKey: "Screen longevity dim interval",
                detailKey: "Seconds of inactivity before the screen dims to protect the display (SBScreenLongevityDimInterval). A lower value dims sooner.",
                textField: true, placeholderKey: "Seconds", numericField: true),
        // Date & Time
        SBTweak(key: "AppleICUTimeFormatStrings", domain: .globalPreferences, group: "Date & Time",
                titleKey: "Show seconds in system time (HH:mm:ss)",
                detailKey: "Sets AppleICUTimeFormatStrings so system time displays seconds. Refresh SpringBoard after applying.",
                onValue: ["1": "HH:mm:ss", "2": "HH:mm:ss"]),
        SBTweak(key: "SBDisableClockIconSecondsHand", domain: .globalPreferences, group: "Animations",
                titleKey: "Freeze the Clock icon second hand",
                detailKey: "Stops the live second hand on the Home Screen Clock app icon."),
        // Gestures
        SBTweak(key: "GesturesEnabled", domain: .globalPreferences, group: "Gestures",
                titleKey: "Enable gestures",
                detailKey: "Writes the GesturesEnabled preference."),
        SBTweak(key: "EnableWakeGestureHaptic", domain: .coreMotion, group: "Gestures",
                titleKey: "Wake gesture haptic",
                detailKey: "Plays a haptic tap when the raise-to-wake gesture fires (CoreMotion)."),
        SBTweak(key: "debugGestureEnabled", domain: .appStore, group: "Gestures",
                titleKey: "App Store debug gesture",
                detailKey: "Enables the hidden debug gesture in the App Store app."),
        // Diagnostics
        SBTweak(key: "iMessageDiagnosticsEnabled", domain: .globalPreferences, group: "Diagnostics",
                titleKey: "iMessage diagnostics",
                detailKey: "Enables the iMessage diagnostics logging preference."),
        SBTweak(key: "IDSDiagnosticsEnabled", domain: .globalPreferences, group: "Diagnostics",
                titleKey: "IDS diagnostics",
                detailKey: "Enables the Identity Services (IDS) diagnostics logging preference."),
        SBTweak(key: "VCDiagnosticsEnabled", domain: .globalPreferences, group: "Diagnostics",
                titleKey: "VC diagnostics",
                detailKey: "Enables the FaceTime/VideoConference diagnostics logging preference."),
        // Camera (verified customer-build preferences in com.apple.camera.plist)
        SBTweak(key: "CAMUserPreferenceEnableHistogram", domain: .camera, group: "Camera",
                titleKey: "Live histogram",
                detailKey: "Shows a real-time luminance/color histogram in the Camera viewfinder.",
                companionKeys: ["CAMFeatureDevelopmentEnableHistogram"]),
        SBTweak(key: "CAMUserPreferenceEnableZoomPIP", domain: .camera, group: "Camera",
                titleKey: "Telephoto zoom PIP",
                detailKey: "Shows a corner framing preview window when zoomed in."),
        SBTweak(key: "CAMUserPreferenceEnableCaptureIndicators", domain: .camera, group: "Camera",
                titleKey: "Viewfinder pro indicators",
                detailKey: "Enables top-bar capture indicators in the Camera viewfinder.",
                companionKeys: ["CAMFeatureDevelopmentCaptureIndicatorsSupported"]),
        SBTweak(key: "CAMUserPreferenceAlwaysShowExposureDurationIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show shutter speed",
                detailKey: "Keeps the live exposure duration visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowWhiteBalanceIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show white balance",
                detailKey: "Keeps the live white balance visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceEnableFrontRearSimultaneousVideo", domain: .camera, group: "Camera",
                titleKey: "Dual front & rear video",
                detailKey: "Enables simultaneous front and rear video recording in Camera.",
                companionKeys: ["CAMUserPreferencePreserveFrontRearSimultaneousVideoEnabled"]),
        // Camera — device-gated preferences (from CameraUI CAMUserPreferences).
        // Each is honored only when its capability is supported; forcing it on in
        // com.apple.camera requests the feature where the device/build allows.
        SBTweak(key: "CAMUserPreferenceEnableProResControl", domain: .camera, group: "Camera",
                titleKey: "ProRes video control",
                detailKey: "Device-gated (ProRes video). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableLinearDNGControl", domain: .camera, group: "Camera",
                titleKey: "RAW (Linear DNG) control",
                detailKey: "Device-gated (Linear DNG RAW). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnablePhotoFormatControl", domain: .camera, group: "Camera",
                titleKey: "Photo format control (RAW/HEIF)",
                detailKey: "Device-gated (high-resolution photo formats). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnablePALVideoFormats", domain: .camera, group: "Camera",
                titleKey: "PAL video formats",
                detailKey: "Device-gated (PAL video). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableResponsiveShutter", domain: .camera, group: "Camera",
                titleKey: "Responsive (zero-lag) shutter",
                detailKey: "Device-gated (responsive shutter). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnhancedVideoStabilization", domain: .camera, group: "Camera",
                titleKey: "Enhanced video stabilization",
                detailKey: "Device-gated (enhanced stabilization). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceActionModeLowLightEnabled", domain: .camera, group: "Camera",
                titleKey: "Action mode low-light",
                detailKey: "Device-gated (Action mode). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceAutoLowLightVideoEnabled", domain: .camera, group: "Camera",
                titleKey: "Auto low-light video",
                detailKey: "Device-gated (auto low-light video). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceMixAudioWithOthers", domain: .camera, group: "Camera",
                titleKey: "Mix audio with other apps",
                detailKey: "Device-gated (mix audio). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceAudioWindRemoval", domain: .camera, group: "Camera",
                titleKey: "Audio wind removal",
                detailKey: "Device-gated (wind removal). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceLockWhiteBalanceDuringVideoRecording", domain: .camera, group: "Camera",
                titleKey: "Lock white balance in video",
                detailKey: "Device-gated (white-balance lock in video). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceContentAwareDistortionCorrection", domain: .camera, group: "Camera",
                titleKey: "Content-aware distortion correction",
                detailKey: "Device-gated (content-aware distortion correction). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceMirrorFrontCameraCaptures", domain: .camera, group: "Camera",
                titleKey: "Mirror front camera",
                detailKey: "Device-gated (mirrored front captures). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableSemanticDevelopment", domain: .camera, group: "Camera",
                titleKey: "Semantic development (RAW styling)",
                detailKey: "Device-gated (semantic development). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableDepthSuggestion", domain: .camera, group: "Camera",
                titleKey: "Depth suggestion in Photo mode",
                detailKey: "Device-gated (depth suggestion). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceHDR10BitVideoEnabled", domain: .camera, group: "Camera",
                titleKey: "HDR 10-bit video",
                detailKey: "Device-gated (HDR 10-bit video). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableSuperWideAutoMacro", domain: .camera, group: "Camera",
                titleKey: "Super-wide auto macro",
                detailKey: "Device-gated (super-wide auto macro). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceShowImageAnalysis", domain: .camera, group: "Camera",
                titleKey: "Live Text / image analysis in viewfinder",
                detailKey: "Device-gated (image analysis). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceModernHDRBehavior", domain: .camera, group: "Camera",
                titleKey: "Modern HDR behavior",
                detailKey: "Device-gated (modern HDR). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceModernHDRKeepNormalPhoto", domain: .camera, group: "Camera",
                titleKey: "HDR keep normal photo",
                detailKey: "Device-gated (modern HDR). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferencesWantsSmartFramingAutoZoomDefault", domain: .camera, group: "Camera",
                titleKey: "Smart framing auto-zoom",
                detailKey: "Device-gated (smart framing). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferencesWantsSmartFramingAutoRotationDefault", domain: .camera, group: "Camera",
                titleKey: "Smart framing auto-rotation",
                detailKey: "Device-gated (smart framing). Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableLockAsShutter", domain: .camera, group: "Camera",
                titleKey: "Lock button as shutter",
                detailKey: "Device-gated (internal builds). Forces this Camera feature on where supported; no effect on devices without it.",
                internalOnly: true),
        SBTweak(key: "CAMUserPreferenceDebugTransientAssets", domain: .camera, group: "Camera",
                titleKey: "Debug transient assets",
                detailKey: "Device-gated (internal builds). Forces this Camera feature on where supported; no effect on devices without it.",
                internalOnly: true),
        SBTweak(key: "CAMUserPreferenceDebugBurstRespectsEncodingSettings", domain: .camera, group: "Camera",
                titleKey: "Debug burst respects encoding",
                detailKey: "Device-gated (internal builds). Forces this Camera feature on where supported; no effect on devices without it.",
                internalOnly: true),
        // Display (QuartzCore / CoreAnimation)
        SBTweak(key: "SBDisableProximity", domain: .globalPreferences, group: "Display",
                titleKey: "Disable proximity sensor",
                detailKey: "Controls SBDisableProximity. Starts unset (nothing written) — tap the button to pick true or false, or back to unset to remove it.",
                explicitTriState: true),
        SBTweak(key: "CAEnableExternalHighRefreshRateAndVRR", domain: .coreAnimation, group: "Display",
                titleKey: "External display high refresh rate & VRR",
                detailKey: "Unlocks high refresh rate and Variable Refresh Rate (VRR) on external USB-C displays."),
        // Safari
        SBTweak(key: "DebugUnlimitedTabsEnabled", domain: .safari, group: "Safari",
                titleKey: "Unlimited Safari tabs",
                detailKey: "Removes Safari’s 500-tab limit."),
        SBTweak(key: "WBSAutoDarkModeEnabled", domain: .safari, group: "Safari",
                titleKey: "Safari automatic dark mode for web pages",
                detailKey: "Enables Safari’s built-in automatic dark appearance for light websites (iOS 27+).",
                minOSMajor: 27),
        // Clipboard
        SBTweak(key: "UseContinuity", domain: .pasteboard, group: "Clipboard",
                titleKey: "Disable Universal Clipboard only",
                detailKey: "Stops cross-device clipboard sync while keeping Handoff enabled.",
                onValue: false),
        SBTweak(key: "AnnounceAllPastes", domain: .pasteboard, group: "Clipboard",
                titleKey: "Announce all silent pastes",
                detailKey: "Forces the top paste banner even for silently allowed background reads."),
        SBTweak(key: "PlaySoundOnPaste", domain: .pasteboard, group: "Clipboard",
                titleKey: "Play sound on paste",
                detailKey: "Plays a system alert sound whenever an app reads or pastes from the clipboard."),
        // Accessibility & Haptics
        SBTweak(key: "AXSBackTapConfirmationBannerEnabled", domain: .accessibility, group: "Accessibility",
                titleKey: "Hide Back Tap confirmation banner",
                detailKey: "Suppresses the top notification banner when triggering Back Tap.",
                onValue: false),
        SBTweak(key: "AXSHapticMusicEnhancedPercussion", domain: .accessibility, group: "Accessibility",
                titleKey: "Music Haptics enhanced percussion",
                detailKey: "Boosts drum and percussion tactile feedback in Music Haptics."),
        SBTweak(key: "AXSHapticMusicEnhancedVocals", domain: .accessibility, group: "Accessibility",
                titleKey: "Music Haptics enhanced vocals",
                detailKey: "Boosts vocal tactile feedback in Music Haptics."),
        SBTweak(key: "AXSAssistiveTouchBubbleModeEnabled", domain: .accessibility, group: "Accessibility",
                titleKey: "AssistiveTouch bubble mode",
                detailKey: "Enables the floating bubble interaction style for AssistiveTouch."),
        // AirDrop
        SBTweak(key: "OverrideTimeLimitEveryoneMode", domain: .sharingd, group: "AirDrop",
                titleKey: "Keep AirDrop on Everyone",
                detailKey: "Overrides the 10-minute limit so AirDrop stays on “Everyone” instead of reverting to Contacts Only."),
        // Writing Direction
        SBTweak(key: "NSForceRightToLeftWritingDirection", domain: .globalPreferences, group: "Writing Direction",
                titleKey: "Force right-to-left layout",
                detailKey: "Forces the whole system UI into right-to-left writing direction, regardless of language. Refresh SpringBoard after applying."),
        SBTweak(key: "NSForceLeftToRightWritingDirection", domain: .globalPreferences, group: "Writing Direction",
                titleKey: "Force left-to-right layout",
                detailKey: "Forces the whole system UI into left-to-right writing direction, regardless of language. Refresh SpringBoard after applying."),
        // Liquid Glass
        SBTweak(key: "SBDisableGlassDock", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disable the glass dock",
                detailKey: "Turns off the Liquid Glass dock background and uses the legacy opaque dock."),
        SBTweak(key: "SBDisableSpecularEverywhere", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disable glass specular highlights",
                detailKey: "Removes the Liquid Glass specular/shine highlights across system surfaces.",
                companionKeys: ["SBDisableSpecularEverywhereUsingLSSAssertion"]),
        SBTweak(key: "SBExcludeAllClearGlassShadows", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Remove clear glass drop shadows",
                detailKey: "Removes the dark drop shadows cast behind clear Liquid Glass elements."),
        SBTweak(key: "SBExcludeSearchShadow", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Remove search field shadow",
                detailKey: "Removes the shadow behind the Home Screen search field."),
        SBTweak(key: "SBDisallowGlassTime", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disallow glass Lock Screen clock",
                detailKey: "Stops the Lock Screen time from using the Liquid Glass treatment."),

        // Control Center icon view layout (iOS 27.3)
        SBTweak(key: "ControlIconViewFontPointSize", domain: .globalPreferences, group: "Control Center",
                titleKey: "Icon font size",
                detailKey: "Point size of the Control Center icon glyphs.",
                slider: SBSliderSpec(minValue: 6, maxValue: 20, defaultValue: 11, step: 0.5, unitKey: "pt", secondsMultiplier: 1, isFloat: true)),
        SBTweak(key: "com.apple.SwiftUI.DisableSolarium", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disable Liquid Glass",
                detailKey: "Reverts the UI to the iOS 18 non-glass style. On iOS 27+ this may cause visual bugs, especially in Control Center.",
                maxOSMajor: 26),
        SBTweak(key: "SolariumForceFallback", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Enable Solarium Fallback",
                detailKey: "Gives every Liquid Glass element a gray background instead of the glass material.",
                maxOSMajor: 26),
        SBTweak(key: "UISolariumForceFallback", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Frosted gray fallback material",
                detailKey: "Replaces refractive Liquid Glass surfaces with a solid translucent gray fallback. iOS 27+ (UIKit) counterpart of Solarium Fallback.",
                minOSMajor: 27),
        SBTweak(key: "SolariumAllowHDR", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disable Solarium HDR",
                detailKey: "Disables Liquid Glass HDR rendering.",
                onValue: false),
        SBTweak(key: "com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Ignore Liquid Glass app build check",
                detailKey: "Applies Liquid Glass to apps that were not built against the iOS 26+ SDK."),
        SBTweak(key: "com.apple.SwiftUI.IgnoreSolariumOptOut", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Override developer Liquid Glass opt-out",
                detailKey: "Forces Liquid Glass even in apps whose developers explicitly opted out in Info.plist."),
        SBTweak(key: "com.apple.SwiftUI.IgnoreSolariumHardwareCheck", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Ignore Liquid Glass hardware check",
                detailKey: "Bypasses device-capability gating for SwiftUI Liquid Glass rendering."),
        SBTweak(key: "SupportsAquaDuck", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Liquid Glass visual providers (AquaDuck)",
                detailKey: "UIKit's internal gate for the iOS 26 Liquid Glass (\u{201C}AquaDuck\u{201D}) visual providers. Turn off to force the non-glass fallback. Refresh SpringBoard after applying."),
        SBTweak(key: "UIKitSupportsAquaDuck", prefKey: "SupportsAquaDuck", domain: .uiKit, group: "Liquid Glass",
                titleKey: "Liquid Glass visual providers for UIKit apps",
                detailKey: "Enables the iOS 26 Liquid Glass providers in the shared UIKit preferences."),
        // Demo Mode — Apple Store demo / display-unit flags. Dangerous: can
        // lock the Home Screen, block Control Center, delete web clips.
        SBTweak(key: "SBStoreDemoAppLock", domain: .globalPreferences, group: "Demo Mode",
                titleKey: "Store demo app lock",
                detailKey: "Locks the device to the demo app. Combine with other demo flags for full store-demo behaviour."),
        SBTweak(key: "SBAllowsTestingStoreDemoMode", domain: .globalPreferences, group: "Demo Mode",
                titleKey: "Allow testing store demo mode",
                detailKey: "Permits SpringBoard's store-demo code paths to run."),
        SBTweak(key: "SBMenuBarDemoMode", domain: .globalPreferences, group: "Demo Mode",
                titleKey: "Menu bar demo mode",
                detailKey: "Enables a menu-bar demo mode (iPad). Numeric value.",
                slider: SBSliderSpec(minValue: 0, maxValue: 3, defaultValue: 0, step: 1, unitKey: "", secondsMultiplier: 1)),
        SBTweak(key: "StoreDemoMode", domain: .demoSettings, group: "Demo Mode",
                titleKey: "Store demo mode",
                detailKey: "Turns Apple Store demo mode on. May lock the Home Screen and delete web clips on reboot."),
        SBTweak(key: "LockIcons", domain: .demoSettings, group: "Demo Mode",
                titleKey: "Lock Home Screen icons",
                detailKey: "While demo mode is on, prevents rearranging or editing Home Screen icons."),
        SBTweak(key: "FProgramNumber", domain: .demoSettings, group: "Demo Mode",
                titleKey: "Demo program number",
                detailKey: "Demo program ID (numeric).",
                slider: SBSliderSpec(minValue: 0, maxValue: 99, defaultValue: 0, step: 1, unitKey: "", secondsMultiplier: 1)),
        SBTweak(key: "NanoPressDemoMode", domain: .demoSettings, group: "Demo Mode",
                titleKey: "Nano press demo mode",
                detailKey: "Apple Watch press/demo mode. iOS 27 only.",
                minOSMajor: 27),
        SBTweak(key: "SBDisallowGlassButtons", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disallow glass buttons",
                detailKey: "Stops SpringBoard buttons from using the Liquid Glass material."),
        SBTweak(key: "SBDisallowGlassLockScreen", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disallow glass on the Lock Screen",
                detailKey: "Turns off the Liquid Glass treatment across the Lock Screen."),
        // Animations
        SBTweak(key: "SBDisableSnapshots", domain: .globalPreferences, group: "Animations",
                titleKey: "Disable app snapshots",
                detailKey: "Stops SpringBoard from taking the App Switcher preview snapshots when you leave an app."),
        SBTweak(key: "SBDisableIconFlyInAnimation", domain: .globalPreferences, group: "Animations",
                titleKey: "Disable icon fly-in animation",
                detailKey: "Skips the animation of Home Screen icons flying in after unlocking or closing an app."),
        // Experimental (iOS 27.3 keys — available to every user to try)
        SBTweak(key: "SBForceAllAppsToSupportLimitedResizing", domain: .globalPreferences, group: "Experimental",
                titleKey: "Force all apps to support limited resizing",
                detailKey: "Lets every app be resized into the new limited window sizes, even apps that do not opt in."),
        SBTweak(key: "SBForceButterfly", domain: .globalPreferences, group: "Experimental",
                titleKey: "Force Butterfly",
                detailKey: "Forces the internal “Butterfly” layout mode on."),
        SBTweak(key: "SBHomeScreenShowsSearchButton", domain: .globalPreferences, group: "Spotlight",
                titleKey: "Show Home Screen search button",
                detailKey: "Shows the Search button above the dock on the Home Screen."),
        SBTweak(key: "SBHorizontalReachabilityEnabledIfSupported", domain: .globalPreferences, group: "Gestures",
                titleKey: "Horizontal Reachability",
                detailKey: "Enables horizontal Reachability on devices that support it."),
        SBTweak(key: "SBRequireFreshTouch", domain: .globalPreferences, group: "Experimental",
                titleKey: "Require fresh touch",
                detailKey: "Requires a new, fresh touch before certain gestures are recognized."),
        SBTweak(key: "SBShowHingeAngleHUD", domain: .globalPreferences, group: "Developer",
                titleKey: "Show hinge angle HUD",
                detailKey: "Shows a developer overlay with the device hinge angle (foldable hardware)."),
        SBTweak(key: "CornerPocket", domain: .globalPreferences, group: "Experimental",
                titleKey: "Corner Pocket",
                detailKey: "Writes the undocumented CornerPocket flag to SpringBoard as a dictionary ({ Enabled = true }). Experimental — test whether it has any effect on your build. Refresh SpringBoard after applying.",
                onValue: ["Enabled": true]),
        SBTweak(key: "SBSystemApertureEdgeInsets", domain: .globalPreferences, group: "Experimental",
                titleKey: "System aperture edge insets",
                detailKey: "Experimental — the Dynamic Island's edge insets. iOS normally computes this at runtime, so a typed value may be ignored. Format: {top, left, bottom, right}. Leave empty to remove. Refresh SpringBoard after applying.",
                textField: true,
                placeholderKey: "{top, left, bottom, right}"),
        SBTweak(key: "SBSystemApertureFrames", domain: .globalPreferences, group: "Experimental",
                titleKey: "System aperture frames",
                detailKey: "Experimental — the Dynamic Island's frame. iOS normally derives this from the hardware cutout, so a typed value may be ignored. Format: {{x, y}, {w, h}}. Leave empty to remove. Refresh SpringBoard after applying.",
                textField: true,
                placeholderKey: "{{x, y}, {w, h}}"),
        // Developer
        SBTweak(key: "BKDigitizerVisualizeTouches", domain: .backboardd, group: "Developer",
                titleKey: "Visualize touches",
                detailKey: "Shows on-screen touch points system-wide (backboardd)."),
        SBTweak(key: "BKHideAppleLogoOnLaunch", domain: .backboardd, group: "Developer",
                titleKey: "Hide Apple logo on launch",
                detailKey: "Hides the Apple logo shown during boot/launch (backboardd)."),
        SBTweak(key: "MetalForceHudEnabled", domain: .globalPreferences, group: "Developer",
                titleKey: "Metal performance HUD",
                detailKey: "Forces the Metal performance overlay on apps that render with Metal."),
        SBTweak(key: "AccessoryDeveloperEnabled", domain: .globalPreferences, group: "Developer",
                titleKey: "Accessory developer mode",
                detailKey: "Enables the accessory developer options."),
        SBTweak(key: "SBLandscapeOverrideEnabled", domain: .globalPreferences, group: "Display",
                titleKey: "Force landscape override",
                detailKey: "Forces SpringBoard to allow landscape orientation on devices that normally stay portrait."),
        SBTweak(key: "BKDigitizerVisualizeHitTestRegions", domain: .backboardd, group: "Developer",
                titleKey: "Visualize hit-test regions",
                detailKey: "Outlines touch hit-test regions on screen system-wide (backboardd)."),
        SBTweak(key: "BKVisualizeMousePointer", domain: .backboardd, group: "Developer",
                titleKey: "Visualize mouse pointer",
                detailKey: "Shows a debug overlay for the mouse/trackpad pointer (backboardd)."),
        SBTweak(key: "BKShowBuildNumber", domain: .backboardd, group: "Developer",
                titleKey: "Show build number",
                detailKey: "Shows the iOS build number overlaid on screen (backboardd)."),
        // Wi-Fi
        SBTweak(key: "ShowWiFiAwareUI", domain: .wifiUI, group: "Wi-Fi",
                titleKey: "Show Wi-Fi Aware UI",
                detailKey: "Reveals the hidden Wi-Fi Aware interface in Settings."),
        SBTweak(key: "ShowWiFiUI", domain: .wifiUI, group: "Wi-Fi",
                titleKey: "Show Wi-Fi UI",
                detailKey: "Reveals additional hidden Wi-Fi interface options in Settings.",
                onValue: "true"),
        // Spotlight search
        SBTweak(key: "SBSearchDisabledShortcuts", domain: .globalPreferences, group: "Spotlight",
                titleKey: "Disable Spotlight shortcuts",
                detailKey: "Turns off suggested app shortcuts in Spotlight search.",
                onValue: true),
        SBTweak(key: "SBSearchDisabledDomains", domain: .globalPreferences, group: "Spotlight",
                titleKey: "Disable Spotlight search domains",
                detailKey: "Excludes certain result categories from Spotlight search.",
                onValue: true),
        // Memory / debugging
        SBTweak(key: "SBDisableAutomaticMallocStackLogging", domain: .globalPreferences, group: "Developer",
                titleKey: "Disable malloc stack logging",
                detailKey: "Stops SpringBoard from auto-recording memory allocation stacks (a debugging aid).",
                onValue: true),
        SBTweak(key: "SBEnableDynamicJetsamLimits", domain: .globalPreferences, group: "Developer",
                titleKey: "Dynamic Jetsam memory limits",
                detailKey: "Lets SpringBoard vary per-app memory (Jetsam) limits dynamically.",
                onValue: true),
        // Alerts — suppress specific system alerts (global flags; off removes the key).
        SBTweak(key: "SBSupressAlertsForKeynote", domain: .globalPreferences, group: "Alerts",
                titleKey: "Suppress alerts during Keynote",
                detailKey: "Hides system alerts while a Keynote presentation is running.",
                onValue: true),
        SBTweak(key: "SBSuppressNoSimAlert", domain: .globalPreferences, group: "Alerts",
                titleKey: "Suppress \u{201C}No SIM\u{201D} alert",
                detailKey: "Stops the \u{201C}No SIM Card Installed\u{201D} alert from appearing.",
                onValue: true),
        // Writable SpringBoard feature flags read from standardUserDefaults
        // (com.apple.springboard), from SBHardwareButtonHintDropletViewController /
        // SBBannerAuthority / SBApplicationShortcutStore in SpringBoard 26.1.
        SBTweak(key: "SBHardwareButtonHintDropletsEnabled", domain: .globalPreferences, group: "Hardware Buttons",
                titleKey: "Hardware button hint droplets",
                detailKey: "Shows the hint droplets near the hardware buttons (e.g. Action button / Camera Control)."),
        SBTweak(key: "SBHardwareButtonHintDropletsAlwaysVisibleInSnapshots", domain: .globalPreferences, group: "Hardware Buttons",
                titleKey: "Keep button hints in screenshots",
                detailKey: "Keeps the hardware-button hint droplets visible in snapshots and screenshots."),
        SBTweak(key: "SBAllowNotificationsDuringScreenSharing", domain: .globalPreferences, group: "Notifications",
                titleKey: "Allow notifications while screen sharing",
                detailKey: "Shows notification banners even while the screen is being shared or recorded."),
        SBTweak(key: "SBSuppressAppShortcutTruncation", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Don\u{2019}t truncate Quick Action titles",
                detailKey: "Stops SpringBoard from truncating long titles in the Home Screen Quick Actions menu."),
        // From SpringBoardFoundation (SBLocalDefaults / SBFMobileKeyBag). SpringBoard
        // migrates SBShowInternalWidgets into com.apple.chronod/showInternalWidgets on
        // launch, so that durable key is targeted directly.
        SBTweak(key: "showInternalWidgets", domain: .chronod, group: "Developer",
                titleKey: "Show internal widgets",
                detailKey: "Enables internal and debug widgets in the widget gallery."),
        SBTweak(key: "SBOnenessUnlockPrototyping", domain: .globalPreferences, group: "Developer",
                titleKey: "Oneness unlock prototyping",
                detailKey: "Internal unlock-flow prototyping flag from SpringBoardFoundation; effect is gated to internal builds.",
                internalOnly: true),
        // --- SpringBoardFoundation bound defaults (BSAbstractDefaultDomain
        // _bindProperty:withDefaultKey:) persisting to com.apple.springboard. ---
        // Home Screen
        SBTweak(key: "SBUseFlatIconsEverywhere", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Use flat icons everywhere",
                detailKey: "Forces flat (non-glass) icon rendering across the Home Screen."),
        SBTweak(key: "SBDisableParallax", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable wallpaper parallax",
                detailKey: "Turns off the parallax motion effect on the wallpaper and icons."),
        SBTweak(key: "SBDisableParallaxOnPageControl", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable parallax on page dots",
                detailKey: "Turns off the parallax effect on the Home Screen page dots."),
        SBTweak(key: "SBDisableDockSpecular", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable dock highlight",
                detailKey: "Removes the specular glass highlight on the dock."),
        SBTweak(key: "SBDisableFolderSpecular", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable folder highlight",
                detailKey: "Removes the specular glass highlight on folders."),
        SBTweak(key: "SBDisableWidgetSpecular", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable widget highlight",
                detailKey: "Removes the specular glass highlight on widgets."),
        // Hardware Buttons
        SBTweak(key: "SBDisableHomeButton", domain: .globalPreferences, group: "Hardware Buttons",
                titleKey: "Disable Home button",
                detailKey: "Disables the Home button. Use with caution on devices that rely on it."),
        SBTweak(key: "SBDisableHomeButtonDoublePress", domain: .globalPreferences, group: "Hardware Buttons",
                titleKey: "Disable Home double-press",
                detailKey: "Turns off the double-press Home button shortcut."),
        // Gestures
        SBTweak(key: "SBUseSystemGestures", domain: .globalPreferences, group: "Gestures",
                titleKey: "Enable system gestures",
                detailKey: "Enables the system edge and multitasking gestures."),
        // Lock Screen
        SBTweak(key: "SBHideNotifications", domain: .globalPreferences, group: "Lock Screen",
                titleKey: "Hide Lock Screen notifications",
                detailKey: "Hides notifications on the Lock Screen."),
        SBTweak(key: "SBShowLegalTextOnLockScreen", domain: .globalPreferences, group: "Lock Screen",
                titleKey: "Show legal text on Lock Screen",
                detailKey: "Shows regulatory/legal text on the Lock Screen."),
        // Camera
        SBTweak(key: "SBSimulateCaptureButtonUsingActionButton", domain: .globalPreferences, group: "Camera",
                titleKey: "Camera Control via Action button",
                detailKey: "Simulates the Camera Control button using the Action button."),
        SBTweak(key: "SBCaptureButtonEnableCameraPose", domain: .globalPreferences, group: "Camera",
                titleKey: "Camera Control pose",
                detailKey: "Enables the Camera Control pose feature."),
        // Power
        // Display
        SBTweak(key: "SBEnableVideoRotation", domain: .globalPreferences, group: "Display",
                titleKey: "Enable video rotation",
                detailKey: "Allows the screen to rotate during video playback."),
        // Notifications
        SBTweak(key: "SBBatteryWidgetAlwaysAvailable", domain: .globalPreferences, group: "Notifications",
                titleKey: "Battery widget always available",
                detailKey: "Keeps the battery widget available regardless of device support."),
        SBTweak(key: "SBNotificationCenterUseDuet", domain: .globalPreferences, group: "Notifications",
                titleKey: "Use Duet in Notification Center",
                detailKey: "Uses the Duet suggestion engine inside Notification Center."),
        // Developer
        SBTweak(key: "SBShowInternalApps", domain: .globalPreferences, group: "Developer",
                titleKey: "Show internal apps",
                detailKey: "Reveals internal/hidden Apple system apps on the Home Screen."),
        // Experimental
        SBTweak(key: "SBPlaySoundOnDeviceWake", domain: .globalPreferences, group: "Experimental",
                titleKey: "Play sound on wake",
                detailKey: "Plays a sound each time the device wakes."),
        // --- Additional iOS 27 SpringBoard keys (sb27-keys) ---
        SBTweak(key: "SBHomeLargeIcons", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Large app icons",
                detailKey: "Uses the larger default icon size on the Home Screen."),
        SBTweak(key: "SBDisableLiveIcons", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable live icons",
                detailKey: "Stops live icon updates (such as Clock and Calendar) on the Home Screen."),
        SBTweak(key: "SBEnableHomeScreenWallpaperDimming", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Dim Home Screen wallpaper",
                detailKey: "Darkens the wallpaper behind the Home Screen icons."),
        SBTweak(key: "SBHomeSidebarIsPinned", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Pin Home Screen sidebar (iPad)",
                detailKey: "Keeps the iPad Home Screen sidebar pinned open."),
        SBTweak(key: "SBAppLibraryInDockEnabled", domain: .globalPreferences, group: "Home Screen",
                titleKey: "App Library in dock (iPad)",
                detailKey: "Shows the App Library button in the iPad dock."),
        SBTweak(key: "SBDisableIdleSleep", domain: .globalPreferences, group: "Power",
                titleKey: "Never sleep",
                detailKey: "Stops the screen from auto-locking or sleeping on idle. Can increase battery drain and burn-in risk."),
        SBTweak(key: "SBAllowScreenLongevityAutoDim", domain: .globalPreferences, group: "Power",
                titleKey: "Screen longevity auto-dim",
                detailKey: "Allows the display to auto-dim for screen longevity after the dim interval."),
        SBTweak(key: "SBLowBatteryLevel", domain: .globalPreferences, group: "Power",
                titleKey: "Low battery warning level",
                detailKey: "Battery percentage at which the low-battery alert appears.",
                slider: SBSliderSpec(minValue: 0, maxValue: 100, defaultValue: 20, step: 1, unitKey: "%", secondsMultiplier: 1)),
        SBTweak(key: "SBMainDisplayDarkeningPercentage", domain: .globalPreferences, group: "Display",
                titleKey: "Extra screen dimming",
                detailKey: "Darkens the whole display below the normal minimum brightness. Experimental.",
                slider: SBSliderSpec(minValue: 0, maxValue: 0.9, defaultValue: 0, step: 0.05, unitKey: "", secondsMultiplier: 1, isFloat: true)),
        // --- iOS 27.3 DesignLibrary glass tuning (com.apple.SwiftUI, read via global domain) ---
        SBTweak(key: "SolariumUseDisplayAngle", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Use display angle for glass",
                detailKey: "Adjusts Liquid Glass reflections using the display angle."),
        SBTweak(key: "SolariumDisableOuterRefraction", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disable outer refraction",
                detailKey: "Removes the outer edge refraction on Liquid Glass surfaces."),
        SBTweak(key: "SolariumTintMask", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Glass tint mask",
                detailKey: "Applies the Liquid Glass tint mask."),
        SBTweak(key: "SolariumForceEnhancedSpeculars", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Force enhanced speculars",
                detailKey: "Forces the enhanced specular highlights on Liquid Glass."),
        SBTweak(key: "SolariumForceIntelligence", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Force glass intelligence",
                detailKey: "Forces the adaptive (intelligent) Liquid Glass behavior."),
        SBTweak(key: "SolariumIncreasedDiffusion", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Increased glass diffusion",
                detailKey: "Increases the diffusion and blur of Liquid Glass."),
        SBTweak(key: "SolariumHierarchicalStyle", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Hierarchical glass style",
                detailKey: "Uses the hierarchical Liquid Glass style."),
        SBTweak(key: "SolariumHighlightWhite", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Glass white highlight",
                detailKey: "Strength of the white highlight on Liquid Glass.",
                slider: SBSliderSpec(minValue: 0, maxValue: 1, defaultValue: 0, step: 0.05, unitKey: "", secondsMultiplier: 1, isFloat: true)),
        SBTweak(key: "SolariumBackgroundFilter", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Glass background filter",
                detailKey: "Background filter mode for Liquid Glass. Experimental.",
                slider: SBSliderSpec(minValue: 0, maxValue: 4, defaultValue: 0, step: 1, unitKey: "", secondsMultiplier: 1)),
        SBTweak(key: "CalistogaLargeRefraction", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Large glass refraction",
                detailKey: "Uses the larger refraction for iOS 27.3 glass."),
        SBTweak(key: "CalistogaRegularClearer", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Clearer regular glass",
                detailKey: "Makes the regular Liquid Glass material clearer."),
        SBTweak(key: "CalistogaAllowLumaTracking", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Glass luma tracking",
                detailKey: "Lets Liquid Glass track background luminance."),
        SBTweak(key: "CalistogaPerceptualBackdropScale", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Perceptual backdrop scale",
                detailKey: "Scales the glass backdrop perceptually."),
        SBTweak(key: "CalistogaBackdropMarginIncludesBlur", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Backdrop margin includes blur",
                detailKey: "Includes the blur in the glass backdrop margin."),
        SBTweak(key: "CalistogaLowMemoryDevice", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Low-memory glass path",
                detailKey: "Forces the lighter low-memory Liquid Glass rendering path."),
        SBTweak(key: "CalistogaSidebarAccentOpacity", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Sidebar accent opacity",
                detailKey: "Accent opacity of the glass sidebar.",
                slider: SBSliderSpec(minValue: 0, maxValue: 1, defaultValue: 0, step: 0.05, unitKey: "", secondsMultiplier: 1, isFloat: true)),
        SBTweak(key: "CalistogaCameraGlass", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Camera glass style",
                detailKey: "Liquid Glass style used in the Camera. Experimental.",
                slider: SBSliderSpec(minValue: 0, maxValue: 4, defaultValue: 0, step: 1, unitKey: "", secondsMultiplier: 1)),
        SBTweak(key: "CalistogaKeyboardGlass", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Keyboard glass style",
                detailKey: "Liquid Glass style used by the keyboard. Experimental.",
                slider: SBSliderSpec(minValue: 0, maxValue: 4, defaultValue: 0, step: 1, unitKey: "", secondsMultiplier: 1)),
        // --- iOS 27.3 Control Center icon layout (ChronoUIServices) ---
        SBTweak(key: "ControlIconViewBaselineAlignment", domain: .globalPreferences, group: "Control Center",
                titleKey: "Icon baseline alignment",
                detailKey: "Aligns Control Center icon glyphs to the baseline."),
        SBTweak(key: "ControlIconViewTextlineAlignment", domain: .globalPreferences, group: "Control Center",
                titleKey: "Icon text-line alignment",
                detailKey: "Aligns Control Center icon glyphs to the text line."),
        SBTweak(key: "ControlIconViewVerticalOffset", domain: .globalPreferences, group: "Control Center",
                titleKey: "Icon vertical offset",
                detailKey: "Moves the Control Center icon glyphs up or down.",
                slider: SBSliderSpec(minValue: -20, maxValue: 20, defaultValue: 0, step: 1, unitKey: "pt", secondsMultiplier: 1, isFloat: true)),
        SBTweak(key: "ControlIconViewFontWeight", domain: .globalPreferences, group: "Control Center",
                titleKey: "Icon font weight",
                detailKey: "Weight of the Control Center icon glyphs, 0 (light) to 1 (bold).",
                slider: SBSliderSpec(minValue: 0, maxValue: 1, defaultValue: 0.5, step: 0.05, unitKey: "", secondsMultiplier: 1, isFloat: true)),
        SBTweak(key: "forceSubdued", domain: .globalPreferences, group: "Control Center",
                titleKey: "Subdued widget rendering",
                detailKey: "Forces the subdued (dimmed) rendering for Control Center widgets."),
        // --- iOS 27.3 Lock Screen complications (ChronoUIServices) ---
        SBTweak(key: "showComplicationDataWhenPasscodeLocked", domain: .globalPreferences, group: "Lock Screen",
                titleKey: "Show widget data when locked",
                detailKey: "Shows Control Center and widget complication data even while the device is passcode-locked."),
        // --- iOS 27.3 glass diagnostics (com.apple.SwiftUI via global domain) — debug/internal, may have no visible effect on public builds ---
        SBTweak(key: "SolariumLiveTuning", domain: .globalPreferences, group: "Glass Debug",
                titleKey: "Live glass tuning",
                detailKey: "Enables DesignLibrary live glass tuning. Internal-install only \u{2014} usually has no effect on public builds."),
        SBTweak(key: "GlassVisualWarnings", domain: .globalPreferences, group: "Glass Debug",
                titleKey: "Glass visual warnings",
                detailKey: "Shows Liquid Glass visual-warning overlays. Debug feature."),
        SBTweak(key: "GlassVisualDebug", domain: .globalPreferences, group: "Glass Debug",
                titleKey: "Glass visual debug mode",
                detailKey: "Liquid Glass visual debug mode. Debug feature; expects a mode string.",
                textField: true, placeholderKey: "Debug mode"),
        // --- iOS 27.3 Control Center diagnostics (com.apple.chronod via global domain) — debug/test, may have no visible effect ---
        SBTweak(key: "EnableDebugLabels", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Debug labels",
                detailKey: "Shows Control Center debug labels. Debug feature."),
        SBTweak(key: "debugSnapshotViewClient", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Debug snapshot client",
                detailKey: "Debugs the Control Center snapshot view client. Debug feature."),
        SBTweak(key: "debugPreferStaticClientSnapshots", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Prefer static snapshots",
                detailKey: "Prefers static client snapshots in Control Center. Debug feature."),
        SBTweak(key: "EmulateFallbackTreatment", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Emulate fallback treatment",
                detailKey: "Emulates the Control Center fallback rendering treatment. Debug feature."),
        SBTweak(key: "DebugRenderBoxSurfaces", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Render box surfaces",
                detailKey: "Draws debug box surfaces in Control Center rendering. Debug feature."),
        SBTweak(key: "SignpostOnEveryLiveMode", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Signpost every live mode",
                detailKey: "Emits an os_signpost on every Control Center live mode. Debug/logging feature."),
        SBTweak(key: "EnableMemoryStressTestingWithGaspar", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Memory stress testing",
                detailKey: "Runs Control Center memory stress testing (Gaspar). May hurt performance and battery."),
        SBTweak(key: "widgetRenderer", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Widget renderer",
                detailKey: "Selects the Control Center widget renderer. Debug feature; expects a renderer name.",
                textField: true, placeholderKey: "Renderer"),
        SBTweak(key: "ControlIconViewImageScale", domain: .globalPreferences, group: "Control Center Debug",
                titleKey: "Icon image scale",
                detailKey: "Scale for Control Center icon images. Expects a scale value string.",
                textField: true, placeholderKey: "Scale"),
        // --- iOS 27.3 Photos / Phone / Calling / SystemStatus keys ---
        SBTweak(key: "PhotosDiagnosticsDisabled", domain: .preferences, group: "Photos",
                titleKey: "Disable Photos diagnostics",
                detailKey: "Turns off the Photos diagnostics logging switch."),
        SBTweak(key: "OverrideLocationAppOrGeneral", domain: .preferences, group: "Photos",
                titleKey: "Location override",
                detailKey: "Overrides whether Photos location uses the app or the General setting.",
                textField: true, placeholderKey: "App or General"),
        SBTweak(key: "IncludeScreenshots", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Include Screenshots",
                detailKey: "Includes screenshots in the main Photos library."),
        SBTweak(key: "IncludeSharedWithYou", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Include Shared with You",
                detailKey: "Includes Shared with You items in the library."),
        SBTweak(key: "IncludeFromMyMac", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Include from My Mac",
                detailKey: "Includes items synced from your Mac."),
        SBTweak(key: "sharedAlbumShowCommentBadges", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Shared album comment badges",
                detailKey: "Shows comment badges on shared albums."),
        SBTweak(key: "PXInternalUIDisabled", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Disable internal Photos UI",
                detailKey: "Hides the Photos internal (debug) UI."),
        SBTweak(key: "allPhotosAspectFit", domain: .mobileSlideshow, group: "Photos",
                titleKey: "All Photos aspect fit",
                detailKey: "Fits items to aspect ratio in the All Photos grid."),
        SBTweak(key: "allPhotosAspectFitInCompact", domain: .mobileSlideshow, group: "Photos",
                titleKey: "All Photos aspect fit (compact)",
                detailKey: "Aspect-fits the All Photos grid in compact width."),
        SBTweak(key: "photosGridAspectFit", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Photos grid aspect fit",
                detailKey: "Fits items to aspect ratio in the photos grid."),
        SBTweak(key: "photosGridAspectFitInCompact", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Photos grid aspect fit (compact)",
                detailKey: "Aspect-fits the photos grid in compact width."),
        SBTweak(key: "didShowCurationFooter", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Curation footer shown",
                detailKey: "Marks the curation footer as already shown."),
        SBTweak(key: "didShowCompletedCurationFooterAnimation", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Curation footer animation shown",
                detailKey: "Marks the completed-curation footer animation as shown."),
        SBTweak(key: "curatedLibraryZoomLevel", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Curated library zoom level",
                detailKey: "Zoom level for the curated library view.",
                textField: true, placeholderKey: "Zoom level", numericField: true),
        SBTweak(key: "allPhotosColumns", domain: .mobileSlideshow, group: "Photos",
                titleKey: "All Photos columns",
                detailKey: "Number of columns in the All Photos grid.",
                textField: true, placeholderKey: "Columns", numericField: true),
        SBTweak(key: "allPhotosLibraryPreferredIndividualItemsColumns", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Library item columns",
                detailKey: "Preferred individual-item columns in the library.",
                textField: true, placeholderKey: "Columns", numericField: true),
        SBTweak(key: "photosGridColumns", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Photos grid columns",
                detailKey: "Number of columns in the photos grid.",
                textField: true, placeholderKey: "Columns", numericField: true),
        SBTweak(key: "photosGridPreferredIndividualItemsColumns", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Grid item columns",
                detailKey: "Preferred individual-item columns in the grid.",
                textField: true, placeholderKey: "Columns", numericField: true),
        SBTweak(key: "searchPreferredIndividualItemsColumns", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Search item columns",
                detailKey: "Preferred individual-item columns in search.",
                textField: true, placeholderKey: "Columns", numericField: true),
        SBTweak(key: "lastRadarPromptAnsweredQuestionCount", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Radar prompt answered count",
                detailKey: "Number of answered questions in the last feedback prompt.",
                textField: true, placeholderKey: "Count", numericField: true),
        SBTweak(key: "infoPanelLastSnappedWidgetIdentifier", domain: .mobileSlideshow, group: "Photos",
                titleKey: "Info panel last widget",
                detailKey: "Identifier of the last snapped info-panel widget.",
                textField: true, placeholderKey: "Identifier"),
        SBTweak(key: "PhoneLayout", domain: .mobilePhone, group: "Phone",
                titleKey: "Phone layout",
                detailKey: "Layout mode for the Phone app.",
                textField: true, placeholderKey: "Layout", numericField: true),
        SBTweak(key: "TapRecentsToCall", domain: .mobilePhone, group: "Phone",
                titleKey: "Tap Recents to call",
                detailKey: "Tapping a recent entry places the call directly."),
        SBTweak(key: "wantsDataLoadingWithNoUI", domain: .mobilePhone, group: "Phone",
                titleKey: "Load data without UI",
                detailKey: "Loads Phone data without showing its UI."),
        SBTweak(key: "PhoneAppSafeModeEnabled", domain: .mobilePhone, group: "Phone",
                titleKey: "Phone safe mode",
                detailKey: "Runs the Phone app in safe mode."),
        SBTweak(key: "WantsDebugForceRecentsCrash", domain: .mobilePhone, group: "Phone",
                titleKey: "Force Recents crash (debug)",
                detailKey: "Debug: forces a crash in Recents. Internal use."),
        SBTweak(key: "DidFinishLoadingContent", domain: .mobilePhone, group: "Phone",
                titleKey: "Finished loading content",
                detailKey: "Marks Phone content as finished loading."),
        SBTweak(key: "WantsKeypadDebug", domain: .mobilePhone, group: "Phone",
                titleKey: "Keypad debug",
                detailKey: "Debug: shows keypad debug labels. Internal use."),
        SBTweak(key: "WifiCallingCallFailureAlertShowCount", domain: .mobilePhone, group: "Phone",
                titleKey: "Wi-Fi calling alert count",
                detailKey: "How many times the Wi-Fi calling failure alert has shown.",
                textField: true, placeholderKey: "Count", numericField: true),
        SBTweak(key: "filterUnknownCallersAsNewCallers", domain: .telephonyUtilities, group: "Phone",
                titleKey: "Filter unknown callers as new",
                detailKey: "Treats unknown callers as new callers when filtering."),
        SBTweak(key: "DebugAllowedHandle", domain: .telephonyUtilities, group: "Phone",
                titleKey: "Debug allowed handle",
                detailKey: "Debug: an allowed call handle. Internal use.",
                textField: true, placeholderKey: "Handle"),
        SBTweak(key: "maxJunkLevel", domain: .telephonyUtilities, group: "Phone",
                titleKey: "Max junk level",
                detailKey: "Junk-call filtering threshold.",
                textField: true, placeholderKey: "Level", numericField: true),
        SBTweak(key: "BusinessConnectCallingDisabled", domain: .telephonyUtilities, group: "Phone",
                titleKey: "Disable Business Connect calling",
                detailKey: "Disables Business Connect calling (1 to disable).",
                textField: true, placeholderKey: "0 or 1", numericField: true),
        SBTweak(key: "showSubscriptionList", domain: .telephonyPreferences, group: "Phone",
                titleKey: "Show subscription list",
                detailKey: "Shows the carrier subscription list."),
        SBTweak(key: "ContinuityCaptureDisabled", domain: .cameraCapture, group: "Phone",
                titleKey: "Disable Continuity Capture",
                detailKey: "Disables Continuity Capture during calls."),
        SBTweak(key: "SBSensitiveUIEnabled", domain: .globalPreferences, group: "Phone",
                titleKey: "Sensitive UI during calls",
                detailKey: "Allows sensitive UI during calls instead of hiding it."),
        SBTweak(key: "cloudKitEnabled", domain: .callHistory, group: "Call History",
                titleKey: "Call history iCloud sync",
                detailKey: "Enables iCloud sync for call history."),
        SBTweak(key: "keepCallsTimeIntervalType", domain: .callHistory, group: "Call History",
                titleKey: "Keep calls interval",
                detailKey: "How long call history is kept (interval type).",
                textField: true, placeholderKey: "Type", numericField: true),
        SBTweak(key: "enableTTR", domain: .preferences, group: "Settings",
                titleKey: "Enable Tap to Radar",
                detailKey: "Enables the Tap-to-Radar diagnostics shortcut."),
        SBTweak(key: "PSCoreSpolightSkipInternalManifests", domain: .preferences, group: "Settings",
                titleKey: "Skip internal Spotlight manifests",
                detailKey: "Skips internal manifests during Settings Spotlight indexing."),
    ] + SBProfileCatalog.tweaks + StatusBarPreferenceCatalog.tweaks + ControlCenterPreferences.visibilityTweaks

    /// SpringBoard does not pick up its bound-default keys from
    /// `.GlobalPreferences.plist` on iOS 27+, so SB* glass tweaks mirror their
    /// writes into `com.apple.springboard` (direct plist write via Terminus).
    /// Whether that file is writable from a sandboxed app on iOS 27+ is
    /// unverified; Apply attempts it, verifies by reading back, and reports
    /// failure instead of assuming. This flag only drives the UI warning.
    static var springboardWritesExpectedToStick: Bool {
        !ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }

    /// Every catalog tweak is shown so the SpringBoard-domain switches can be
    /// tested on iOS 27 too; `springboardWritesExpectedToStick` only drives
    /// the UI warning and no longer gates any write.
    static var availableTweaks: [SBTweak] {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        return tweaks.filter { ($0.minOSMajor ?? 0) <= major && ($0.maxOSMajor ?? Int.max) >= major }
    }

    static var availableGroups: [String] {
        let active = Set(availableTweaks.map(\.group))
        return groups.filter { active.contains($0) }
    }

    static func availableTweaks(for domains: Set<PlistDomain>) -> [SBTweak] {
        availableTweaks.filter { domains.contains($0.domain) }
    }

    static func availableGroups(for domains: Set<PlistDomain>) -> [String] {
        let active = Set(availableTweaks(for: domains).map(\.group))
        return groups.filter { active.contains($0) }
    }

    static func tweaks(in group: String, domains: Set<PlistDomain>) -> [SBTweak] {
        availableTweaks(for: domains).filter { $0.group == group }
    }

    static func tweaks(in group: String) -> [SBTweak] {
        availableTweaks.filter { $0.group == group }
    }

    static func tweaks(for domain: PlistDomain) -> [SBTweak] {
        availableTweaks.filter { $0.domain == domain }
    }
}

@MainActor
final class SpringBoardModel: ObservableObject {
    /// Desired on/off state per key, seeded from disk.
    @Published var state: [String: Bool] = [:]
    /// Desired slider value (in the tweak's own units) per slider-tweak key.
    @Published var sliderValues: [String: Double] = [:]
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var loaded = false
    /// Set when an apply succeeded, so the view can offer a respring.
    @Published var suggestRespring = false

    private var baseline: [String: Bool] = [:]
    private var baselineSliders: [String: Double] = [:]
    /// Explicit-default bool keys that are not yet present on disk, so Apply
    /// writes them even when the toggle still shows the default value.
    /// Three-state values for explicit tri-state keys: "unset" / "true" / "false".
    @Published var explicitState: [String: String] = [:]
    private var baselineExplicit: [String: String] = [:]
    /// Free-text values per text-field tweak, seeded from disk.
    @Published var textValues: [String: String] = [:]
    private var baselineText: [String: String] = [:]

    var accessMethod: String { PlistStore.shared.accessMethod }
    var hasBackup: Bool { PlistDomain.allCases.contains { PlistStore.shared.hasBackup($0) } }

    func hasBackup(for domains: Set<PlistDomain>, keys: Set<String>? = nil) -> Bool {
        guard let keys else { return domains.contains { PlistStore.shared.hasBackup($0) } }
        return backupKeys(for: editableTweaks(for: domains, keys: keys)).contains {
            PlistStore.shared.hasBackup($0.key, keys: $0.value)
        }
    }

    var dirty: Bool { state != baseline }

    private func editableTweaks(for domains: Set<PlistDomain>, keys: Set<String>?) -> [SBTweak] {
        SBCatalog.availableTweaks(for: domains).filter { tweak in
            keys?.contains(tweak.key)
                ?? (tweak.group != StatusBarPreferenceCatalog.group && !ControlCenterPreferences.groups.contains(tweak.group))
        }
    }

    private func backupKeys(for tweaks: [SBTweak]) -> [PlistDomain: Set<String>] {
        var result: [PlistDomain: Set<String>] = [:]
        for tweak in tweaks {
            for domain in [tweak.domain] + tweak.mirrorDomains {
                result[domain, default: []].formUnion([tweak.effectiveKey] + tweak.companionKeys)
            }
        }
        return result
    }

    func isDirty(for domains: Set<PlistDomain>, keys: Set<String>? = nil) -> Bool {
        editableTweaks(for: domains, keys: keys).contains { tweak in
            if tweak.textField {
                return (textValues[tweak.key] ?? "") != (baselineText[tweak.key] ?? "")
            }
            if tweak.explicitTriState {
                return (explicitState[tweak.key] ?? "unset") != (baselineExplicit[tweak.key] ?? "unset")
            }
            if state[tweak.key] != baseline[tweak.key] { return true }
            if tweak.slider != nil, state[tweak.key] == true,
               sliderValues[tweak.key] != baselineSliders[tweak.key] { return true }
            return false
        }
    }

    func load() async {
        guard !loaded else { return }
        await loadPreferences(SBCatalog.availableTweaks, replacing: true)
    }

    private func loadPreferences(_ tweaks: [SBTweak], replacing: Bool) async {
        let store = PlistStore.shared
        let byDomain = Dictionary(grouping: tweaks, by: \.domain)
        let (snapshot, sliders, texts, explicit): ([String: Bool], [String: Double], [String: String], [String: String]) = await Task.detached {
            var result: [String: Bool] = [:]
            var sliderResult: [String: Double] = [:]
            var textResult: [String: String] = [:]
            var explicitResult: [String: String] = [:]
            for (domain, domainTweaks) in byDomain {
                let dict = store.dictionary(for: domain)
                for tweak in domainTweaks {
                    if tweak.textField {
                        if tweak.numericField, let n = dict[tweak.effectiveKey] as? NSNumber {
                            textResult[tweak.key] = n.stringValue
                        } else {
                            textResult[tweak.key] = dict[tweak.effectiveKey] as? String ?? ""
                        }
                        continue
                    }
                    if tweak.explicitTriState {
                        if let v = dict[tweak.effectiveKey] as? Bool { explicitResult[tweak.key] = v ? "true" : "false" }
                        else { explicitResult[tweak.key] = "unset" }
                        continue
                    }
                    if let spec = tweak.slider {
                        result[tweak.key] = dict[tweak.effectiveKey] != nil
                        if let raw = dict[tweak.effectiveKey] as? NSNumber {
                            sliderResult[tweak.key] = (raw.doubleValue / spec.secondsMultiplier)
                                .clamped(spec.minValue, spec.maxValue)
                        } else {
                            sliderResult[tweak.key] = spec.defaultValue
                        }
                    } else if tweak.onValue != nil {
                        result[tweak.key] = dict[tweak.effectiveKey] != nil
                    } else {
                        result[tweak.key] = (dict[tweak.effectiveKey] as? Bool) ?? false
                    }
                }
            }
            return (result, sliderResult, textResult, explicitResult)
        }.value
        if replacing {
            state = snapshot
            baseline = snapshot
            explicitState = explicit
            baselineExplicit = explicit
            sliderValues = sliders
            baselineSliders = sliders
            textValues = texts
            baselineText = texts
        } else {
            state.merge(snapshot) { _, current in current }
            baseline.merge(snapshot) { _, current in current }
            explicitState.merge(explicit) { _, current in current }
            baselineExplicit.merge(explicit) { _, current in current }
            sliderValues.merge(sliders) { _, current in current }
            baselineSliders.merge(sliders) { _, current in current }
            for tweak in tweaks where tweak.textField {
                textValues[tweak.key] = texts[tweak.key]
                baselineText[tweak.key] = texts[tweak.key]
            }
        }
        loaded = true
        SamaeLog.shared.append("[springboard] loaded \(snapshot.count) toggles from system plists")
    }

    func apply(domains: Set<PlistDomain> = Set(PlistDomain.allCases), keys: Set<String>? = nil) async {
        guard !busy else { return }
        let selectedTweaks = editableTweaks(for: domains, keys: keys)
        busy = true
        busyTitle = L("Applying changes…")
        log = []
        let collector = LineCollector(tag: "springboard")
        let desired = state
        let base = baseline
        let desiredSliders = sliderValues
        let baseSliders = baselineSliders
        let desiredText = textValues
        let baseText = baselineText
        let desiredExplicit = explicitState
        let baseExplicit = baselineExplicit
        let store = PlistStore.shared
        let targetDomains = PlistDomain.allCases.filter { domains.contains($0) }

        let result: Result<(reboot: Bool, globalOff: Bool, reverted: Bool), Error> = await Task.detached(priority: .userInitiated) {
            do {
                // Only .GlobalPreferences is cached by cfprefsd across the whole
                // system and needs a full reboot; every other domain is picked
                // up by a SpringBoard restart. Track whether a global write
                // happened so Apply can suggest the lighter respring otherwise.
                var touchedGlobal = false
                // A GlobalPreferences key turned OFF this apply: cfprefsd re-flushes
                // its cached (old) value over a bare removal, so the UI must tell
                // the user to force-restart promptly rather than wait.
                var globalOff = false
                // Accumulate changes per domain first so a tweak can also mirror
                // its key into another domain (e.g. .globalPreferences) even when
                // that domain is iterated earlier.
                var perDomain: [PlistDomain: [String: Any?]] = [:]
                func stage(_ value: Any?, forKey key: String, in domain: PlistDomain) {
                    // updateValue keeps an explicit nil in the dictionary; a plain
                    // subscript assignment of nil would drop the key.
                    perDomain[domain, default: [:]].updateValue(value, forKey: key)
                }
                for domain in targetDomains {
                    for tweak in selectedTweaks where tweak.domain == domain {
                        let targets = [domain] + tweak.mirrorDomains
                        if tweak.textField {
                            guard (desiredText[tweak.key] ?? "") != (baseText[tweak.key] ?? "") else { continue }
                            let v = (desiredText[tweak.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            let value: Any?
                            if v.isEmpty {
                                value = Optional<Any>.none
                            } else if tweak.numericField, let n = Int(v) {
                                value = NSNumber(value: n)
                            } else {
                                value = v
                            }
                            for d in targets { stage(value, forKey: tweak.effectiveKey, in: d) }
                            continue
                        }
                        if tweak.explicitTriState {
                            let want = desiredExplicit[tweak.key] ?? "unset"
                            guard want != (baseExplicit[tweak.key] ?? "unset") else { continue }
                            let value: Any?
                            switch want {
                            case "true": value = true
                            case "false": value = false
                            default: value = Optional<Any>.none
                            }
                            for d in targets { stage(value, forKey: tweak.effectiveKey, in: d) }
                            continue
                        }
                        let toggleChanged = desired[tweak.key] != base[tweak.key]
                        let sliderChanged = tweak.slider != nil && desired[tweak.key] == true
                            && desiredSliders[tweak.key] != baseSliders[tweak.key]
                        guard toggleChanged || sliderChanged else { continue }
                        if desired[tweak.key] == true {
                            let value: Any?
                            if let spec = tweak.slider {
                                let minutes = (desiredSliders[tweak.key] ?? spec.defaultValue)
                                    .clamped(spec.minValue, spec.maxValue)
                                value = spec.isFloat
                                    ? (minutes * spec.secondsMultiplier)
                                    : Int((minutes * spec.secondsMultiplier).rounded())
                            } else {
                                value = tweak.onValue ?? true
                            }
                            for d in targets {
                                stage(value, forKey: tweak.effectiveKey, in: d)
                                for extra in tweak.companionKeys { stage(true, forKey: extra, in: d) }
                            }
                        } else {
                            // For a plain boolean toggle, write an explicit false
                            // instead of removing the key: cfprefsd caches the
                            // domain and re-flushes its old value over a bare
                            // removal, so an unambiguous false on disk survives the
                            // force-restart. Sliders / custom onValue keep removal,
                            // since false is not their "off".
                            let offValue: Any? = (tweak.slider == nil && tweak.onValue == nil)
                                ? false : Optional<Any>.none
                            for d in targets {
                                stage(offValue, forKey: tweak.effectiveKey, in: d)
                                for extra in tweak.companionKeys { stage(offValue, forKey: extra, in: d) }
                                if d == .globalPreferences { globalOff = true }
                            }
                        }
                    }
                }
                var reverted = false
                for domain in PlistDomain.allCases {
                    guard let changes = perDomain[domain], !changes.isEmpty else { continue }
                    if try store.write(domain, changes: changes, log: { collector.add($0) }) { reverted = true }
                    if domain == .globalPreferences { touchedGlobal = true }
                }
                return .success((touchedGlobal, globalOff, reverted))
            } catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value

        busy = false
        log = collector.snapshot
        switch result {
        case .success(let flags):
            for tweak in selectedTweaks {
                if tweak.textField {
                    baselineText[tweak.key] = desiredText[tweak.key] ?? ""
                    continue
                }
                if tweak.explicitTriState {
                    baselineExplicit[tweak.key] = desiredExplicit[tweak.key] ?? "unset"
                    continue
                }
                baseline[tweak.key] = desired[tweak.key]
                if tweak.slider != nil { baselineSliders[tweak.key] = desiredSliders[tweak.key] }
            }
            suggestRespring = true
            if flags.reverted {
                alertMessage = L("iOS wrote the old values back right after saving \u{2014} Refresh SpringBoard; if it keeps reverting, apply once more.")
            } else {
                alertMessage = L("Changes written. Refresh SpringBoard to apply them.")
            }
        case .failure(let error):
            suggestRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }

    func restoreOriginal(domains: Set<PlistDomain> = Set(PlistDomain.allCases), keys: Set<String>? = nil) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "springboard")
        let store = PlistStore.shared
        let scopedTweaks = keys.map { editableTweaks(for: domains, keys: $0) }
        let scopedKeys = scopedTweaks.map(backupKeys(for:))
        let targetDomains = PlistDomain.allCases.filter { domain in
            if let scopedKeys {
                guard let domainKeys = scopedKeys[domain] else { return false }
                return store.hasBackup(domain, keys: domainKeys)
            }
            return domains.contains(domain) && store.hasBackup(domain)
        }
        let result: Result<Bool, Error> = await Task.detached(priority: .userInitiated) {
            do {
                var touchedGlobal = false
                for domain in targetDomains {
                    _ = try store.restore(domain, keys: scopedKeys?[domain], log: { collector.add($0) })
                    if domain == .globalPreferences { touchedGlobal = true }
                }
                return .success(touchedGlobal)
            } catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        log = collector.snapshot
        switch result {
        case .success:
            if let scopedTweaks {
                await loadPreferences(scopedTweaks.filter { targetDomains.contains($0.domain) }, replacing: false)
            } else {
                loaded = false
                await load()
            }
            suggestRespring = true
            alertMessage = L("Original preferences restored. Refresh SpringBoard to apply.")
        case .failure(let error):
            suggestRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }

}

private extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, self)) }
}
