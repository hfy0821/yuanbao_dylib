//
//  YBEntry.m
//  注入入口：__attribute__((constructor)) 在宿主 App 启动时执行
//
//  不依赖 CydiaSubstrate / ElleKit / libhooker：
//  全部逻辑走 libobjc 运行时 + UIKit 公共 API。
//

#import "YBDefines.h"
#import "YBStore.h"
#import "YBWeb.h"
#import "YBPanel.h"

static BOOL YBInstalled = NO;

static void YBInstallPanel(void) {
    if (YBInstalled) {
        return;
    }
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            YBInstallPanel();
        });
        return;
    }
    YBInstalled = YES;
    @try {
        [[YBPanel shared] install];
    } @catch (NSException *exception) {
        YBLogLine(@"面板安装失败：%@", exception.reason ?: exception.name);
        YBInstalled = NO;
    }
}

__attribute__((constructor))
static void YBEntryInit(void) {
    @autoreleasepool {
        if (!YBHostAppAllowed()) {
            return;
        }

        NSBundle *bundle = [NSBundle mainBundle];
        NSString *version = bundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?";
        YBLogLine(@"注入成功 · %@ v%@ · 助手已加载", bundle.bundleIdentifier, version);

        // 必须在元宝创建任何 WKWebView 之前装好 JS 注入钩子
        @try {
            [YBWeb installHook];
        } @catch (NSException *exception) {
            YBLogLine(@"JS 通道安装失败：%@", exception.reason ?: exception.name);
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            NSNotificationCenter *center = [NSNotificationCenter defaultCenter];

            [center addObserverForName:UIApplicationDidFinishLaunchingNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(__unused NSNotification *note) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    YBInstallPanel();
                });
            }];

            // 兜底：注入晚于 App 启动完成时，靠窗口出现事件触发
            [center addObserverForName:UIWindowDidBecomeKeyNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(__unused NSNotification *note) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    YBInstallPanel();
                });
            }];

            // 再兜一层：App 早已启动（热重载 / 二次注入）
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                YBInstallPanel();
            });
        });
    }
}
