//
//  XbTweakBridge.m
//  6x0k Space — native side of the chrome.* bridge inside the MSP2 app.
//
//  Mirrors the message handlers of bg.js:
//    xb:boot, xb:pack, xb:catalog, xb:home, xb:prefetch, xb:input,
//    xb:injectMain, xb-clipboard-write, xbAgSchedule, xbAgClear
//

#import "XbTweakBridge.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "XbTweakCommon.h"
#import "XbTweakController.h"

NSString * const XbTweakBridgeMessageName = @"xbBridge";

/// Marker on the host's WKWebViewConfiguration. An associated object is exact
/// and cannot silently expire like a weak hash-table entry (the configuration
/// is only kept alive by the web view, so a weak entry could vanish between two
/// web views that share one configuration).
static const void *kXbAttachedConfigurationKey = &kXbAttachedConfigurationKey;

typedef void (^XbReplyBlock)(NSDictionary *reply);

@interface XbTweakBridge ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *jsonCache;
/// webView -> id of the document the tool was last injected into. Weak keys,
/// so navigations/reloads (new xbhook.js run = new id) re-inject correctly.
@property (nonatomic, strong) NSMapTable<WKWebView *, NSString *> *injectedDocuments;
@property (nonatomic, strong) NSTimer *wakeTimer;
@property (nonatomic, weak) WKWebView *alarmWebView;
@property (nonatomic) NSUInteger messageCount;

- (void)injectToolIntoWebView:(WKWebView *)webView docId:(nullable NSString *)docId;
- (void)runScripts:(NSArray<NSString *> *)scripts
             index:(NSUInteger)index
         inWebView:(WKWebView *)webView;
/// Seeds the bundled xmas-card-bg.jpg as the panel background — but only when
/// the user has not picked a background of their own yet (one-shot, see
/// implementation). Runs before seed/stub/boot/app.
- (void)seedDefaultPanelBackgroundInWebView:(WKWebView *)webView
                                 completion:(void (^)(void))completion;
- (void)noteBridgeMessage:(NSString *)type;
- (void)handleMessage:(NSDictionary *)msg webView:(WKWebView *)webView reply:(XbReplyBlock)reply;
- (void)evaluate:(nullable NSString *)js
       inWebView:(WKWebView *)webView
      completion:(void (^ _Nullable)(id _Nullable, NSError * _Nullable))completion;
- (void)resolveId:(nullable NSString *)msgId
            reply:(NSDictionary *)reply
        inWebView:(WKWebView *)webView;
- (NSString *)hostGatedSource:(NSString *)source;
- (void)pushEvent:(NSDictionary *)event toWebView:(WKWebView *)webView;
- (void)handleInput:(NSDictionary *)msg webView:(WKWebView *)webView reply:(XbReplyBlock)reply;
- (void)scheduleWakeAfter:(NSTimeInterval)seconds webView:(WKWebView *)webView;
- (void)cancelWake;
- (id)jsonObject:(NSString *)filename;
- (NSArray *)homesLight;
- (nullable NSDictionary *)homeFullByName:(id)nameObject;
@end

@implementation XbTweakBridge

+ (instancetype)sharedBridge {
    static XbTweakBridge *bridge;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        bridge = [[XbTweakBridge alloc] init];
    });
    return bridge;
}

- (instancetype)init {
    if ((self = [super init])) {
        _jsonCache = [NSMutableDictionary dictionary];
        _injectedDocuments = [NSMapTable weakToStrongObjectsMapTable];
    }
    return self;
}

#pragma mark - Attaching to a web view configuration

