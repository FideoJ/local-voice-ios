#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// ARM64e PAC-safe Objective-C helper to open the host app URL scheme from a Keyboard Extension.
/// Targets UIApplication explicitly (skipping UIWindowScene whose options type differs).
BOOL LVKeyboardOpenURL(UIResponder *responder, NSURL *url, void (^ _Nullable completion)(BOOL success));

/// Safely reads the current host application's bundle identifier (e.g. com.tencent.xin for WeChat)
/// so LocalVoice can automatically jump back after warming up the audio channel.
NSString * _Nullable LVKeyboardHostBundleIdentifier(UIViewController *vc);

NS_ASSUME_NONNULL_END
