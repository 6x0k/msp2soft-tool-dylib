//
//  XbTweakCommon.h
//  6x0k Space — shared helpers for the tweak (resource lookup, logging, UI).
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Absolute directory that contains app.js / boot.js / d1.json / ...
/// Works for rootful (/Library/...), rootless (/var/jb/Library/...), and
/// sideloaded/TrollStore builds (scripts copied into the app bundle).
FOUNDATION_EXPORT NSString *XbTweakResourceRoot(void);

/// Absolute path of a bundled script/data file, or nil when missing.
FOUNDATION_EXPORT NSString * _Nullable XbTweakPathForResource(NSString *filename);

/// UTF-8 contents of a bundled script/data file, or nil when missing.
FOUNDATION_EXPORT NSString * _Nullable XbTweakTextForResource(NSString *filename);

/// Raw bytes of a resource: file on disk if present, otherwise the copy that
/// tools/gen-embedded.py embedded into the dylib. nil when neither exists.
FOUNDATION_EXPORT NSData * _Nullable XbTweakDataForResource(NSString *filename);

FOUNDATION_EXPORT void XbTweakLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

#pragma mark - Diagnostics

/// Writes to NSLog *and* appends to a log file that survives crashes
/// (NSTemporaryDirectory()/XbTweak.log). The previous run is kept as
/// XbTweak.prev.log, so a hard crash (SIGSEGV, jetsam) can still be inspected
/// after the app restarts.
FOUNDATION_EXPORT void XbTweakLogReset(void);
/// Marker for a coarse progress step ("STAGE webclient:viewDidLoad"). Used to
/// find the exact step a crash happened in.
FOUNDATION_EXPORT void XbTweakStage(NSString *name, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
/// Last `maxLines` lines of the current / previous run (empty string if none).
FOUNDATION_EXPORT NSString *XbTweakLogText(NSString * _Nullable which, NSUInteger maxLines);
FOUNDATION_EXPORT NSString *XbTweakLogPathForRun(NSString * _Nullable which);
/// YES when the previous run opened the fallback web client but never closed it
/// — i.e. the app most likely died while the client was up.
FOUNDATION_EXPORT BOOL XbTweakPreviousRunDiedInWebClient(void);

/// YES when the fallback web client should load *without* any tweak scripts.
/// Diagnostic switch: stored in NSUserDefaults (toggle via long-press) or as
/// `NoToolInClient` in the preferences plist.
FOUNDATION_EXPORT BOOL XbTweakPlainClientEnabled(void);
FOUNDATION_EXPORT void XbTweakSetPlainClientEnabled(BOOL enabled);

FOUNDATION_EXPORT void XbTweakInstallCrashHandler(void);

/// YES for moviestarplanet2.com and any of its subdomains.
FOUNDATION_EXPORT BOOL XbTweakHostIsMSP(NSString * _Nullable host);

/// Reads /var/mobile/Library/Preferences/com.6x0k.xbtweak.plist (or a copy
/// inside the app bundle). Never nil.
FOUNDATION_EXPORT NSDictionary<NSString *, id> *XbTweakPreferences(void);

FOUNDATION_EXPORT UIWindow * _Nullable XbTweakActiveWindow(void);
FOUNDATION_EXPORT UIViewController * _Nullable XbTweakTopViewController(void);

/// Marks a window as the tweak's own overlay so helper lookups never present
/// UI from it (and never treat it as "the app's key window").
FOUNDATION_EXPORT void XbTweakMarkOverlayWindow(UIWindow *window);
FOUNDATION_EXPORT BOOL XbTweakIsOverlayWindow(UIWindow *window);

NS_ASSUME_NONNULL_END
