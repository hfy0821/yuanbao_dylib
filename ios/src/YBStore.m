//
//  YBStore.m
//

#import "YBStore.h"

NSString *const YBDidLogNotification = @"YBDidLogNotification";

static const NSInteger YBMaxLogEntries = 500;
static const NSInteger YBKeepDays = 7;

static NSUserDefaults *YBDefaults(void) {
    static NSUserDefaults *defaults = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:YB_PREF_SUITE];
        if (!defaults) {
            defaults = [NSUserDefaults standardUserDefaults];
        }
    });
    return defaults;
}

static NSString *YBDayString(NSDate *date) {
    static NSDateFormatter *fmt = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"yyyy-MM-dd";
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return [fmt stringFromDate:date ?: [NSDate date]];
}

static NSString *YBTimeString(NSDate *date) {
    static NSDateFormatter *fmt = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"HH:mm:ss";
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return [fmt stringFromDate:date ?: [NSDate date]];
}

#pragma mark - 全局日志

void YBLogLine(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    [[YBStore shared] appendLog:message];
}

BOOL YBRunOnMainBlocking(BOOL (^block)(void)) {
    if (!block) {
        return NO;
    }
    if ([NSThread isMainThread]) {
        return block();
    }
    __block BOOL result = NO;
    dispatch_semaphore_t sema = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            result = block();
        }
        dispatch_semaphore_signal(sema);
    });
    long timedOut = dispatch_semaphore_wait(sema, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)));
    return timedOut == 0 ? result : NO;
}

NSArray<NSString *> *YBTargetBundleIds(void) {
    return @[ @"com.tencent.hunyuan.app.chat",
              @"com.tencent.hunyuan",
              @"com.tencent.yuanbao" ];
}

BOOL YBHostAppAllowed(void) {
    if ([[YBDefaults() stringForKey:@"allow_all_bundles"] isEqualToString:@"1"]) {
        return YES;
    }
    NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier];
    if (bundleId.length == 0) {
        return NO;
    }
    for (NSString *candidate in YBTargetBundleIds()) {
        if ([bundleId isEqualToString:candidate]) {
            return YES;
        }
    }
    // 兜底：腾讯元宝各渠道包都以 com.tencent. 开头且包含 hunyuan
    if ([bundleId hasPrefix:@"com.tencent."] &&
        [bundleId.lowercaseString containsString:@"hunyuan"]) {
        return YES;
    }
    return NO;
}

#pragma mark - YBStore

@interface YBStore ()
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *logs;
@property (nonatomic, strong) dispatch_queue_t ioQueue;
- (void)loadLogs;
- (void)pruneLogs;
- (void)persistLogs;
@end

@implementation YBStore

+ (instancetype)shared {
    static YBStore *instance = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[YBStore alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _ioQueue = dispatch_queue_create("com.yuanbao.helper.store", DISPATCH_QUEUE_SERIAL);
        [self loadLogs];
    }
    return self;
}

#pragma mark 日志

- (void)loadLogs {
    NSArray *raw = [YBDefaults() arrayForKey:@"logs"];
    self.logs = [NSMutableArray array];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (id item in raw) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                [self.logs addObject:item];
            }
        }
    }
    [self pruneLogs];
}

- (void)pruneLogs {
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-1.0 * YBKeepDays * 86400];
    NSMutableArray *kept = [NSMutableArray array];
    for (NSDictionary *entry in self.logs) {
        NSDate *date = entry[@"d"];
        if ([date isKindOfClass:[NSDate class]] && [date compare:cutoff] == NSOrderedAscending) {
            continue;
        }
        [kept addObject:entry];
    }
    while ((NSInteger)kept.count > YBMaxLogEntries) {
        [kept removeObjectAtIndex:0];
    }
    self.logs = kept;
}

- (void)persistLogs {
    [self pruneLogs];
    [YBDefaults() setObject:[self.logs copy] forKey:@"logs"];
    [YBDefaults() synchronize];
}

- (void)appendLog:(NSString *)message {
    if (message.length == 0) {
        return;
    }
    NSDate *now = [NSDate date];
    NSString *line = [NSString stringWithFormat:@"%@  %@", YBTimeString(now), message];
    NSDictionary *entry = @{ @"d" : now, @"m" : line };

    @synchronized (self) {
        [self.logs addObject:entry];
        [self persistLogs];
    }

    NSLog(@"[YuanBaoHelper] %@", message);

    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YBDidLogNotification
                                                            object:line];
    });
}