- (BOOL)attachToConfiguration:(WKWebViewConfiguration *)configuration {
    if (!configuration) return NO;

    @synchronized (self) {
        if (objc_getAssociatedObject(configuration, kXbAttachedConfigurationKey)) return NO;
        objc_setAssociatedObject(configuration, kXbAttachedConfigurationKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    WKUserContentController *ucc = configuration.userContentController;
    if (!ucc) {
        ucc = [[WKUserContentController alloc] init];
        configuration.userContentController = ucc;
    }

    // Small, side-effect-free scripts start with the document:
    //   bridge.js  — chrome.* shim
    //   xbhook.js  — host gate (only talks to us on moviestarplanet2.com)
    //   seed.js    — no-op placeholder (kept for parity with the extension)
    //   stub.js    — captures the auth token from the very first fetch/XHR
    // The heavy boot/app pair is injected by the native side once xbhook.js
    // confirms we are on MSP2, so unrelated web views stay untouched.
    // First script: report uncaught page errors (and unhandled rejections) back
    // to the native log. Without this a failing boot/app run is invisible.
    static NSString * const errorTrap =
        @"(function(){"
         "if(window.__xbErrTrap)return;window.__xbErrTrap=1;"
         "function send(m){try{window.webkit.messageHandlers.xbBridge.postMessage({kind:'log',text:m});}catch(e){}}"
         "window.addEventListener('error',function(e){"
         "send('JS-ERROR '+(e&&e.message||'?')+' @'+(e&&e.filename||'')+':'+(e&&e.lineno||0));});"
         "window.addEventListener('unhandledrejection',function(e){"
         "var r=e&&e.reason;"
         "send('JS-REJECT '+(r&&r.message?r.message:String(r)));});"
         "})();";
    [ucc addUserScript:[[WKUserScript alloc] initWithSource:[self hostGatedSource:errorTrap]
                                              injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                           forMainFrameOnly:YES]];

    NSArray<NSString *> *scripts = @[@"bridge.js", @"xbhook.js", @"seed.js", @"stub.js"];
    for (NSString *name in scripts) {
        NSString *source = XbTweakTextForResource(name);
        if (source.length == 0) continue;
        if (![name isEqualToString:@"xbhook.js"]) {
            // Only touch the page on MSP2; this keeps unrelated web views clean.
            source = [self hostGatedSource:source];
        }
        WKUserScript *script = [[WKUserScript alloc] initWithSource:source
                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                    forMainFrameOnly:YES];
        [ucc addUserScript:script];
    }

    // If the host app happens to use the same handler name, remove it first so
    // adding ours cannot throw.
    [ucc removeScriptMessageHandlerForName:XbTweakBridgeMessageName];
    [ucc addScriptMessageHandler:self name:XbTweakBridgeMessageName];

    XbTweakStage(@"bridge:attach", @"configuration %p (%lu user scripts)",
                 (__bridge void *)configuration, (unsigned long)ucc.userScripts.count);
    return YES;
}

/// Kept for the embedded web client. boot.js/app.js are *not* added as user
/// scripts: xbhook.js already asks the native side to inject them, and a ~2 MB
/// user script costs another 2 MB of IPC + a second evaluation per document.
/// That double injection is exactly the kind of thing that can push the web
/// content process over the edge on older devices.
- (BOOL)attachFullToolToConfiguration:(WKWebViewConfiguration *)configuration {
    [self attachToConfiguration:configuration];
    XbTweakStage(@"bridge:attach-full", @"tool injection deferred to xbhook");
    return YES;
}

- (void)skipConfiguration:(WKWebViewConfiguration *)configuration {
    if (!configuration) return;
    @synchronized (self) {
        objc_setAssociatedObject(configuration, kXbAttachedConfigurationKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    XbTweakStage(@"bridge:skip", @"configuration %p left untouched", (__bridge void *)configuration);
}

/// Wraps a script so it only executes on moviestarplanet2.com, even though it
/// is registered for all documents of the host web view.
- (NSString *)hostGatedSource:(NSString *)source {
    static NSString * const prefix =
        @"(function(){try{"
         "var h=String(location.hostname||'').toLowerCase();"
         "if(!(h==='moviestarplanet2.com'||/\\.moviestarplanet2\\.com$/.test(h)))return;"
         "}catch(e){return;}\n";
    return [prefix stringByAppendingFormat:@"%@\n})();", source];
}

- (void)bindWebView:(WKWebView *)webView {
    if (!webView) return;
    XbTweakStage(@"webview:created", @"%@ (bundle: %@)", (__bridge void *)webView,
                 [NSBundle mainBundle].bundleIdentifier ?: @"?");
}

- (NSString *)scriptNamed:(NSString *)filename {
    return XbTweakTextForResource(filename);
}

#pragma mark - WKScriptMessageHandler

- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.name isEqualToString:XbTweakBridgeMessageName]) return;
    if (![message.body isKindOfClass:[NSDictionary class]]) return;

    WKWebView *webView = message.webView;
    if (!webView) {
        XbTweakLog(@"message without web view: %@", message.body);
        return;
    }

    NSDictionary *body = (NSDictionary *)message.body;
    NSString *kind = [body[@"kind"] isKindOfClass:[NSString class]] ? body[@"kind"] : @"";

    if ([kind isEqualToString:@"inject"]) {
        NSString *docId = [body[@"docId"] isKindOfClass:[NSString class]] ? body[@"docId"] : nil;
        [self injectToolIntoWebView:webView docId:docId];
        return;
    }

    if ([kind isEqualToString:@"log"]) {
        id text = body[@"text"];
        if ([text isKindOfClass:[NSString class]]) XbTweakLog(@"JS: %@", text);
        return;
    }

    if (![kind isEqualToString:@"sendMessage"]) return;

    NSString *msgId = [body[@"id"] isKindOfClass:[NSString class]] ? body[@"id"] : nil;
    NSDictionary *msg = [body[@"msg"] isKindOfClass:[NSDictionary class]] ? body[@"msg"] : @{};
    if ([msg[@"type"] isKindOfClass:[NSString class]]) {
        [self noteBridgeMessage:msg[@"type"]];
    }

    __weak typeof(self) weakSelf = self;
    XbReplyBlock reply = ^(NSDictionary *result) {
        [weakSelf resolveId:msgId reply:(result ?: @{ @"ok": @NO }) inWebView:webView];
    };

    @try {
        [self handleMessage:msg webView:webView reply:reply];
    } @catch (NSException *exception) {
        // A bridge handler must never take the app down.
        XbTweakLog(@"bridge handler %@ threw %@: %@", msg[@"type"],
                   exception.name, exception.reason);
        @try {
            reply(@{ @"ok": @NO, @"error": @"exception" });
        } @catch (NSException *nested) {
            XbTweakLog(@"error reply threw %@: %@", nested.name, nested.reason);
        }
    }
}

#pragma mark - Message router (mirrors bg.js)

/// Keeps the log readable: only the first few messages are recorded, but the
/// *last* message before a crash is exactly what we need to see.
- (void)noteBridgeMessage:(NSString *)type {
    @synchronized (self) {
        self.messageCount += 1;
        if (self.messageCount <= 60) {
            XbTweakStage(@"bridge:msg", @"#%lu %@", (unsigned long)self.messageCount, type);
        }
    }
}

- (void)handleMessage:(NSDictionary *)msg webView:(WKWebView *)webView reply:(XbReplyBlock)reply {
    NSString *type = [msg[@"type"] isKindOfClass:[NSString class]] ? msg[@"type"] : @"";

    if ([type isEqualToString:@"xb:boot"]) {
        reply(@{ @"ok": @YES, @"homes": @[], @"questions": @{},
                 @"emojis": [NSNull null], @"deferred": @YES });
        return;
    }

    if ([type isEqualToString:@"xb:pack"]) {
        id d3 = [self jsonObject:@"d3.json"];
        if ([d3 isKindOfClass:[NSDictionary class]]) reply(@{ @"ok": @YES, @"emojis": d3 });
        else reply(@{ @"ok": @NO, @"error": @"emojis-not-found" });
        return;
    }

    if ([type isEqualToString:@"xb:catalog"]) {
        NSArray *homes = [self homesLight];
        id d2 = [self jsonObject:@"d2.json"];
        NSDictionary *questions = [d2 isKindOfClass:[NSDictionary class]] ? d2 : @{};
        reply(@{ @"ok": @YES, @"homes": homes, @"questions": questions });
        return;
    }

    if ([type isEqualToString:@"xb:home"]) {
        NSDictionary *home = [self homeFullByName:msg[@"name"]];
        if (home && [home[@"bson_data"] isKindOfClass:[NSString class]] &&
            [home[@"bson_data"] length] > 0) {
            reply(@{ @"ok": @YES, @"home": home });
        } else {
            reply(@{ @"ok": @NO, @"error": @"home-not-found" });
        }
        return;
    }

    if ([type isEqualToString:@"xb:prefetch"]) {
        NSArray *packs = [msg[@"packs"] isKindOfClass:[NSArray class]] ? msg[@"packs"] : @[@"d1", @"d2"];
        for (id pack in packs) {
            if (![pack isKindOfClass:[NSString class]]) continue;
            NSString *key = [(NSString *)pack lowercaseString];
            if ([key isEqualToString:@"d1"] || [key isEqualToString:@"homes"]) {
                [self jsonObject:@"d1.json"];
            } else if ([key isEqualToString:@"d2"] || [key isEqualToString:@"questions"]) {
                [self jsonObject:@"d2.json"];
            } else if ([key isEqualToString:@"d3"] || [key isEqualToString:@"emojis"]) {
                [self jsonObject:@"d3.json"];
            }
        }
        reply(@{ @"ok": @YES });
        return;
    }

    if ([type isEqualToString:@"xb-clipboard-write"]) {
        NSString *text = [msg[@"text"] isKindOfClass:[NSString class]] ? msg[@"text"] : @"";
        if (text.length == 0) {
            reply(@{ @"ok": @NO });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [UIPasteboard generalPasteboard].string = text;
            reply(@{ @"ok": @YES });
        });
        return;
    }

    if ([type isEqualToString:@"xbAgSchedule"]) {
        double when = [msg[@"when"] respondsToSelector:@selector(doubleValue)] ? [msg[@"when"] doubleValue] : 0;
        double nowMs = [[NSDate date] timeIntervalSince1970] * 1000.0;
        double seconds = (when > nowMs + 300.0) ? ((when - nowMs) / 1000.0) : 0.8;
        [self scheduleWakeAfter:seconds webView:webView];
        reply(@{ @"ok": @YES });
        return;
    }

    if ([type isEqualToString:@"xbAgClear"]) {
        [self cancelWake];
        reply(@{ @"ok": @YES });
        return;
    }

    if ([type isEqualToString:@"xb:injectMain"]) {
        [self injectToolIntoWebView:webView];
        reply(@{ @"ok": @YES, @"via": @"tweak" });
        return;
    }

    if ([type isEqualToString:@"xb:input"]) {
        [self handleInput:msg webView:webView reply:reply];
        return;
    }

    reply(@{ @"ok": @NO, @"error": @"unsupported" });
}

