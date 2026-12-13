//
//  XbTweakCommon.m
//  6x0k Space — shared helpers for the tweak.
//

#import "XbTweakCommon.h"
#import "XbTweakResources.h"

static NSString * const kXbPreferencesDomain = @"com.6x0k.xbtweak";

/// Rootless jailbreaks (Dopamine, palera1n rootless, XinaA15, ...) live below
/// /var/jb. Rootful jailbreaks do not. Detect once at runtime so the same
/// binary works on both.
static NSString *XbJailbreakPrefix(void) {
    static NSString *prefix = @"";
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        if ([fm fileExistsAtPath:@"/var/jb/Library/MobileSubstrate/DynamicLibraries"] ||
            [fm fileExistsAtPath:@"/var/jb/usr/lib/libsubstitute.dylib"] ||
            [fm fileExistsAtPath:@"/var/jb/usr/bin/dpkg"]) {
            prefix = @"/var/jb";
        }
    });
    return prefix;
}

NSString *XbTweakResourceRoot(void) {
    static NSString *root;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<NSString *> *candidates = [NSMutableArray array];

        NSString *env = NSProcessInfo.processInfo.environment[@"XBTWEAK_RESOURCES"];
        if (env.length > 0) {
            [candidates addObject:env];
        }

        NSString *jb = XbJailbreakPrefix();
        if (jb.length > 0) {
            [candidates addObject:[jb stringByAppendingPathComponent:@"Library/Application Support/XbTweak"]];
        }
        [candidates addObject:@"/Library/Application Support/XbTweak"];
        [candidates addObject:@"/var/mobile/Library/Application Support/XbTweak"];

        // Sandboxed apps can only read their own container on some jailbreaks.
        // Dropping the folder there (e.g. via Filza) works as a fallback.
        NSString *home = NSHomeDirectory();
        if (home.length > 0) {
            [candidates addObject:[home stringByAppendingPathComponent:@"Library/Application Support/XbTweak"]];
            [candidates addObject:[home stringByAppendingPathComponent:@"Documents/XbTweak"]];
        }

        // Sideloaded/TrollStore builds: the inject script copies the scripts
        // into the .app so no jailbreak path is needed.
        NSString *bundlePath = [NSBundle mainBundle].bundlePath;
        NSString *resPath = [NSBundle mainBundle].resourcePath;
        if (resPath.length > 0) {
            [candidates addObject:[resPath stringByAppendingPathComponent:@"XbTweak"]];
            [candidates addObject:[resPath stringByAppendingPathComponent:@"Resources/XbTweak"]];
        }
        if (bundlePath.length > 0) {
            [candidates addObject:[bundlePath stringByAppendingPathComponent:@"XbTweak"]];
        }

        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *candidate in candidates) {
            if ([fm fileExistsAtPath:[candidate stringByAppendingPathComponent:@"app.js"]]) {
                root = candidate;
                break;
            }
        }
        if (!root) {
            root = candidates.firstObject ?: @"";
        }
        XbTweakLog(@"resource root: %@", root);
    });
    return root;
}

NSString *XbTweakPathForResource(NSString *filename) {
    if (filename.length == 0) return nil;

    NSString *root = XbTweakResourceRoot();
    if (root.length > 0) {
        NSString *path = [root stringByAppendingPathComponent:filename];
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) return path;
    }

    // Last resort: the file ended up directly in the app bundle.
    return [[NSBundle mainBundle] pathForResource:[filename stringByDeletingPathExtension]
                                           ofType:[filename pathExtension]];
}

NSString *XbTweakTextForResource(NSString *filename) {
    NSData *data = XbTweakDataForResource(filename);
    if (!data) {
        XbTweakLog(@"missing resource: %@", filename);
        return nil;
    }
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) {
        XbTweakLog(@"%@ is not valid UTF-8", filename);
    }
    return text;
}

NSData *XbTweakDataForResource(NSString *filename) {
    if (filename.length == 0) return nil;

    // 1) real file (jailbreak install, or scripts dropped into the app bundle)
    NSString *path = XbTweakPathForResource(filename);
    if (path) {
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data.length > 0) return data;
        XbTweakLog(@"cannot read %@", path);
    }
    // 2) copy embedded into the dylib by tools/gen-embedded.py
    NSData *embedded = XbEmbeddedDataForResource(filename);
    if (embedded.length > 0) {
        XbTweakLog(@"using embedded %@ (%lu bytes)",
                   filename, (unsigned long)embedded.length);
        return embedded;
    }

    return nil;
}

void XbTweakLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[XbTweak] %@", message);
}

BOOL XbTweakHostIsMSP(NSString *host) {
    if (![host isKindOfClass:[NSString class]] || host.length == 0) return NO;
    NSString *h = host.lowercaseString;
    if ([h hasSuffix:@"."]) h = [h substringToIndex:h.length - 1];
    return [h isEqualToString:@"moviestarplanet2.com"] ||
           [h hasSuffix:@".moviestarplanet2.com"];
}

NSDictionary<NSString *, id> *XbTweakPreferences(void) {
    static NSDictionary<NSString *, id> *prefs;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        // Preference plists are *not* inside the rootless prefix; the shared
        // /var/mobile data directory stays where it is.
        [paths addObject:[@"/var/mobile/Library/Preferences"
                          stringByAppendingPathComponent:
                              [kXbPreferencesDomain stringByAppendingPathExtension:@"plist"]]];
        // Sideloaded builds: the plist can be dropped next to the executable.
        [paths addObject:[[NSBundle mainBundle].bundlePath
                          stringByAppendingPathComponent:@"XbTweak.plist"]];

        for (NSString *path in paths) {
            NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
            if ([dict isKindOfClass:[NSDictionary class]]) {
                prefs = dict;
                XbTweakLog(@"preferences: %@", path);
                break;
            }
        }
        if (!prefs) prefs = @{};
    });
    return prefs;
}

UIWindow *XbTweakActiveWindow(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            for (UIWindow *window in windowScene.windows) {
                if (window.isKeyWindow) return window;
            }
        }
        // No key window yet — take any visible window of the active scene.
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (!window.hidden) return window;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (app.keyWindow) return app.keyWindow;
    return app.windows.firstObject;
#pragma clang diagnostic pop
}

UIViewController *XbTweakTopViewController(void) {
    UIWindow *window = XbTweakActiveWindow();
    UIViewController *vc = window.rootViewController;
    if (!vc) {
        for (UIWindow *candidate in UIApplication.sharedApplication.windows) {
            if (candidate.rootViewController) { vc = candidate.rootViewController; break; }
        }
    }
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) {
        vc = vc.presentedViewController;
    }
    if ([vc isKindOfClass:[UINavigationController class]]) {
        UIViewController *visible = ((UINavigationController *)vc).visibleViewController;
        if (visible) vc = visible;
    } else if ([vc isKindOfClass:[UITabBarController class]]) {
        UIViewController *selected = ((UITabBarController *)vc).selectedViewController;
        if (selected) vc = selected;
    }
    return vc;
}
