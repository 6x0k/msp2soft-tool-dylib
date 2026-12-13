//
//  XbTweakController.m
//  6x0k Space — overlay button + fallback web client.
//
//  Two ways the tool reaches the user:
//   1. Hook mode: the host app creates a WKWebView and loads MSP2 — the tool is
//      injected directly into that web view (no extra UI).
//   2. Fallback mode: if the app never loads MSP2 in a web view (native/Unity
//      app), a floating button toggles an embedded MSP2 web client with the
//      full tool (tap = show, tap again = hide). The button is draggable and
//      remembers its position.
//

#import "XbTweakController.h"
#import "XbTweakCommon.h"
#import "XbTweakWebViewController.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSString * const kXbButtonCenterKey = @"XbTweakButtonCenter";

#pragma mark - Draggable button

@interface XbDragButton : UIButton
@property (nonatomic) BOOL didDrag;
@property (nonatomic, readonly, getter=isOpen) BOOL openState;
/// Switches between the "6x0k" idle look and the active (✕) look shown while
/// the tool is visible.
- (void)setOpen:(BOOL)open animated:(BOOL)animated;
@end

@interface XbDragButton ()
@property (nonatomic, strong) CAGradientLayer *gradientLayer;
@property (nonatomic, strong) CAShapeLayer *ringLayer;
@property (nonatomic) BOOL openState;
@end

@implementation XbDragButton

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        [self xbSetupAppearance];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        [self xbSetupAppearance];
    }
    return self;
}

/// Modern liquid-glass look matching the web UI's `.xb-fab`: sky-blue gradient,
/// bright rim light, glowing shadow and a gently pulsing ring. While the tool
/// is open the gradient deepens and the ring stops, so the button state can be
/// read at a glance.
- (void)xbSetupAppearance {
    self.backgroundColor = UIColor.clearColor;
    self.layer.cornerRadius = 28.0;
    self.layer.masksToBounds = NO;
    self.layer.shadowColor = [UIColor colorWithRed:0.22 green:0.62 blue:0.98 alpha:1.0].CGColor;
    self.layer.shadowOpacity = 0.55;
    self.layer.shadowRadius = 14.0;
    self.layer.shadowOffset = CGSizeMake(0, 4);

    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.cornerRadius = 28.0;
    gradient.startPoint = CGPointMake(0.0, 0.0);
    gradient.endPoint = CGPointMake(1.0, 1.0);
    gradient.frame = self.bounds;
    [self.layer insertSublayer:gradient atIndex:0];
    self.gradientLayer = gradient;

    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.anchorPoint = CGPointMake(0.5, 0.5);
    ring.fillColor = nil;
    ring.lineWidth = 1.5;
    [self.layer addSublayer:ring];
    self.ringLayer = ring;

    [self setTitle:@"6x0k" forState:UIControlStateNormal];
    [self setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightHeavy];
    self.titleLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.35];
    self.titleLabel.shadowOffset = CGSizeMake(0, 1);
    self.accessibilityLabel = @"6x0k Space öffnen";
    [self xbApplyOpen:NO animated:NO];
}

- (NSArray *)xbGradientColorsForOpen:(BOOL)open {
    if (open) {
        return @[ (id)[UIColor colorWithRed:0.36 green:0.24 blue:0.78 alpha:0.96].CGColor,
                  (id)[UIColor colorWithRed:0.16 green:0.14 blue:0.38 alpha:0.98].CGColor ];
    }
    return @[ (id)[UIColor colorWithRed:0.22 green:0.66 blue:0.98 alpha:0.95].CGColor,
              (id)[UIColor colorWithRed:0.20 green:0.32 blue:0.82 alpha:0.97].CGColor ];
}

