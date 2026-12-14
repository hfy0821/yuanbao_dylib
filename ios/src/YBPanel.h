//
//  YBPanel.h
//  悬浮控制面板（贴在元宝界面上的小圆球 + 展开控制台）
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "YBDefines.h"

@interface YBPanel : NSObject

+ (instancetype)shared;

/// 安装悬浮窗（需在主线程调用）
- (void)install;

/// 面板是否已安装
@property (nonatomic, assign, readonly) BOOL installed;

@end
