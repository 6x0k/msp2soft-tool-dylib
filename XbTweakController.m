//
//  XbTweakController.m
//  6x0k Space — overlay button + fallback web client.
//
//  Two ways the tool reaches the user:
//   1. Hook mode: the host app creates a WKWebView and loads MSP2 — the tool is
//      injected directly into that web view (no extra UI).
//   2. Fallback mode: if the app never loads MSP2 in a web view (native/Unity
//      app), a floating button opens an embedded MSP2 web client with the full
//      tool. The button is draggable and remembers its position.
//

#import "XbTweakController.h"
#import "XbTweakCommon.h"
#import "XbTweakWebViewController.h"

static NSString * const kXbButtonCenterKey = @"XbTweakButtonCenter";

#pragma mark - Draggable button

@interface XbDragButton : UIButton
@property (nonatomic) BOOL didDrag;
@end

@implementation XbDragButton

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.didDrag = NO;
    [super touchesBegan:touches withEvent:event];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    UIView *superview = self.superview;
    if (!touch || !superview) return;

    CGPoint point = [touch locationInView:superview];
    CGPoint previous = [touch previousLocationInView:superview];
    CGPoint center = self.center;
    center.x += point.x - previous.x;
    center.y += point.y - previous.y;

    CGFloat halfW = self.bounds.size.width / 2.0;
    CGFloat halfH = self.bounds.size.height / 2.0;
    center.x = MAX(halfW + 4.0, MIN(CGRectGetWidth(superview.bounds) - halfW - 4.0, center.x));
    center.y = MAX(halfH + 4.0, MIN(CGRectGetHeight(superview.bounds) - halfH - 4.0, center.y));
    self.center = center;

    if (fabs(point.x - previous.x) > 0.5 || fabs(point.y - previous.y) > 0.5) {
        self.didDrag = YES;
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.didDrag) {
        [NSUserDefaults.standardUserDefaults setObject:NSStringFromCGPoint(self.center)
                                                forKey:kXbButtonCenterKey];
    }
    [super touchesEnded:touches withEvent:event];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.didDrag = NO;
    [super touchesCancelled:touches withEvent:event];
}

- (void)sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
    if (self.didDrag) {
        self.didDrag = NO;
        return;
    }
    [super sendAction:action to:target forEvent:event];
}

@end

#pragma mark - Passthrough overlay window

@interface XbOverlayWindow : UIWindow
@end

@implementation XbOverlayWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    // Only the button (and its subviews) may receive touches; everything else
    // falls through to the host app's windows.
    if (view == self || view == self.rootViewController.view) return nil;
    return view;
}

@end

#pragma mark - Controller

@interface XbTweakController ()
@property (nonatomic) BOOL started;
@property (nonatomic) BOOL didInjectHost;
@property (nonatomic) BOOL presenting;
@property (nonatomic) BOOL autoOpen;
@property (nonatomic) BOOL showButton;
@property (nonatomic, strong, nullable) XbOverlayWindow *overlayWindow;
@property (nonatomic, strong, nullable) XbDragButton *button;
@end

@implementation XbTweakController

+ (instancetype)sharedController {
    static XbTweakController *controller;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        controller = [[XbTweakController alloc] init];
    });
    return controller;
}

- (void)start {
    if (self.started) return;
    self.started = YES;

    XbTweakStage(@"controller:start", @"reading preferences");

    NSDictionary *prefs = XbTweakPreferences();
    id autoOpen = prefs[@"AutoOpen"];
    id showButton = prefs[@"ShowButton"];
    self.autoOpen = autoOpen ? [autoOpen boolValue] : YES;
    self.showButton = showButton ? [showButton boolValue] : YES;

    // If the previous run died while the fallback client was open, do not open
    // it again automatically — otherwise a crash turns into a launch loop and
    // the app becomes unusable. The button still works.
    if (XbTweakPreviousRunDiedInWebClient()) {
        XbTweakLog(@"previous run ended with the web client open — auto-open disabled");
        self.autoOpen = NO;
    }

    double openDelay = 7.0;
    id delayValue = prefs[@"AutoOpenDelay"];
    if ([delayValue respondsToSelector:@selector(doubleValue)]) {
        openDelay = MAX(1.0, [delayValue doubleValue]);
    }

    XbTweakLog(@"starting (AutoOpen=%d, ShowButton=%d, delay=%.1fs)",
               self.autoOpen, self.showButton, openDelay);

    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationDidBecomeActive)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(clampButton)
                                                     name:UIApplicationDidChangeStatusBarOrientationNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(clampButton)
                                                     name:UIDeviceOrientationDidChangeNotification
                                                   object:nil];

        if (self.showButton) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self installOverlay];
            });
        }

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(openDelay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self maybeAutoOpen];
        });
    });
}

