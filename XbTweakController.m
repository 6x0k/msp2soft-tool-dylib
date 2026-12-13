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

    NSDictionary *prefs = XbTweakPreferences();
    id autoOpen = prefs[@"AutoOpen"];
    id showButton = prefs[@"ShowButton"];
    self.autoOpen = autoOpen ? [autoOpen boolValue] : YES;
    self.showButton = showButton ? [showButton boolValue] : YES;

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

    XbTweakLog(@"overlay button installed at %@", NSStringFromCGPoint(button.center));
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

#pragma mark - Fallback web client

- (void)noteInjectedWebView:(WKWebView *)webView {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.didInjectHost) return;
        self.didInjectHost = YES;
        XbTweakLog(@"tool injected into host web view (%@) — auto-open disabled",
                   webView.URL.host ?: @"pending");
    });
}

- (void)maybeAutoOpen {
    if (!self.autoOpen || self.didInjectHost || self.presenting) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    XbTweakLog(@"no host web view injected — opening fallback web client");
    [self presentWebClient];
}

- (void)presentWebClient {
    if (self.presenting) return;

    UIViewController *top = XbTweakTopViewController();
    if (!top) {
        XbTweakLog(@"cannot present: no top view controller");
        return;
    }

    XbTweakWebViewController *webClient = [[XbTweakWebViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    webClient.onClose = ^{
        weakSelf.presenting = NO;
        // The user closed the client deliberately — don't auto-open again.
        weakSelf.autoOpen = NO;
    };

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:webClient];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    self.presenting = YES;

    [top presentViewController:nav animated:YES completion:^{
        if (top.presentedViewController != nav) {
            // Presentation was refused (e.g. another transition in progress).
            weakSelf.presenting = NO;
            XbTweakLog(@"fallback web client presentation failed");
        } else {
            XbTweakLog(@"fallback web client presented");
        }
    }];
}

@end
