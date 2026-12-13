//
//  XbTweakWebViewController.h
//  6x0k Space — embedded MSP2 web client shown from the floating button.
//

#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface XbTweakWebViewController : UIViewController <WKNavigationDelegate, WKUIDelegate>

/// Called after the fallback client was dismissed.
@property (nonatomic, copy, nullable) void (^onClose)(void);

@end

NS_ASSUME_NONNULL_END
