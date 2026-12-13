//
//  Tweak.m
//  6x0k Space — dylib entry point (no Substrate dependency).
//
//  Uses plain Objective-C runtime swizzling instead of Logos/MSHookMessageEx,
//  so the same dylib works:
//    - under a jailbreak (Substrate/ElleKit dlopens it), and
//    - in a decrypted IPA (loaded via LC_LOAD_DYLIB on a jailed device).
//
//  Hooks:
//    WKWebView   -initWithFrame:configuration:
//    WKWebView   -initWithCoder:
//    UIWebView   -loadRequest:            (legacy, best effort)
//    UIWebView   -loadHTMLString:baseURL: (legacy, best effort)
//

#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

#import "XbTweakBridge.h"
#import "XbTweakCommon.h"
#import "XbTweakController.h"

#pragma mark - Swizzling

static BOOL XbSwizzle(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (!cls) return NO;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) {
        XbTweakLog(@"%@ does not respond to %@", NSStringFromClass(cls), NSStringFromSelector(selector));
        return NO;
    }
    if (original) *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(method, replacement);
    }
    return YES;
}

#pragma mark - WKWebView

typedef id (*XbWKInitFn)(id, SEL, CGRect, WKWebViewConfiguration *);
static XbWKInitFn XbOriginalWKInit;

static id XbWKInitWithFrame(id self, SEL _cmd, CGRect frame, WKWebViewConfiguration *configuration) {
    // Must happen before the original initializer: the web view copies its
    // configuration at creation time. Never let a failure here break the host
    // app — worse case the web view is created without the tool.
    @try {
        if (configuration) {
            [[XbTweakBridge sharedBridge] attachToConfiguration:configuration];
        }
    } @catch (NSException *exception) {
        XbTweakLog(@"attach to configuration threw: %@: %@", exception.name, exception.reason);
    }
    WKWebView *webView = XbOriginalWKInit(self, _cmd, frame, configuration);
    [[XbTweakBridge sharedBridge] bindWebView:webView];
    return webView;
}

typedef id (*XbWKInitWithCoderFn)(id, SEL, NSCoder *);
static XbWKInitWithCoderFn XbOriginalWKInitWithCoder;

static id XbWKInitWithCoder(id self, SEL _cmd, NSCoder *coder) {
    WKWebView *webView = XbOriginalWKInitWithCoder(self, _cmd, coder);
    if (webView) {
        // Created from a nib/storyboard: the configuration is already copied,
        // so bridge.js cannot be added pre-load. The fallback button still
        // offers the full tool.
        XbTweakLog(@"WKWebView from coder — pre-load injection not possible");
    }
    return webView;
}

#pragma mark - Legacy UIWebView

#if __has_include(<UIKit/UIWebView.h>)

static const void *kXbLegacyInjectionKey = &kXbLegacyInjectionKey;

static void XbLegacyInject(UIWebView *webView) {
    if (!webView) return;

    NSURL *url = webView.request.URL ?: webView.request.mainDocumentURL;
    if (!XbTweakHostIsMSP(url.host)) return;

    if (objc_getAssociatedObject(webView, kXbLegacyInjectionKey)) return;
    objc_setAssociatedObject(webView, kXbLegacyInjectionKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // UIWebView has no message handlers, so inject everything at once. The
    // native bridge is unavailable there; API features still work because the
    // tool talks to the MSP2 backend directly.
    NSArray<NSString *> *scripts = @[@"bridge.js", @"seed.js", @"stub.js", @"boot.js", @"app.js"];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (NSString *name in scripts) {
        NSString *source = XbTweakTextForResource(name);
        if (source.length == 0) continue;
        [webView stringByEvaluatingJavaScriptFromString:source];
    }
#pragma clang diagnostic pop
    XbTweakLog(@"legacy UIWebView injection done (%@)", url.host);
}

static void XbScheduleLegacyInjection(UIWebView *webView) {
    if (!webView) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        XbLegacyInject(webView);
    });
}

typedef void (*XbUILoadRequestFn)(id, SEL, NSURLRequest *);
static XbUILoadRequestFn XbOriginalUILoadRequest;

static void XbUILoadRequest(id self, SEL _cmd, NSURLRequest *request) {
    XbOriginalUILoadRequest(self, _cmd, request);
    XbScheduleLegacyInjection((UIWebView *)self);
}

typedef void (*XbUILoadHTMLFn)(id, SEL, NSString *, NSURL *);
static XbUILoadHTMLFn XbOriginalUILoadHTML;

static void XbUILoadHTMLString(id self, SEL _cmd, NSString *string, NSURL *baseURL) {
    XbOriginalUILoadHTML(self, _cmd, string, baseURL);
    XbScheduleLegacyInjection((UIWebView *)self);
}

#endif // __has_include(<UIKit/UIWebView.h>)

#pragma mark - Constructor

__attribute__((constructor))
static void XbTweakConstructor(void) {
    @autoreleasepool {
        XbTweakLogReset();
        XbTweakInstallCrashHandler();

        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier ?: @"?";
        XbTweakStage(@"constructor", @"loaded into %@ (%@)", bundleID,
                     [NSProcessInfo processInfo].processName);

        // Never surface UI inside SpringBoard, even if a filter is misconfigured.
        if ([bundleID isEqualToString:@"com.apple.springboard"]) return;

        IMP original = NULL;
        BOOL wkHooked = XbSwizzle(NSClassFromString(@"WKWebView"),
                                  @selector(initWithFrame:configuration:),
                                  (IMP)XbWKInitWithFrame, &original);
        if (wkHooked) {
            XbOriginalWKInit = (XbWKInitFn)original;
        }
        XbTweakStage(@"swizzle", @"WKWebView=%@ original=%p", wkHooked ? @"yes" : @"no",
                     (void *)XbOriginalWKInit);

        original = NULL;
        if (XbSwizzle(NSClassFromString(@"WKWebView"),
                      @selector(initWithCoder:),
                      (IMP)XbWKInitWithCoder, &original)) {
            XbOriginalWKInitWithCoder = (XbWKInitWithCoderFn)original;
        }

        Class legacyClass = NSClassFromString(@"UIWebView");
#if __has_include(<UIKit/UIWebView.h>)
        original = NULL;
        if (XbSwizzle(legacyClass, @selector(loadRequest:), (IMP)XbUILoadRequest, &original)) {
            XbOriginalUILoadRequest = (XbUILoadRequestFn)original;
        }
        original = NULL;
        if (XbSwizzle(legacyClass, @selector(loadHTMLString:baseURL:), (IMP)XbUILoadHTMLString, &original)) {
            XbOriginalUILoadHTML = (XbUILoadHTMLFn)original;
        }
#else
        (void)legacyClass;
#endif

        dispatch_async(dispatch_get_main_queue(), ^{
            @autoreleasepool {
                XbTweakStage(@"controller:start", @"main queue");
                [[XbTweakController sharedController] start];
            }
        });
    }
}