- (void)beginSession:(NSString *)label {
    NSString *header = [NSString stringWithFormat:@"════ %@ (%@) ════",
                        label ?: @"运行", YBTimeString([NSDate date])];
    [self appendLog:header];
    [self setString:header forKey:@"last_session_header"];
}

- (NSString *)lastRunLog {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    @synchronized (self) {
        for (NSDictionary *entry in [self.logs reverseObjectEnumerator]) {
            NSDate *date = entry[@"d"];
            if (![date isKindOfClass:[NSDate class]]) {
                continue;
            }
            if ([YBDayString(date) isEqualToString:YBDayString([NSDate date])]) {
                [items insertObject:entry atIndex:0];
            } else if (items.count > 0) {
                break;
            }
        }
    }
    if (items.count == 0) {
        @synchronized (self) {
            NSInteger count = (NSInteger)self.logs.count;
            for (NSInteger i = MAX(0, count - 80); i < count; i++) {
                [items addObject:self.logs[(NSUInteger)i]];
            }
        }
    }
    NSMutableString *text = [NSMutableString string];
    for (NSDictionary *entry in items) {
        [text appendFormat:@"%@\n", entry[@"m"]];
    }
    return text.length ? text : @"暂无运行记录";
}

- (NSString *)recentLog {
    NSMutableString *text = [NSMutableString string];
    NSMutableArray *items;
    @synchronized (self) {
        items = [self.logs mutableCopy] ?: [NSMutableArray array];
    }
    NSString *lastDay = nil;
    for (NSDictionary *entry in items) {
        NSDate *date = entry[@"d"];
        NSString *day = [date isKindOfClass:[NSDate class]] ? YBDayString(date) : @"";
        if (![day isEqualToString:lastDay ?: @""]) {
            lastDay = day;
            if (text.length) {
                [text appendString:@"\n"];
            }
            [text appendFormat:@"── %@ ──\n", day];
        }
        [text appendFormat:@"%@\n", entry[@"m"]];
    }
    return text.length ? text : @"暂无最近 7 天的运行记录";
}

- (void)clearLogs {
    @synchronized (self) {
        [self.logs removeAllObjects];
        [self persistLogs];
    }
    [YBDefaults() removeObjectForKey:@"last_session_header"];
}

#pragma mark 配置

- (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)def {
    id value = [YBDefaults() objectForKey:key];
    return value == nil ? def : [YBDefaults() boolForKey:key];
}

- (void)setBool:(BOOL)value forKey:(NSString *)key {
    [YBDefaults() setBool:value forKey:key];
    [YBDefaults() synchronize];
}

- (NSInteger)integerForKey:(NSString *)key defaultValue:(NSInteger)def {
    id value = [YBDefaults() objectForKey:key];
    return value == nil ? def : [YBDefaults() integerForKey:key];
}

- (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    [YBDefaults() setInteger:value forKey:key];
    [YBDefaults() synchronize];
}

- (NSString *)stringForKey:(NSString *)key {
    id value = [YBDefaults() objectForKey:key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

- (void)setString:(NSString *)value forKey:(NSString *)key {
    if (value.length) {
        [YBDefaults() setObject:value forKey:key];
    } else {
        [YBDefaults() removeObjectForKey:key];
    }
    [YBDefaults() synchronize];
}

- (id)objectForKey:(NSString *)key {
    return [YBDefaults() objectForKey:key];
}

- (void)setObject:(id)object forKey:(NSString *)key {
    if (object) {
        [YBDefaults() setObject:object forKey:key];
    } else {
        [YBDefaults() removeObjectForKey:key];
    }
    [YBDefaults() synchronize];
}

- (void)removeKey:(NSString *)key {
    [YBDefaults() removeObjectForKey:key];
    [YBDefaults() synchronize];
}

#pragma mark 任务勾选

- (BOOL)isTaskSelected:(NSString *)taskId {
    NSString *key = [NSString stringWithFormat:@"sel_%@", taskId];
    return [self boolForKey:key defaultValue:YES];
}

- (void)setTaskSelected:(NSString *)taskId selected:(BOOL)selected {
    NSString *key = [NSString stringWithFormat:@"sel_%@", taskId];
    [self setBool:selected forKey:key];
}

@end