#pragma mark - Data packs

- (id)jsonObject:(NSString *)filename {
    NSString *key = filename.lowercaseString;
    id cached = self.jsonCache[key];
    if (cached) return cached;

    NSData *data = XbTweakDataForResource(filename);
    if (data.length == 0) return nil;

    NSError *error = nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (!object || error) {
        XbTweakLog(@"invalid JSON in %@: %@", filename, error.localizedDescription);
        return nil;
    }
    self.jsonCache[key] = object;
    return object;
}

- (NSArray *)homesLight {
    id d1 = [self jsonObject:@"d1.json"];
    if (![d1 isKindOfClass:[NSArray class]]) return @[];

    NSMutableArray *out = [NSMutableArray array];
    for (id entry in (NSArray *)d1) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *home = (NSDictionary *)entry;
        NSString *name = [home[@"name"] isKindOfClass:[NSString class]] ? home[@"name"] : @"";
        NSString *bson = [home[@"bson_data"] isKindOfClass:[NSString class]] ? home[@"bson_data"] : @"";
        NSString *img = [home[@"img"] isKindOfClass:[NSString class]] ? home[@"img"] : @"";
        [out addObject:@{
            @"name": name,
            @"bundled": @YES,
            @"hasBson": @(bson.length > 0),
            @"hasImg": @(img.length > 0),
            @"img": @""
        }];
    }
    return out;
}