- (void)xbApplyOpen:(BOOL)open animated:(BOOL)animated {
    CGFloat duration = animated ? 0.30 : 0.0;
    [CATransaction begin];
    [CATransaction setAnimationDuration:duration];
    self.gradientLayer.colors = [self xbGradientColorsForOpen:open];
    self.ringLayer.strokeColor = open
        ? [UIColor colorWithWhite:1.0 alpha:0.35].CGColor
        : [UIColor colorWithRed:0.65 green:0.92 blue:1.00 alpha:0.85].CGColor;
    self.layer.borderWidth = open ? 1.0 : 1.5;
    self.layer.borderColor = [UIColor colorWithRed:0.73 green:0.90 blue:0.99 alpha:open ? 0.35 : 0.55].CGColor;
    [CATransaction commit];

    if (open) {
        [self.ringLayer removeAnimationForKey:@"xbPulse"];
        self.ringLayer.opacity = 0.55;
    } else {
        self.ringLayer.opacity = 1.0;
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @0.95;
        pulse.toValue = @0.25;
        pulse.duration = 1.6;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.ringLayer addAnimation:pulse forKey:@"xbPulse"];
    }
}

- (void)setOpen:(BOOL)open animated:(BOOL)animated {
    if (self.openState == open && self.gradientLayer) return;
    self.openState = open;
    [self setTitle:(open ? @"✕" : @"6x0k") forState:UIControlStateNormal];
    self.titleLabel.font = [UIFont systemFontOfSize:(open ? 16.0 : 13.0) weight:UIFontWeightHeavy];
    self.accessibilityLabel = open ? @"6x0k Space schließen" : @"6x0k Space öffnen";
    [self xbApplyOpen:open animated:animated];
    if (animated) {
        // Small spring pop so the state change is felt, not just seen.
        self.transform = CGAffineTransformMakeScale(0.88, 0.88);
        [UIView animateWithDuration:0.45 delay:0.0
             usingSpringWithDamping:0.55 initialSpringVelocity:0.8
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat size = MIN(self.bounds.size.width, self.bounds.size.height);
    self.layer.cornerRadius = size / 2.0;
    self.gradientLayer.frame = self.bounds;
    self.gradientLayer.cornerRadius = size / 2.0;

    CGFloat inset = 4.5;
    CGRect ringRect = CGRectInset(self.bounds, inset, inset);
    self.ringLayer.frame = self.bounds;
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:
        CGPointMake(CGRectGetMidX(ringRect), CGRectGetMidY(ringRect))
                                                        radius:(MIN(ringRect.size.width, ringRect.size.height) / 2.0)
                                                    startAngle:0
                                                      endAngle:(CGFloat)(2.0 * M_PI)
                                                     clockwise:YES];
    self.ringLayer.path = path.CGPath;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.didDrag = NO;
    [UIView animateWithDuration:0.15 delay:0.0 options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = CGAffineTransformMakeScale(0.92, 0.92);
    } completion:nil];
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
        self.transform = CGAffineTransformIdentity;
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.didDrag) {
        [NSUserDefaults.standardUserDefaults setObject:NSStringFromCGPoint(self.center)
                                                forKey:kXbButtonCenterKey];
    }
    [UIView animateWithDuration:0.35 delay:0.0 usingSpringWithDamping:0.6 initialSpringVelocity:0.9
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
    [super touchesEnded:touches withEvent:event];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.didDrag = NO;
    [UIView animateWithDuration:0.25 animations:^{
        self.transform = CGAffineTransformIdentity;
    }];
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
@property (nonatomic) BOOL clientOpen;
/// Second tap while the presentation animation is still running: close the
/// client as soon as it finished presenting instead of ignoring the tap.
@property (nonatomic) BOOL pendingCloseAfterPresent;
@property (nonatomic) BOOL autoOpen;
@property (nonatomic) BOOL showButton;
@property (nonatomic, strong, nullable) XbOverlayWindow *overlayWindow;
@property (nonatomic, strong, nullable) XbDragButton *button;
@property (nonatomic, strong, nullable) UINavigationController *presentedClient;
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
    button.frame = CGRectMake(0, 0, 56, 56);
    // Appearance (gradient, glow, pulsing ring, "6x0k" title) is set up by the
    // button itself — see -[XbDragButton xbSetupAppearance].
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

/// One tap shows the tool, the next tap hides it again. The button switches
/// to its ✕ look while the client is up so the toggle state is obvious.
- (void)buttonPressed {
    XbTweakStage(@"webclient:toggle", @"tap (open=%d presenting=%d)", self.clientOpen, self.presenting);
    [self xbHapticTap];
    if (self.clientOpen) {
        [self dismissWebClient];
    } else if (self.presenting) {
        // Tap arrived during the presentation animation — remember it and
        // close right after presenting finished (handled in the completion).
        self.pendingCloseAfterPresent = YES;
    } else {
        [self presentWebClient];
    }
}

- (void)xbHapticTap {
    @try {
        UIImpactFeedbackGenerator *generator =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [generator prepare];
        [generator impactOccurred];
    } @catch (NSException *exception) {
        // Haptics are decoration only — never let them break the toggle.
    }
}

- (void)updateButtonAppearance {
    [self.button setOpen:self.clientOpen animated:YES];
}

- (void)dismissWebClient {
    UINavigationController *nav = self.presentedClient;
    if (!nav) {
        // Nothing tracked (should not happen — presentWebClient stores the
        // navigation controller): fall back to the topmost visible controller
        // inside the presented client.
        UIViewController *top = XbTweakTopViewController();
        nav = top.navigationController ?: (UINavigationController *)top;
        if (!nav) {
            self.clientOpen = NO;
            [self updateButtonAppearance];
            return;
        }
    }
    if (nav.isBeingDismissed) return;
    if (nav.isBeingPresented) {
        self.pendingCloseAfterPresent = YES;
        return;
    }

    XbTweakStage(@"webclient:close", @"button toggled closed");
    __weak typeof(self) weakSelf = self;
    @try {
        [nav dismissViewControllerAnimated:YES completion:^{
            XbTweakStage(@"webclient:close", @"dismissed via button");
            weakSelf.presenting = NO;
            weakSelf.clientOpen = NO;
            weakSelf.presentedClient = nil;
            weakSelf.pendingCloseAfterPresent = NO;
            [weakSelf updateButtonAppearance];
        }];
    } @catch (NSException *exception) {
        XbTweakLog(@"dismissing the web client threw %@: %@", exception.name, exception.reason);
        self.presenting = NO;
        self.clientOpen = NO;
        self.presentedClient = nil;
        [self updateButtonAppearance];
    }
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
    if (self.presenting || self.clientOpen) return;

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
        weakSelf.clientOpen = NO;
        weakSelf.presentedClient = nil;
        weakSelf.pendingCloseAfterPresent = NO;
        [weakSelf updateButtonAppearance];
        // The user closed the client deliberately — don't auto-open again.
        weakSelf.autoOpen = NO;
    };

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:webClient];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    self.presenting = YES;
    self.presentedClient = nav;
    self.pendingCloseAfterPresent = NO;

    XbTweakStage(@"webclient:open", @"presenting from %@ in %@",
                 NSStringFromClass([top class]), NSStringFromClass([top.view.window class]));

    @try {
        [top presentViewController:nav animated:YES completion:^{
            if (top.presentedViewController != nav) {
                // Presentation was refused (e.g. another transition in progress).
                weakSelf.presenting = NO;
                weakSelf.clientOpen = NO;
                weakSelf.presentedClient = nil;
                weakSelf.pendingCloseAfterPresent = NO;
                [weakSelf updateButtonAppearance];
                XbTweakLog(@"fallback web client presentation failed");
            } else {
                XbTweakStage(@"webclient:opened", @"visible");
                weakSelf.clientOpen = YES;
                [weakSelf updateButtonAppearance];
                if (weakSelf.pendingCloseAfterPresent) {
                    // Second tap already arrived during the animation.
                    [weakSelf dismissWebClient];
                }
            }
        }];
    } @catch (NSException *exception) {
        // e.g. "Attempt to present ... whose view is not in the window hierarchy"
        // — never let that kill the app.
        self.presenting = NO;
        self.clientOpen = NO;
        self.presentedClient = nil;
        self.pendingCloseAfterPresent = NO;
        [self updateButtonAppearance];
        XbTweakLog(@"presenting the web client threw %@: %@", exception.name, exception.reason);
        [self presentNotice:[NSString stringWithFormat:@"Web-Client konnte nicht geöffnet werden: %@",
                             exception.reason ?: exception.name]];
    }
}

@end
