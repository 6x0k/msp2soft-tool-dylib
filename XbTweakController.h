//
//  XbTweakController.h
//  6x0k Space — overlay button + fallback web client.
//

#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface XbTweakController : NSObject

+ (instancetype)sharedController;

/// Schedules the floating button and the optional auto-open.
- (void)start;

/// Called by the bridge as soon as the tool was injected into a host web view.
- (void)noteInjectedWebView:(WKWebView *)webView;

/// Presents the built-in MSP2 web client (full screen).
- (void)presentWebClient;

@end

NS_ASSUME_NONNULL_END