- (NSDictionary *)homeFullByName:(id)nameObject {
    if (![nameObject isKindOfClass:[NSString class]]) return nil;
    NSString *key = [(NSString *)nameObject stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (key.length == 0) return nil;

    id d1 = [self jsonObject:@"d1.json"];
    if (![d1 isKindOfClass:[NSArray class]]) return nil;

    for (id entry in (NSArray *)d1) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *home = (NSDictionary *)entry;
        if ([home[@"name"] isKindOfClass:[NSString class]] && [home[@"name"] isEqualToString:key]) {
            NSString *img = [home[@"img"] isKindOfClass:[NSString class]] ? home[@"img"] : @"";
            NSString *bson = [home[@"bson_data"] isKindOfClass:[NSString class]] ? home[@"bson_data"] : @"";
            return @{ @"name": home[@"name"], @"img": img, @"bson_data": bson, @"bundled": @YES };
        }
    }
    return nil;
}

#pragma mark - Input (best effort; iOS has no CDP)

- (void)handleInput:(NSDictionary *)msg webView:(WKWebView *)webView reply:(XbReplyBlock)reply {
    NSString *op = [msg[@"op"] isKindOfClass:[NSString class]] ? msg[@"op"] : @"";

    if ([op isEqualToString:@"click"]) {
        double x = [msg[@"x"] respondsToSelector:@selector(doubleValue)] ? [msg[@"x"] doubleValue] : 0;
        double y = [msg[@"y"] respondsToSelector:@selector(doubleValue)] ? [msg[@"y"] doubleValue] : 0;
        NSString *js = [NSString stringWithFormat:
            @"(function(){try{"
             "var el=document.elementFromPoint(%f,%f);if(!el)return false;"
             "var o={bubbles:true,cancelable:true,clientX:%f,clientY:%f,view:window};"
             "['mousedown','mouseup','click'].forEach(function(t){"
             "try{el.dispatchEvent(new MouseEvent(t,o));}catch(e){}"
             "});"
             "return true;}catch(e){return false;}})()", x, y, x, y];
        [self evaluate:js inWebView:webView completion:^(id result, NSError *error) {
            reply(@{ @"ok": @YES, @"via": @"js" });
        }];
        return;
    }

    if ([op isEqualToString:@"attach"] || [op isEqualToString:@"detach"]) {
        reply(@{ @"ok": @YES, @"via": @"none" });
        return;
    }

    reply(@{ @"ok": @NO, @"error": @"unsupported-op" });
}