- (void)applicationDidBecomeActive {
    if (self.overlayWindow && self.showButton) {
        self.overlayWindow.hidden = NO;
        [self clampButton];
    }
}

#pragma mark - Overlay

- (void)installOverlay {
    if (self.overlayWindow) {
        self.overlayWindow.hidden = NO;
        return;
    }

    XbTweakStage(@"overlay:install", @"begin");

    XbOverlayWindow *window = nil;
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = XbTweakActiveWindow().windowScene;
        if (!scene) {
            for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
                if ([candidate isKindOfClass:[UIWindowScene class]]) {
                    scene = (UIWindowScene *)candidate;
                    break;
                }
            }
        }
        if (scene) {
            window = [[XbOverlayWindow alloc] initWithWindowScene:scene];
        }
    }
    if (!window) {
        window = [[XbOverlayWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    }
    XbTweakMarkOverlayWindow(window);

    window.windowLevel = UIWindowLevelAlert - 1.0;
    window.backgroundColor = UIColor.clearColor;
    window.rootViewController = [[UIViewController alloc] init];
    window.rootViewController.view.backgroundColor = UIColor.clearColor;

    XbDragButton *button = [XbDragButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(0, 0, 48, 48);
    button.layer.cornerRadius = 24.0;
    button.layer.masksToBounds = NO;
    button.layer.shadowColor = UIColor.blackColor.CGColor;
    button.layer.shadowOpacity = 0.35;
    button.layer.shadowRadius = 6.0;
    button.layer.shadowOffset = CGSizeMake(0, 2);
    button.backgroundColor = [UIColor colorWithRed:0.10 green:0.55 blue:0.95 alpha:0.95];
    [button setTitle:@"6x0k" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    button.accessibilityLabel = @"6x0k Space öffnen";
    [button addTarget:self action:@selector(buttonPressed) forControlEvents:UIControlEventTouchUpInside];

    // Long press = diagnostics log (survives crashes; also shows the previous
    // run). This is the fastest way to find out why an open attempt failed.
    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(buttonLongPressed:)];
    longPress.minimumPressDuration = 0.6;
    [button addGestureRecognizer:longPress];

    CGSize size = window.rootViewController.view.bounds.size;
    NSString *savedCenter = [NSUserDefaults.standardUserDefaults stringForKey:kXbButtonCenterKey];
    CGPoint center = savedCenter.length > 0 ? CGPointFromString(savedCenter) : CGPointZero;
    if (CGPointEqualToPoint(center, CGPointZero) || size.width <= 0) {
        center = CGPointMake(size.width - 40.0, size.height - 90.0);
    }
    button.center = center;
    [window.rootViewController.view addSubview:button];

    // hidden = NO (not makeKeyAndVisible) so the keyboard/app window stays key.
    window.hidden = NO;

    self.overlayWindow = window;
    self.button = button;
    [self clampButton];

    XbTweakStage(@"overlay:installed", @"button at %@", NSStringFromCGPoint(button.center));
}

- (void)clampButton {
    if (!self.button || !self.overlayWindow) return;
    UIView *superview = self.button.superview;
    if (!superview) return;
    CGPoint center = self.button.center;
    CGFloat halfW = self.button.bounds.size.width / 2.0;
    CGFloat halfH = self.button.bounds.size.height / 2.0;
    center.x = MAX(halfW + 4.0, MIN(CGRectGetWidth(superview.bounds) - halfW - 4.0, center.x));
    center.y = MAX(halfH + 4.0, MIN(CGRectGetHeight(superview.bounds) - halfH - 4.0, center.y));
    self.button.center = center;
}

- (void)buttonPressed {
    [self presentWebClient];
}

- (void)buttonLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [self showDiagnostics];
}

#pragma mark - Diagnostics

- (NSString *)diagnosticsText {
    NSString *current = XbTweakLogText(nil, 140);
    NSString *previous = XbTweakLogText(@"prev", 140);

    NSString *text = [NSString stringWithFormat:
        @"Datei:\n%@\n\n=== Dieser Start ===\n%@\n\n=== Letzter Start ===\n%@\n",
        XbTweakLogPathForRun(nil),
        current.length ? current : @"(leer)",
        previous.length ? previous : @"(leer)"];

    // Alerts get unusable past a few thousand characters; the interesting part
    // of a crash log is the end.
    if (text.length > 4500) {
        text = [@"…\n" stringByAppendingString:[text substringFromIndex:text.length - 4500]];
    }
    return text;
}

- (void)showDiagnostics {
    NSString *text = [self diagnosticsText];
    XbTweakLog(@"diagnostics requested (%lu chars)", (unsigned long)text.length);

    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"XbTweak Log"
                                            message:text
                                     preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Kopieren"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        UIPasteboard.generalPasteboard.string = text;
        [weakSelf presentNotice:@"Log in die Zwischenablage kopiert."];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Log leeren"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        XbTweakLogReset();
        [weakSelf presentNotice:@"Log geleert."];
    }]];

    BOOL plain = XbTweakPlainClientEnabled();
    NSString *plainTitle = plain ? @"Tool im Client: AUS → einschalten"
                                 : @"Tool im Client: AN → ausschalten";
    [alert addAction:[UIAlertAction actionWithTitle:plainTitle
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        XbTweakSetPlainClientEnabled(!plain);
        [weakSelf presentNotice:plain
            ? @"Tool im Client wieder aktiv. Client neu öffnen."
            : @"Client lädt jetzt ohne Tool (Diagnose). Client neu öffnen."];
    }]];

    [alert addAction:[UIAlertAction actionWithTitle:@"Schließen"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    UIViewController *presenter = self.overlayWindow.rootViewController;
    if (!presenter || !presenter.view.window) presenter = XbTweakTopViewController();
    if (!presenter) {
        XbTweakLog(@"cannot show diagnostics: no presenter");
        return;
    }
    @try {
        [presenter presentViewController:alert animated:YES completion:nil];
    } @catch (NSException *exception) {
        XbTweakLog(@"diagnostics alert failed: %@: %@", exception.name, exception.reason);
    }
}

- (void)presentNotice:(NSString *)message {
    UIViewController *presenter = self.overlayWindow.rootViewController;
    if (!presenter || !presenter.view.window) presenter = XbTweakTopViewController();
    if (!presenter) return;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
                                                                  message:message
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    @try {
        [presenter presentViewController:alert animated:YES completion:nil];
    } @catch (NSException *exception) {
        XbTweakLog(@"notice alert failed: %@", exception.reason);
    }
}

#pragma mark - Fallback web client

- (void)noteInjectedWebView:(WKWebView *)webView {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.didInjectHost) return;
        self.didInjectHost = YES;
        XbTweakStage(@"inject:host", @"tool injected into host web view (%@)",
                     webView.URL.host ?: @"pending");
    });
}

