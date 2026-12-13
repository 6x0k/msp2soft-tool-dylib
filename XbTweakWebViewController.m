//
//  XbTweakWebViewController.m
//  6x0k Space — embedded MSP2 web client shown from the floating button.
//

#import "XbTweakWebViewController.h"
#import "XbTweakBridge.h"
#import "XbTweakCommon.h"

static NSString * const kXbDefaultHomeURL = @"https://www.moviestarplanet2.com/";

// Desktop UA: MSP2 then serves the full web client (the one the extension
// targets) instead of a mobile/"get the app" page.
static NSString * const kXbDesktopUserAgent =
    @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    @"AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Safari/605.1.15";

@interface XbTweakWebViewController ()
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic) NSUInteger contentCrashes;
@end

@implementation XbTweakWebViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    XbTweakStage(@"webclient:viewDidLoad", @"begin");

    self.title = @"6x0k Space";
    self.view.backgroundColor = UIColor.blackColor;

    // The web view continues underneath the bar (see below), so the bar must
    // not be an opaque slab: translucent blur + a whisper of dark tint reads as
    // a floating glass strip over the page instead of a black block.
    self.edgesForExtendedLayout = UIRectEdgeAll;
    self.extendedLayoutIncludesOpaqueBars = YES;
    [self xbConfigureTransparentNavigationBar];

    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                      target:self
                                                      action:@selector(closePressed)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                      target:self
                                                      action:@selector(reloadPressed)];

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.allowsInlineMediaPlayback = YES;
    if (@available(iOS 10.0, *)) {
        configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    }

    // Diagnostic switch: opens the fallback client without any tweak scripts.
    // If the app stops crashing in that mode, the crash is caused by the
    // injected tool; otherwise it is WKWebView itself.
    if (XbTweakPlainClientEnabled()) {
        [[XbTweakBridge sharedBridge] skipConfiguration:configuration];
        XbTweakStage(@"webclient:plain-mode", @"tool disabled (NoToolInClient)");
    } else {
        [[XbTweakBridge sharedBridge] attachFullToolToConfiguration:configuration];
        XbTweakStage(@"webclient:configured", @"scripts attached");
    }

    self.webView = [[WKWebView alloc] initWithFrame:self.view.bounds configuration:configuration];
    XbTweakStage(@"webclient:webview", @"created %@", self.webView);

    self.webView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.webView.customUserAgent = kXbDesktopUserAgent;
    self.webView.allowsBackForwardNavigationGestures = YES;
    self.webView.scrollView.minimumZoomScale = 1.0;
    self.webView.scrollView.maximumZoomScale = 4.0;
    self.webView.opaque = NO;
    self.webView.backgroundColor = UIColor.blackColor;
    [self.view addSubview:self.webView];

    NSURL *url = [self homeURL];
    XbTweakStage(@"webclient:load", @"requesting %@", url.absoluteString ?: @"(nil)");
    if (url) {
        [self.webView loadRequest:[NSURLRequest requestWithURL:url]];
    }
}

/// Semi-transparent bar: ultra-thin dark blur with a barely-there tint and no
/// separator line. Applies to the standard, scroll-edge and compact slots so
/// the bar stays glassy in every state (including at scroll position top).
- (void)xbConfigureTransparentNavigationBar {
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!bar) return;

    bar.translucent = YES;
    bar.tintColor = UIColor.whiteColor;

    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        appearance.backgroundEffect =
            [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
        appearance.backgroundColor = [UIColor colorWithRed:0.01 green:0.02 blue:0.05 alpha:0.22];
        appearance.shadowColor = UIColor.clearColor;
        appearance.titleTextAttributes = @{
            NSForegroundColorAttributeName: UIColor.whiteColor,
            NSFontAttributeName: [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold],
        };
        bar.standardAppearance = appearance;
        bar.scrollEdgeAppearance = appearance;
        if (@available(iOS 15.0, *)) {
            bar.compactAppearance = appearance;
            bar.compactScrollEdgeAppearance = appearance;
        }
    } else {
        bar.barTintColor = [UIColor colorWithRed:0.01 green:0.02 blue:0.05 alpha:0.32];
    }
}

