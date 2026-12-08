#import "KeyboardURLOpener.h"

@protocol LVAppURLOpening <NSObject>
- (void)openURL:(NSURL *)url
        options:(NSDictionary<NSString *, id> *)options
completionHandler:(void (^ _Nullable)(BOOL success))completion;
@end

@protocol LVSceneURLOpening <NSObject>
- (void)openURL:(NSURL *)url
        options:(id _Nullable)options
completionHandler:(void (^ _Nullable)(BOOL success))completion;
@end

BOOL LVKeyboardOpenURL(UIResponder *responder, NSURL *url, void (^ _Nullable completion)(BOOL success)) {
    if (!responder || !url) {
        if (completion) { completion(NO); }
        return NO;
    }

    SEL modernSel = NSSelectorFromString(@"openURL:options:completionHandler:");
    SEL legacySel = NSSelectorFromString(@"openURL:");
    Class appClass = NSClassFromString(@"UIApplication");
    Class sceneClass = NSClassFromString(@"UIScene");

    UIResponder *foundApp = nil;
    UIResponder *foundScene = nil;

    // Walk the full responder chain first: UIWindowScene sits BEFORE UIApplication and shares the
    // same selector `openURL:options:completionHandler:`, but expects UISceneOpenExternalURLOptions
    // instead of NSDictionary (passing @{} to UIWindowScene crashes with unrecognized selector).
    UIResponder *cur = responder;
    while (cur != nil) {
        if (appClass && [cur isKindOfClass:appClass]) {
            foundApp = cur;
            break;
        }
        if (!foundScene && sceneClass && [cur isKindOfClass:sceneClass]) {
            foundScene = cur;
        }
        cur = cur.nextResponder;
    }

    @try {
        if (foundApp) {
            if ([foundApp respondsToSelector:modernSel]) {
                [(id<LVAppURLOpening>)foundApp openURL:url options:@{} completionHandler:completion];
                return YES;
            }
            if ([foundApp respondsToSelector:legacySel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [foundApp performSelector:legacySel withObject:url];
#pragma clang diagnostic pop
                if (completion) { completion(YES); }
                return YES;
            }
        }
        if (foundScene && [foundScene respondsToSelector:modernSel]) {
            // Pass nil (valid nullable UISceneOpenExternalURLOptions), NEVER @{}
            [(id<LVSceneURLOpening>)foundScene openURL:url options:nil completionHandler:completion];
            return YES;
        }
    } @catch (NSException *exception) {
        if (completion) { completion(NO); }
        return NO;
    }

    if (completion) { completion(NO); }
    return NO;
}