#pragma mark - Injection

- (void)injectToolIntoWebView:(WKWebView *)webView {
    if (!webView) return;
    @synchronized (self.injectedDocuments) {
        // Used by xb:injectMain: only inject when this document has not been
        // handled yet (xbhook normally did that already).
        if ([self.injectedDocuments objectForKey:webView]) return;
    }
    [self injectToolIntoWebView:webView docId:@"(native)"];
}

- (void)injectToolIntoWebView:(WKWebView *)webView docId:(NSString * _Nullable)docId {
    if (!webView) return;

    // xbhook.js sends a fresh document id on every page load. When it differs
    // from the last one (reload, navigation) the tool is injected again.
    NSString *documentKey = docId.length > 0 ? docId : @"(native)";
    @synchronized (self.injectedDocuments) {
        NSString *known = [self.injectedDocuments objectForKey:webView];
        if (known && [known isEqualToString:documentKey]) return;
        [self.injectedDocuments setObject:documentKey forKey:webView];
    }

    NSString *appSource = XbTweakTextForResource(@"app.js");
    if (!appSource) {
        XbTweakLog(@"app.js missing — cannot inject tool");
        @synchronized (self.injectedDocuments) {
            [self.injectedDocuments removeObjectForKey:webView];
        }
        return;
    }

    // Which app.js is this? New design carries the .xb-fab-ring CSS (and our
    // xb-ios-transparent-head patch). If this ever logs design=OLD while the
    // layout file in the repo is new, the embed (or a disk copy) is stale —
    // the byte size + the "from disk" lines above pin down which one.
    BOOL newDesign = [appSource containsString:@"xb-ios-transparent-head"] ||
                     [appSource containsString:@".xb-fab-ring"];
    NSUInteger appBytes = [XbTweakDataForResource(@"app.js") length];
    XbTweakStage(@"js:app", @"%lu bytes, design=%@", (unsigned long)appBytes,
                 newDesign ? @"NEW" : @"OLD");

    XbTweakLog(@"injecting tool into %@ (document %@)",
               webView.URL.host ?: @"(pending)", documentKey);
    [[XbTweakController sharedController] noteInjectedWebView:webView];

    // Order matters: the auth stub must be in place before boot/app run.
    // The default panel background is seeded first (app.js reads it
    // synchronously via xbLoadPanelBgSync while building the panel).
    __weak typeof(self) weakSelf = self;
    [self seedDefaultPanelBackgroundInWebView:webView completion:^{
        NSArray<NSString *> *scripts = @[@"seed.js", @"stub.js", @"boot.js", @"app.js"];
        [weakSelf runScripts:scripts index:0 inWebView:webView];
    }];
}

