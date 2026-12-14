//
//  YBWeb.h
//  WKWebView 的 H5 通道：注入 JS 后可直接按文本查找/点击/填写
//
//  元宝的福利中心、积分商城在 iOS 端多为 H5 承载，
//  H5 内容在原生视图树里不可见，只能靠这条通道操作。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import "YBDefines.h"

@interface YBWeb : NSObject

/// 在 App 创建任何 WKWebView 之前调用一次（YBEntry 里已调用）
+ (void)installHook;

/// 当前 App 内所有 WKWebView（只取已加载、可见的）
+ (NSArray<WKWebView *> *)visibleWebViews;

#pragma mark - JS 通道

+ (BOOL)jsTap:(NSString *)text fuzzy:(BOOL)fuzzy;
+ (BOOL)jsExists:(NSString *)text fuzzy:(BOOL)fuzzy;
+ (BOOL)jsInput:(NSString *)value hint:(NSString *)hint;
+ (BOOL)jsScrollBy:(CGFloat)dy;
+ (NSString *)jsBodyText;

/// 任意 JS 求值（阻塞至返回，最多 5 秒）；需在后台线程调用
+ (id)evaluateIn:(WKWebView *)webView script:(NSString *)script;

/// 生成 JS 字符串字面量（安全转义）
+ (NSString *)jsLiteral:(NSString *)text;

@end