- (NSURL *)homeURL {
    id configured = XbTweakPreferences()[@"HomeURL"];
    if ([configured isKindOfClass:[NSString class]]) {
        NSURL *url = [NSURL URLWithString:configured];
        if (url && (url.scheme.length > 0)) return url;
    }
    return [NSURL URLWithString:kXbDefaultHomeURL];
}

- (void)closePressed {
    XbTweakStage(@"webclient:close", @"user closed");
    void (^done)(void) = ^{
        if (self.onClose) self.onClose();
    };
    if (self.navigationController.presentingViewController) {
        [self.navigationController dismissViewControllerAnimated:YES completion:done];
    } else {
        [self dismissViewControllerAnimated:YES completion:done];
    }
}

- (void)reloadPressed {
    if (self.webView.URL) {
        [self.webView reload];
    } else {
        [self.webView loadRequest:[NSURLRequest requestWithURL:[self homeURL]]];
    }
}

#pragma mark - WKNavigationDelegate

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
    XbTweakStage(@"webclient:nav-start", @"%@", webView.URL.absoluteString ?: @"(nil)");
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    XbTweakStage(@"webclient:nav-finish", @"%@ (title %@)",
                 webView.URL.absoluteString ?: @"(nil)", webView.title ?: @"(nil)");
}

- (void)webView:(WKWebView *)webView
    didFailProvisionalNavigation:(WKNavigation *)navigation
                       withError:(NSError *)error {
    XbTweakLog(@"provisional navigation failed: %@", error.localizedDescription);
}

- (void)webView:(WKWebView *)webView
    didFailNavigation:(WKNavigation *)navigation
            withError:(NSError *)error {
    XbTweakLog(@"navigation failed: %@", error.localizedDescription);
}

- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    // Keep everything inside the embedded client (no Safari hand-off).
    decisionHandler(WKNavigationActionPolicyAllow);
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    self.contentCrashes += 1;
    XbTweakStage(@"webclient:content-died", @"attempt %lu (%@)",
                 (unsigned long)self.contentCrashes, webView.URL.absoluteString ?: @"(nil)");
    // Reload once; a repeating crash (e.g. a runaway script) must not turn into
    // an endless relaunch loop that gets the app killed.
    if (self.contentCrashes <= 2) {
        [webView reload];
    } else {
        XbTweakLog(@"web content process keeps crashing — giving up");
    }
}

#pragma mark - WKUIDelegate

- (nullable WKWebView *)webView:(WKWebView *)webView
    createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
               forNavigationAction:(WKNavigationAction *)navigationAction
                    windowFeatures:(WKWindowFeatures *)windowFeatures {
    if (navigationAction.targetFrame == nil || !navigationAction.targetFrame.isMainFrame) {
        [webView loadRequest:navigationAction.request];
    }
    return nil;
}

- (void)webView:(WKWebView *)webView
    runJavaScriptAlertPanelWithMessage:(NSString *)message
                      initiatedByFrame:(WKFrameInfo *)frame
                     completionHandler:(void (^)(void))completionHandler {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) { completionHandler(); }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)webView:(WKWebView *)webView
    runJavaScriptConfirmPanelWithMessage:(NSString *)message
                        initiatedByFrame:(WKFrameInfo *)frame
                       completionHandler:(void (^)(BOOL))completionHandler {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen"
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *action) { completionHandler(NO); }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) { completionHandler(YES); }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)webView:(WKWebView *)webView
    runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt
                              defaultText:(NSString *)defaultText
                         initiatedByFrame:(WKFrameInfo *)frame
                        completionHandler:(void (^)(NSString * _Nullable))completionHandler {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
                                                                   message:prompt
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.text = defaultText;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen"
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *action) { completionHandler(nil); }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        completionHandler(alert.textFields.firstObject.text ?: @"");
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
