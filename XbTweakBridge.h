//
//  XbTweakBridge.h
//  6x0k Space — native side of the chrome.* bridge inside the MSP2 app.
//

#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Name of the WKScriptMessageHandler used by bridge.js / xbhook.js.
FOUNDATION_EXPORT NSString * const XbTweakBridgeMessageName;

@interface XbTweakBridge : NSObject <WKScriptMessageHandler>

+ (instancetype)sharedBridge;

/// Adds bridge.js + xbhook.js as document-start scripts and registers the
/// xbBridge message handler. Called from the WKWebView hook *before* the web
/// view is created. Returns YES when the configuration was new.
- (BOOL)attachToConfiguration:(WKWebViewConfiguration *)configuration;

/// Like -attachToConfiguration: but also adds seed/stub/boot/app at document
/// start. Used by the built-in fallback web client.
- (BOOL)attachFullToolToConfiguration:(WKWebViewConfiguration *)configuration;

/// Marks a configuration as "handled" without adding anything. Used for the
/// diagnostic mode that opens the fallback client without any tweak scripts.
- (void)skipConfiguration:(WKWebViewConfiguration *)configuration;

/// Injects seed.js -> stub.js -> boot.js -> app.js into a live web view.
/// Safe to call repeatedly; every web view is only injected once.
- (void)injectToolIntoWebView:(WKWebView *)webView;

/// Bookkeeping only (used for logging / diagnostics).
- (void)bindWebView:(WKWebView *)webView;

/// Contents of a resource file from the tweak's resource directory.
- (nullable NSString *)scriptNamed:(NSString *)filename;

@end

NS_ASSUME_NONNULL_END