- (void)seedDefaultPanelBackgroundInWebView:(WKWebView *)webView
                                 completion:(void (^)(void))completion {
    void (^done)(void) = ^{ if (completion) completion(); };
    if (!webView) { done(); return; }

    // Opt-out for testing/packaging: DefaultPanelBackground = NO.
    id configured = XbTweakPreferences()[@"DefaultPanelBackground"];
    if ([configured respondsToSelector:@selector(boolValue)] && ![configured boolValue]) {
        XbTweakStage(@"bg:seed-skip", @"disabled via DefaultPanelBackground=NO");
        done();
        return;
    }

    // Tiny probe first: the ~667 KB base64 image is only sent into the page
    // when the user has no background yet and we have not seeded before.
    // "__xb_default_bg_seeded_v1" stays set even if the user later removes the
    // background in the tool settings — their choice must not be undone on the
    // next load.
    NSString *probe =
        @"(function(){try{"
         "if(localStorage.getItem('__xb_default_bg_seeded_v1'))return 'done';"
         "if(localStorage.getItem('_xb_panel_bg_v1'))return 'done';"
         "try{var p=JSON.parse(localStorage.getItem('_xb_prefs_v1')||'{}');"
         "if(p&&p.pbg)return 'done';}catch(e){}"
         "return 'seed';}catch(e){return 'done';}})()";
    [self evaluate:probe inWebView:webView completion:^(id _Nullable result, NSError * _Nullable error) {
        if (error || ![result isKindOfClass:[NSString class]] ||
            ![(NSString *)result isEqualToString:@"seed"]) {
            done();
            return;
        }

        NSData *image = XbTweakDataForResource(@"xmas-card-bg.jpg");
        if (image.length == 0) {
            XbTweakLog(@"xmas-card-bg.jpg missing — skipping default panel background");
            done();
            return;
        }
        NSString *base64 = [image base64EncodedStringWithOptions:0];
        NSString *js = [NSString stringWithFormat:
            @"(function(){try{"
             "var bg={kind:'bundled',name:'xmas-card-bg.jpg',"
             "src:'data:image/jpeg;base64,%@'};"
             "window.__xbPanelBg=bg;"
             "try{localStorage.setItem('_xb_panel_bg_v1',JSON.stringify(bg));}catch(e){}"
             "try{localStorage.setItem('__xb_default_bg_seeded_v1','1');}catch(e){}"
             "}catch(e){}})();", base64];
        [self evaluate:js inWebView:webView completion:^(id _Nullable _result, NSError * _Nullable seedError) {
            if (seedError) {
                XbTweakLog(@"seeding default panel background failed: %@", seedError.localizedDescription);
            } else {
                XbTweakStage(@"bg:seeded", @"xmas-card-bg.jpg set as default panel background");
            }
            done();
        }];
    }];
}
- (void)runScripts:(NSArray<NSString *> *)scripts
             index:(NSUInteger)index
         inWebView:(WKWebView *)webView {
    if (index >= scripts.count) {
        XbTweakStage(@"inject:done", @"tool injection finished");
        return;
    }

    NSString *name = scripts[index];
    NSString *source = XbTweakTextForResource(name);
    if (source.length == 0) {
        [self runScripts:scripts index:index + 1 inWebView:webView];
        return;
    }

    __weak typeof(self) weakSelf = self;
    [self evaluate:source inWebView:webView completion:^(id result, NSError *error) {
        if (error) {
            XbTweakLog(@"%@ failed: %@", name, error.localizedDescription);
        } else {
            XbTweakStage(@"js", @"%@ ok (%lu bytes)", name, (unsigned long)source.length);
        }
        [weakSelf runScripts:scripts index:index + 1 inWebView:webView];
    }];
}