- (void)maybeAutoOpen {
    if (!self.autoOpen || self.didInjectHost || self.presenting) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    XbTweakStage(@"webclient:auto-open", @"no host web view injected");
    [self presentWebClient];
}

- (void)presentWebClient {
    if (self.presenting) return;

    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self presentWebClient]; });
        return;
    }

    XbTweakStage(@"webclient:present", @"begin");

    UIViewController *top = XbTweakTopViewController();
    if (!top) {
        XbTweakLog(@"cannot present: no top view controller");
        return;
    }
    if (top.presentedViewController || top.isBeingPresented || top.isBeingDismissed) {
        XbTweakLog(@"cannot present: %@ is busy (%@)", NSStringFromClass([top class]),
                   top.presentedViewController ? NSStringFromClass([top.presentedViewController class]) : @"transition");
        return;
    }

    XbTweakWebViewController *webClient = [[XbTweakWebViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    webClient.onClose = ^{
        XbTweakStage(@"webclient:close", @"dismissed");
        weakSelf.presenting = NO;
        // The user closed the client deliberately — don't auto-open again.
        weakSelf.autoOpen = NO;
    };

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:webClient];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    self.presenting = YES;

    XbTweakStage(@"webclient:open", @"presenting from %@ in %@",
                 NSStringFromClass([top class]), NSStringFromClass([top.view.window class]));

    @try {
        [top presentViewController:nav animated:YES completion:^{
            if (top.presentedViewController != nav) {
                // Presentation was refused (e.g. another transition in progress).
                weakSelf.presenting = NO;
                XbTweakLog(@"fallback web client presentation failed");
            } else {
                XbTweakStage(@"webclient:opened", @"visible");
            }
        }];
    } @catch (NSException *exception) {
        // e.g. "Attempt to present ... whose view is not in the window hierarchy"
        // — never let that kill the app.
        self.presenting = NO;
        XbTweakLog(@"presenting the web client threw %@: %@", exception.name, exception.reason);
        [self presentNotice:[NSString stringWithFormat:@"Web-Client konnte nicht geöffnet werden: %@",
                             exception.reason ?: exception.name]];
    }
}

@end
