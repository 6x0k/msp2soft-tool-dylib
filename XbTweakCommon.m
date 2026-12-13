//
//  XbTweakCommon.m
//  6x0k Space — shared helpers for the tweak.
//

#import "XbTweakCommon.h"
#import "XbTweakResources.h"
#import <objc/runtime.h>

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

/// Decoded resources are cached: app.js is ~2 MB, and every injection used to
/// decompress + base64-decode it again. NSCache drops entries under memory
/// pressure, so this cannot cause a jetsam kill by itself.
static NSCache<NSString *, NSData *> *XbResourceCache(void) {
    static NSCache<NSString *, NSData *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 16;
        cache.totalCostLimit = 16 * 1024 * 1024;
    });
    return cache;
}

NSData *XbTweakDataForResource(NSString *filename) {
    if (filename.length == 0) return nil;

    NSString *key = filename.lowercaseString;
    NSData *cached = [XbResourceCache() objectForKey:key];
    if (cached.length > 0) return cached;

    NSData *data = nil;

    // 1) real file (jailbreak install, or scripts dropped into the app bundle)
    NSString *path = XbTweakPathForResource(filename);
    if (path) {
        data = [NSData dataWithContentsOfFile:path];
        if (data.length == 0) {
            XbTweakLog(@"cannot read %@", path);
        } else {
            // Loud on purpose: a stale file on disk (old .deb layout, or an
            // IPA built earlier with scripts inside the bundle) silently wins
            // over the embedded copy — this line is how you spot that case.
            XbTweakLog(@"%@ from disk %@ (%lu bytes) — disk copy takes precedence over embedded",
                       filename, path, (unsigned long)data.length);
        }
    }

    // 2) copy embedded into the dylib by tools/gen-embedded.py
    if (data.length == 0) {
        NSData *embedded = XbEmbeddedDataForResource(filename);
        if (embedded.length > 0) {
            XbTweakLog(@"using embedded %@ (%lu bytes)",
                       filename, (unsigned long)embedded.length);
            data = embedded;
        }
    }

    if (data.length > 0) {
        [XbResourceCache() setObject:data forKey:key cost:data.length];
    }
    return data.length > 0 ? data : nil;
}

#pragma mark - Diagnostics log

static NSString *XbLogPath(BOOL previous) {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:
            previous ? @"XbTweak.prev.log" : @"XbTweak.log"];
}

static NSString *XbTimestamp(void) {
    static NSDateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss.SSS";
    });
    NSDate *now = [NSDate date];
    @synchronized (formatter) {
        return [formatter stringFromDate:now];
    }
}

static id XbLogLockToken(void) {
    static NSObject *token;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ token = [[NSObject alloc] init]; });
    return token;
}

/// Synchronous append — also safe to call from an uncaught-exception handler,
/// where an async write would be lost when the process aborts.
static void XbAppendLogLine(NSString *line) {
    if (line.length == 0) return;
    NSString *path = XbLogPath(NO);
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return;

    @synchronized (XbLogLockToken()) {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            [fm createFileAtPath:path contents:nil attributes:nil];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!handle) return;
        @try {
            [handle seekToEndOfFile];
            [handle writeData:data];
        } @catch (NSException *exception) {
            // Disk full / sandbox denial: never let logging break the app.
        } @finally {
            [handle closeFile];
        }
    }
}

static void XbTrimLogIfNeeded(void) {
    NSString *path = XbLogPath(NO);
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    if ([attributes fileSize] < 512 * 1024) return;

    NSString *text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:NULL];
    if (text.length == 0) return;
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSUInteger keep = MIN(lines.count, (NSUInteger)2000);
    NSString *trimmed = [[lines subarrayWithRange:NSMakeRange(lines.count - keep, keep)]
                         componentsJoinedByString:@"\n"];
    [trimmed writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
}

void XbTweakLogReset(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *current = XbLogPath(NO);
    NSString *previous = XbLogPath(YES);
    [fm removeItemAtPath:previous error:NULL];
    if ([fm fileExistsAtPath:current]) {
        [fm moveItemAtPath:current toPath:previous error:NULL];
    }
    [fm createFileAtPath:current contents:nil attributes:nil];
}

void XbTweakLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"[XbTweak] %@", message);
    XbAppendLogLine([NSString stringWithFormat:@"%@ [XbTweak] %@\n", XbTimestamp(), message]);
    XbTrimLogIfNeeded();
}

void XbTweakStage(NSString *name, NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *detail = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    XbTweakLog(@"STAGE %@ %@", name, detail);
}

NSString *XbTweakLogPathForRun(NSString *which) {
    return XbLogPath([which isKindOfClass:[NSString class]] && [which isEqualToString:@"prev"]);
}

NSString *XbTweakLogText(NSString *which, NSUInteger maxLines) {
    NSString *path = XbTweakLogPathForRun(which);
    NSString *text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:NULL];
    if (text.length == 0) return @"";
    if (maxLines == 0) return text;

    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    if (lines.count <= maxLines) return text;
    return [[lines subarrayWithRange:NSMakeRange(lines.count - maxLines, maxLines)]
            componentsJoinedByString:@"\n"];
}

BOOL XbTweakPreviousRunDiedInWebClient(void) {
    NSString *previous = XbTweakLogText(@"prev", 4000);
    if (previous.length == 0) return NO;
    BOOL opened = [previous rangeOfString:@"STAGE webclient:open"].location != NSNotFound;
    BOOL closed = [previous rangeOfString:@"STAGE webclient:close"].location != NSNotFound;
    return opened && !closed;
}

static NSString * const kXbPlainClientDefaultKey = @"XbTweakNoToolInClient";

BOOL XbTweakPlainClientEnabled(void) {
    if ([NSUserDefaults.standardUserDefaults boolForKey:kXbPlainClientDefaultKey]) return YES;
    id configured = XbTweakPreferences()[@"NoToolInClient"];
    return [configured respondsToSelector:@selector(boolValue)] && [configured boolValue];
}

void XbTweakSetPlainClientEnabled(BOOL enabled) {
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:kXbPlainClientDefaultKey];
    XbTweakLog(@"plain client mode: %@", enabled ? @"ON" : @"OFF");
}

static void XbHandleUncaughtException(NSException *exception) {    NSString *report = [NSString stringWithFormat:
        @"%@ [XbTweak] FATAL uncaught %@: %@\n%@\n",
        XbTimestamp(), exception.name, exception.reason,
        [exception.callStackSymbols componentsJoinedByString:@"\n"]];
    XbAppendLogLine(report);
    NSLog(@"[XbTweak] FATAL uncaught %@: %@", exception.name, exception.reason);
}

void XbTweakInstallCrashHandler(void) {
    NSSetUncaughtExceptionHandler(&XbHandleUncaughtException);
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

static const void *kXbOverlayWindowKey = &kXbOverlayWindowKey;

void XbTweakMarkOverlayWindow(UIWindow *window) {
    if (!window) return;
    objc_setAssociatedObject(window, kXbOverlayWindowKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

BOOL XbTweakIsOverlayWindow(UIWindow *window) {
    if (!window) return NO;
    return [objc_getAssociatedObject(window, kXbOverlayWindowKey) boolValue];
}

UIWindow *XbTweakActiveWindow(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            for (UIWindow *window in windowScene.windows) {
                if (!window.isKeyWindow) continue;
                if (XbTweakIsOverlayWindow(window)) continue;
                return window;
            }
        }
        // No key window yet — take any visible window of the app (never ours).
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.hidden || XbTweakIsOverlayWindow(window)) continue;
                return window;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (app.keyWindow && !XbTweakIsOverlayWindow(app.keyWindow)) return app.keyWindow;
    for (UIWindow *window in app.windows) {
        if (!XbTweakIsOverlayWindow(window)) return window;
    }
    return nil;
#pragma clang diagnostic pop
}

UIViewController *XbTweakTopViewController(void) {
    UIWindow *window = XbTweakActiveWindow();
    UIViewController *vc = window.rootViewController;
    if (!vc) {
        for (UIWindow *candidate in UIApplication.sharedApplication.windows) {
            if (XbTweakIsOverlayWindow(candidate)) continue;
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
