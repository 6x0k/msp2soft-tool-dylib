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

/// YES for moviestarplanet2.com and any of its subdomains.
FOUNDATION_EXPORT BOOL XbTweakHostIsMSP(NSString * _Nullable host);

/// Reads /var/mobile/Library/Preferences/com.6x0k.xbtweak.plist (or a copy
/// inside the app bundle). Never nil.
FOUNDATION_EXPORT NSDictionary<NSString *, id> *XbTweakPreferences(void);

FOUNDATION_EXPORT UIWindow * _Nullable XbTweakActiveWindow(void);
FOUNDATION_EXPORT UIViewController * _Nullable XbTweakTopViewController(void);

NS_ASSUME_NONNULL_END
