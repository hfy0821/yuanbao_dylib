//
//  YBEngine.h
//  规则驱动的任务执行引擎
//

#import <Foundation/Foundation.h>
#import "YBDefines.h"

/// 运行结束（成功或失败）后发出，object 为报告正文
extern NSString *const YBDidFinishRunNotification;

@interface YBEngine : NSObject

+ (instancetype)shared;

@property (atomic, assign, readonly, getter=isRunning) BOOL running;

/// 解析后的任务定义（id / name / steps）
- (NSArray<NSDictionary *> *)taskDefinitions;

/// 规则原文（用于导出/编辑）
- (NSString *)rulesJSON;
- (void)saveRulesJSON:(NSString *)json;

/// 后台开始执行；taskIds 为空表示全部已勾选任务
- (void)startWithTaskIds:(NSArray<NSString *> *)taskIds checkOnly:(BOOL)checkOnly;
- (void)stop;

@end
