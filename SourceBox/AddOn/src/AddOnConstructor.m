// SourceBox LiveContainer AddOn constructor.
//
// Registration only — no heavy work here, and every step is
// guarded so a missing/changed host interface can never take
// LiveContainer down with the plugin. The tab page itself is
// built lazily by the Swift side when the user opens it.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

extern UIViewController *SourceBoxAddOnMakeViewController(void);

__attribute__((constructor))
static void SourceBoxAddOnConstructor(void) {
    @autoreleasepool {
        // Only inside LiveContainer.
        if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.kdt.livecontainer"]) {
            return;
        }
        Class helper = NSClassFromString(@"LCUITweakHelper");
        SEL selector = NSSelectorFromString(@"registerTabBarItem:tag:tabBarText:tabBarSystemImage:");
        if (!helper || ![helper respondsToSelector:selector]) {
            return;
        }
        UIViewController * (^builder)(void) = ^UIViewController * {
            return SourceBoxAddOnMakeViewController();
        };
        NSMethodSignature *signature = [helper methodSignatureForSelector:selector];
        if (!signature) {
            return;
        }
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
        invocation.target = helper;
        invocation.selector = selector;
        [invocation setArgument:&builder atIndex:2];
        NSString *tag = @"sourcebox";
        NSString *text = @"源";
        NSString *image = @"books.vertical";
        [invocation setArgument:&tag atIndex:3];
        [invocation setArgument:&text atIndex:4];
        [invocation setArgument:&image atIndex:5];
        [invocation retainArguments];
        [invocation invoke];
    }
}
