// SourceBox LiveContainer AddOn constructor.
//
// Registration only — no heavy work here, and every step is
// guarded so a missing/changed host interface can never take
// LiveContainer down with the plugin. The tab page itself is
// built lazily by the Swift side when the user opens it.
//
// Host identity check mirrors the built-in source AddOn
// (LCSourceManagerAddOnMain.m): it checks the app URL scheme,
// NOT the bundle identifier. A sideload-signed LiveContainer
// has a team-ID suffix appended to its bundle ID
// (com.kdt.livecontainer.<TEAMID>), so an exact bundle-ID
// match silently never registers — that was the first
// version's bug. Accept the livecontainer scheme anywhere in
// CFBundleURLTypes, or the bundle-ID prefix as a fallback.
//
// Every step appends to Documents/SourceBox/addon.log so a
// device run that fails to show the tab can be diagnosed
// from the log alone.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <stdio.h>

extern UIViewController *SourceBoxAddOnMakeViewController(void);

// Host interface, looked up at runtime; never linked.
// Signature copied verbatim from LCUITweakHelper.h upstream.
@interface LCUITweakHelper : NSObject
+ (void)registerTabBarItem:(UIViewController * (^)(void))vcBuilder
                       tag:(NSString *)tag
              tabBarText:(NSString *)tabBarText
       tabBarSystemImage:(NSString *)tabBarSystemImage;
+ (NSArray *)tabBarItems;
@end

static void SourceBoxAddOnLog(NSString *message) {
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSURL *documents = [fm URLsForDirectory:NSDocumentDirectory
                                      inDomains:NSUserDomainMask].firstObject;
        if (!documents) return;
        NSURL *dir = [documents URLByAppendingPathComponent:@"SourceBox" isDirectory:YES];
        [fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *logURL = [dir URLByAppendingPathComponent:@"addon.log"];
        NSString *line = [NSString stringWithFormat:@"%@ %@\n",
                          [NSDate date], message];
        FILE *file = fopen(logURL.fileSystemRepresentation, "a");
        if (file) {
            fputs(line.UTF8String, file);
            fclose(file);
        }
    } @catch (__unused NSException *exception) {
    }
}

static BOOL SourceBoxAddOnRegistered = NO;

// 1.0.113 (Jonny: 安装绝不跳 App 页): while a SourceBox
// install is in flight, swallow the host's own
// selectTab:@"apps" (LCAppListView's install receiver
// switches tabs on InstallAppNotification). Every other
// tag — including our own @"sourcebox" — passes through.
// Swift side flips this via dlsym around the notification.
static volatile BOOL SourceBoxAddOnSuppressAppsTab = NO;
__attribute__((visibility("default")))
void SourceBoxAddOnSetSuppressAppsTab(BOOL suppress) {
    SourceBoxAddOnSuppressAppsTab = suppress;
}

static void SourceBoxAddOnInstallSelectTabGuard(Class helper) {
    static BOOL installed = NO;
    if (installed || !helper) return;
    Method method = class_getClassMethod(helper, @selector(selectTab:));
    if (!method) {
        SourceBoxAddOnLog(@"selectTab guard: host has no selectTab:, skip");
        return;
    }
    IMP original = method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^(id self, NSString *tag) {
        if (SourceBoxAddOnSuppressAppsTab && [tag isEqualToString:@"apps"]) {
            SourceBoxAddOnLog(@"selectTab guard: swallowed apps switch during install");
            return;
        }
        ((void (*)(id, SEL, NSString *))original)(self, @selector(selectTab:), tag);
    });
    method_setImplementation(method, replacement);
    installed = YES;
    SourceBoxAddOnLog(@"selectTab guard installed");
}


static BOOL SourceBoxAddOnTryRegister(NSString *phase) {
    if (SourceBoxAddOnRegistered) return YES;

    NSBundle *mainBundle = [NSBundle mainBundle];
    NSString *bundleID = mainBundle.bundleIdentifier ?: @"(nil)";
    NSMutableArray<NSString *> *schemes = [NSMutableArray array];
    for (NSDictionary *urlType in mainBundle.infoDictionary[@"CFBundleURLTypes"]) {
        if ([urlType isKindOfClass:[NSDictionary class]]) {
            for (NSString *scheme in urlType[@"CFBundleURLSchemes"]) {
                if ([scheme isKindOfClass:[NSString class]]) {
                    [schemes addObject:scheme];
                }
            }
        }
    }
    BOOL schemeMatch = [schemes containsObject:@"livecontainer"];
    BOOL bundleIDMatch = [bundleID isEqualToString:@"com.kdt.livecontainer"] ||
                         [bundleID hasPrefix:@"com.kdt.livecontainer."];
    Class helper = NSClassFromString(@"LCUITweakHelper");
    BOOL helperReady = helper &&
        [helper respondsToSelector:@selector(registerTabBarItem:tag:tabBarText:tabBarSystemImage:)];

    SourceBoxAddOnLog([NSString stringWithFormat:
        @"[%@] constructor check bundleID=%@ schemes=%@ schemeMatch=%d bundleIDMatch=%d helper=%@ ready=%d",
        phase, bundleID, [schemes componentsJoinedByString:@","],
        schemeMatch, bundleIDMatch,
        helper ? NSStringFromClass(helper) : @"(nil)", helperReady]);

    if (!schemeMatch && !bundleIDMatch) {
        SourceBoxAddOnLog([NSString stringWithFormat:
            @"[%@] not LiveContainer host, skip registration", phase]);
        return YES; // Not our host; retrying will not change that.
    }
    if (!helperReady) {
        return NO; // Caller retries; host UI framework may not be loaded yet.
    }

    SourceBoxAddOnInstallSelectTabGuard(helper);
    [(Class)helper registerTabBarItem:^UIViewController * {
        SourceBoxAddOnLog(@"tab builder invoked");
        return SourceBoxAddOnMakeViewController();
    } tag:@"sourcebox" tabBarText:@"SourceBox" tabBarSystemImage:@"books.vertical"];
    SourceBoxAddOnRegistered = YES;

    NSString *items = @"(unavailable)";
    if ([helper respondsToSelector:@selector(tabBarItems)]) {
        NSMutableArray<NSString *> *tags = [NSMutableArray array];
        for (id item in [helper tabBarItems]) {
            NSString *tag = [item valueForKey:@"tag"];
            if (tag) [tags addObject:tag];
        }
        items = [tags componentsJoinedByString:@","];
    }
    SourceBoxAddOnLog([NSString stringWithFormat:
        @"[%@] registered tag=sourcebox, host tabBarItems=[%@]", phase, items]);
    return YES;
}

__attribute__((constructor))
static void SourceBoxAddOnConstructor(void) {
    @autoreleasepool {
        SourceBoxAddOnLog(@"constructor reached (SourceBox AddOn 1.0.97 fix1)");
        if (SourceBoxAddOnTryRegister(@"constructor")) {
            return;
        }
        // LCUITweakHelper lives in LiveContainerSwiftUI, which the
        // host dlopens before TweakLoader loads AddOns, so this is
        // only a safety net for load-order changes upstream.
        __block NSInteger attempt = 0;
        __block void (^retry)(void);
        retry = ^{
            attempt++;
            if (SourceBoxAddOnTryRegister(
                    [NSString stringWithFormat:@"retry-%ld", (long)attempt])) {
                return;
            }
            if (attempt < 20) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                              (int64_t)(0.5 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), retry);
            } else {
                SourceBoxAddOnLog(@"giving up: LCUITweakHelper never became ready");
            }
        };
        dispatch_async(dispatch_get_main_queue(), retry);
    }
}
