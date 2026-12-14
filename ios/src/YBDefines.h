//
//  YBDefines.h
//  元宝助手 iOS 注入版（TrollStore / TrollFools 注入腾讯元宝进程）
//
//  说明：本工程不依赖 CydiaSubstrate / ElleKit / libhooker，
//  只使用 libobjc 的 method_exchangeImplementations，因此 TrollStore
//  注入后无需额外越狱依赖即可加载。
//

#ifndef YB_DEFINES_H
#define YB_DEFINES_H

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// 面板窗口 tag，遍历 UI 时用于跳过自己的窗口
#define YB_TAG 0x59424F4C  /* "YBOL" */

/// 本地偏好设置（跟随宿主 App 容器，不跨 App 共享）
#define YB_PREF_SUITE @"com.yuanbao.helper.tweak"

/// 全局日志：写入本地记录并通知悬浮面板刷新
void YBLogLine(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// 在主线程同步执行一段代码；已在主线程则直接执行。
/// 返回 block 的返回值；超时判定为 NO。
BOOL YBRunOnMainBlocking(BOOL (^block)(void));

/// 目标 App 判断：默认只允许元宝（可在面板里强制放开，用于调试）
BOOL YBHostAppAllowed(void);

/// 目标 App 的 Bundle ID 候选（不同版本/渠道可能不同）
NSArray<NSString *> *YBTargetBundleIds(void);

#endif /* YB_DEFINES_H */
