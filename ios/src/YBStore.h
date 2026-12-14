//
//  YBStore.h
//  本地状态：运行日志、任务勾选、面板位置、规则覆盖
//

#import <Foundation/Foundation.h>
#import "YBDefines.h"

/// 日志追加后发出的通知（object 为新增行字符串）
extern NSString *const YBDidLogNotification;

@interface YBStore : NSObject

+ (instancetype)shared;

#pragma mark - 日志

- (void)appendLog:(NSString *)message;
/// 最近一次运行日志（纯文本）
- (NSString *)lastRunLog;
/// 最近 7 天日志（纯文本）
- (NSString *)recentLog;
- (void)clearLogs;
/// 开启新一轮运行，写分隔头
- (void)beginSession:(NSString *)label;

#pragma mark - 配置

- (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)def;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key defaultValue:(NSInteger)def;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
- (NSString *)stringForKey:(NSString *)key;
- (void)setString:(NSString *)value forKey:(NSString *)key;
- (id)objectForKey:(NSString *)key;
- (void)setObject:(id)object forKey:(NSString *)key;
- (void)removeKey:(NSString *)key;

#pragma mark - 任务勾选

- (BOOL)isTaskSelected:(NSString *)taskId;
- (void)setTaskSelected:(NSString *)taskId selected:(BOOL)selected;

@end
