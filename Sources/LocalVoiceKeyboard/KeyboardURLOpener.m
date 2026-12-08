#import "KeyboardURLOpener.h"

@protocol LVExternalURLOpening <NSObject>
- (void)openURL:(NSURL *)url
        options:(NSDictionary<NSString *, id> *)options
completionHandler:(void (^ _Nullable)(BOOL success))completion;
@end

BOOL LVKeyboardOpenURL(UIResponder *responder, NSURL *url, void (^ _Nullable completion)(BOOL success)) {
    if (!responder || !url) {
        if (completion) { completion(NO); }
        return NO;
    }
    SEL modernSel = NSSelectorFromString(@"openURL:options:completionHandler:");
    SEL legacySel = NSSelectorFromString(@"openURL:");
    UIResponder *cur = responder;
    while (cur != nil) {
        if ([cur respondsToSelector:modernSel]) {
            [(id<LVExternalURLOpening>)cur openURL:url options:@{} completionHandler:completion];
            return YES;
        }
        if ([cur respondsToSelector:legacySel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [cur performSelector:legacySel withObject:url];
#pragma clang diagnostic pop
            if (completion) { completion(YES); }
            return YES;
        }
        cur = cur.nextResponder;
    }
    if (completion) { completion(NO); }
    return NO;
}