#pragma mark - Alarms (replaces chrome.alarms / xbAgWake)

- (void)scheduleWakeAfter:(NSTimeInterval)seconds webView:(WKWebView *)webView {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.wakeTimer invalidate];
        self.alarmWebView = webView;
        __weak typeof(self) weakSelf = self;
        self.wakeTimer = [NSTimer scheduledTimerWithTimeInterval:MAX(0.05, seconds)
                                                          repeats:NO
                                                            block:^(NSTimer *timer) {
            [weakSelf pushEvent:@{ @"type": @"xbAgWake" } toWebView:webView];
        }];
    });
}

- (void)cancelWake {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.wakeTimer invalidate];
        self.wakeTimer = nil;
        self.alarmWebView = nil;
    });
}

#pragma mark - JS plumbing

- (void)evaluate:(NSString *)js
       inWebView:(WKWebView *)webView
      completion:(void (^ _Nullable)(id _Nullable, NSError * _Nullable))completion {
    if (js.length == 0 || !webView) {
        if (completion) completion(nil, nil);
        return;
    }
    void (^run)(void) = ^{
        [webView evaluateJavaScript:js completionHandler:completion];
    };
    if ([NSThread isMainThread]) run();
    else dispatch_async(dispatch_get_main_queue(), run);
}

/// JSON-escapes a string so it can be embedded as a JS string literal.
/// NSJSONSerialization only accepts arrays/dictionaries at the top level, so the
/// string is wrapped in an array and the brackets are stripped again. (The
/// previous version passed the string directly, which raised
/// `NSInvalidArgumentException: Invalid top-level type in JSON write` for every
/// bridge reply — i.e. as soon as the tool said hello.)
- (NSString *)jsStringLiteral:(NSString *)string {
    NSString *value = string ?: @"";
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[value] options:0 error:NULL];
    if (!data) return @"\"\"";
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (json.length >= 2) {
        return [json substringWithRange:NSMakeRange(1, json.length - 2)];
    }
    return @"\"\"";
}

- (void)resolveId:(NSString *)msgId reply:(NSDictionary *)reply inWebView:(WKWebView *)webView {
    if (msgId.length == 0 || !webView) return;
    @try {
        NSDictionary *payload = reply ?: @{ @"ok": @NO };
        if (![NSJSONSerialization isValidJSONObject:payload]) {
            payload = @{ @"ok": @NO, @"error": @"unserializable-reply" };
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
        if (!data) return;
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSString *js = [NSString stringWithFormat:@"window.__xbBridgeResolve(%@, JSON.parse(%@));",
                        [self jsStringLiteral:msgId], [self jsStringLiteral:json]];
        [self evaluate:js inWebView:webView completion:nil];
    } @catch (NSException *exception) {
        // Never let a reply take the host app down; JS just times out instead.
        XbTweakLog(@"resolveId(%@) threw %@: %@", msgId, exception.name, exception.reason);
    }
}

- (void)pushEvent:(NSDictionary *)event toWebView:(WKWebView *)webView {
    if (!webView) return;
    if (![NSJSONSerialization isValidJSONObject:event]) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:NULL];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *js = [NSString stringWithFormat:@"window.__xbBridgeDispatch(JSON.parse(%@));",
                    [self jsStringLiteral:json]];
    [self evaluate:js inWebView:webView completion:nil];
}

@end
