#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// ARM64e PAC-safe Objective-C helper to open the host app URL scheme from a Keyboard Extension.
/// Uses standard objc_msgSend instead of Swift IMP unsafeBitCast (which crashes under arm64e PAC).
BOOL LVKeyboardOpenURL(UIResponder *responder, NSURL *url, void (^ _Nullable completion)(BOOL success));

NS_ASSUME_NONNULL_END
