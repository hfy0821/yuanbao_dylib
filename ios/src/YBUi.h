//
//  YBUi.h
//  宿主 App 内的界面快照与交互（等价于 Android 版 Ui + 无障碍点击）
//
//  两条通道：
//   1) 视图/AX 树快照（原生控件）——view 树 + accessibilityElements
//   2) WKWebView 里的 H5 内容由 YBWeb 的 JS 桥负责（见 YBWeb.h）
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "YBDefines.h"

@interface YBItem : NSObject
@property (nonatomic, weak) UIView *view;      ///< 对应的原生视图（AX 元素可能没有）
@property (nonatomic, strong) id element;      ///< UIAccessibilityElement（若有）
@property (nonatomic, copy) NSString *text;    ///< 合并后的可见文本
@property (nonatomic, copy) NSString *ident;   ///< accessibilityIdentifier
@property (nonatomic, assign) CGRect frame;    ///< 屏幕坐标
@property (nonatomic, assign) CGPoint point;   ///< 可点击点（屏幕坐标）
@property (nonatomic, assign) BOOL tappable;
@end

@interface YBUi : NSObject

/// 当前前台窗口的界面快照（不含助手自己的悬浮面板）
+ (NSArray<YBItem *> *)snapshot;

/// 用于日志描述：Top 屏可读文本拼接
+ (NSString *)describeScreen;

/// 视图自身可见文本（UILabel/UIButton/UITextField/UITextView/AX label）
+ (NSString *)textOfView:(UIView *)view;

/// 按文本查找：exact=YES 全等，NO 包含；返回最优项（最深、最小、可点优先）
+ (YBItem *)findText:(NSString *)text inItems:(NSArray<YBItem *> *)items exact:(BOOL)exact;

/// 按 accessibilityIdentifier 查找
+ (YBItem *)findIdent:(NSString *)ident inItems:(NSArray<YBItem *> *)items;

/// 是否屏幕上存在该文本
+ (BOOL)screenHasText:(NSString *)text exact:(BOOL)exact;

/// 点击（UIControl 事件 / 手势识别器 / AX 激活 / 父级控件兜底）
+ (BOOL)tapItem:(YBItem *)item;

/// 输入文本：找可编辑控件（优先 placeholder 命中 hint）
+ (BOOL)inputText:(NSString *)text nearHint:(NSString *)hint;

/// 滚动：找面积最大的可视 UIScrollView 并改 contentOffset
+ (BOOL)scrollBy:(CGFloat)delta;

/// 正在生成回复（有“停止生成/中断”类按钮）
+ (BOOL)isGenerating;

@end
