//
//  YBEngine.m
//

#import "YBEngine.h"
#import "YBStore.h"
#import "YBRules.h"
#import "YBUi.h"
#import "YBWeb.h"

NSString *const YBDidFinishRunNotification = @"YBDidFinishRunNotification";

static const NSTimeInterval YBPollInterval = 0.35;
static const NSTimeInterval YBStepTimeoutDefault = 10.0;

@interface YBEngine ()
@property (atomic, assign, readwrite) BOOL running;
@property (atomic, assign) BOOL cancelled;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSMutableArray<NSString *> *resultLines;
@property (nonatomic, copy) NSString *stepError;

// 前向声明：保证同一实现内先调用后定义时返回类型正确
- (void)runAll:(NSArray<NSString *> *)taskIds checkOnly:(BOOL)checkOnly;
- (void)runCheckOnly:(NSArray<NSDictionary *> *)definitions selected:(NSArray<NSString *> *)selected;
- (NSString *)firstTapTextIn:(NSArray *)steps;
- (BOOL)runSteps:(NSArray *)steps taskName:(NSString *)taskName;
- (BOOL)existsText:(NSString *)text fuzzy:(BOOL)fuzzy;
- (BOOL)tapText:(NSString *)text fuzzy:(BOOL)fuzzy timeout:(NSTimeInterval)timeout scrolls:(NSInteger)scrolls;
- (BOOL)waitText:(NSString *)text fuzzy:(BOOL)fuzzy timeout:(NSTimeInterval)timeout;
- (BOOL)waitGone:(NSString *)text fuzzy:(BOOL)fuzzy timeout:(NSTimeInterval)timeout;
- (BOOL)runRedeem:(NSArray *)stepItems;
- (BOOL)sleep:(NSTimeInterval)seconds;
- (void)finishWithTitle:(NSString *)title reason:(NSString *)reason;
@end

@implementation YBEngine

+ (instancetype)shared {
    static YBEngine *instance = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[YBEngine alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("com.yuanbao.helper.engine", DISPATCH_QUEUE_SERIAL);
        _resultLines = [NSMutableArray array];
    }
    return self;
}

#pragma mark - 规则加载

- (NSString *)rulesJSON {
    YBStore *store = [YBStore shared];

    NSString *custom = [store stringForKey:@"rules_json_override"];
    if (custom.length > 10) {
        return custom;
    }

    // App 沙盒 Documents 下的规则文件（可用 Filza 直接改，改完重启元宝生效）
    NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *path = [documents stringByAppendingPathComponent:@"YuanBaoHelper.rules.json"];
    NSString *fileJSON = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    if (fileJSON.length > 10) {
        return fileJSON;
    }

    return YBDefaultRulesJSON();
}

- (void)saveRulesJSON:(NSString *)json {
    if (json.length == 0) {
        [[YBStore shared] removeKey:@"rules_json_override"];
        return;
    }
    [[YBStore shared] setString:json forKey:@"rules_json_override"];
    YBLogLine(@"规则已保存到本地偏好（重启元宝后完全生效）");
}

- (NSArray<NSDictionary *> *)taskDefinitions {
    NSString *json = [self rulesJSON];
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) {
        return @[];
    }
    NSError *error = nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![object isKindOfClass:[NSDictionary class]]) {
        YBLogLine(@"规则解析失败：%@", error.localizedDescription ?: @"格式错误");
        return @[];
    }
    NSArray *tasks = ((NSDictionary *)object)[@"tasks"];
    if (![tasks isKindOfClass:[NSArray class]]) {
        return @[];
    }
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    for (id item in tasks) {
        if ([item isKindOfClass:[NSDictionary class]] && [item[@"id"] isKindOfClass:[NSString class]]) {
            [result addObject:item];
        }
    }
    return result;
}

#pragma mark - 生命周期

- (void)startWithTaskIds:(NSArray<NSString *> *)taskIds checkOnly:(BOOL)checkOnly {
    if (self.running) {
        YBLogLine(@"已有任务在运行，忽略本次请求");
        return;
    }
    self.running = YES;
    self.cancelled = NO;
    [self.resultLines removeAllObjects];

    NSArray<NSString *> *ids = taskIds;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.queue, ^{
        __strong typeof(weakSelf) self_ = weakSelf;
        if (!self_) {
            return;
        }
        [self_ runAll:ids checkOnly:checkOnly];
    });
}

- (void)stop {
    if (!self.running) {
        return;
    }
    self.cancelled = YES;
    YBLogLine(@"已请求停止，正在安全退出…");
}

#pragma mark - 主流程

- (void)runAll:(NSArray<NSString *> *)taskIds checkOnly:(BOOL)checkOnly {
    NSString *label = checkOnly ? @"进度检查" : @"每日任务";
    [[YBStore shared] beginSession:label];

    NSArray<NSDictionary *> *definitions = [self taskDefinitions];
    if (definitions.count == 0) {
        [self finishWithTitle:@"规则不可用" reason:@"未读取到可用规则，请检查规则 JSON。"];
        return;
    }

    NSMutableArray<NSString *> *selected = [NSMutableArray array];
    for (NSDictionary *definition in definitions) {
        NSString *taskId = definition[@"id"];
        if (taskIds.count > 0 && ![taskIds containsObject:taskId]) {
            continue;
        }
        if (![[YBStore shared] isTaskSelected:taskId]) {
            continue;
        }
        [selected addObject:taskId];
    }
    if (selected.count == 0) {
        [self finishWithTitle:@"未选择任务" reason:@"请至少勾选一项任务。"];
        return;
    }

    if (checkOnly) {
        [self runCheckOnly:definitions selected:selected];
        return;
    }

    NSInteger total = (NSInteger)selected.count;
    NSInteger success = 0;
    NSInteger failed = 0;

    for (NSInteger index = 0; index < total; index++) {
        if (self.cancelled) {
            break;
        }
        NSString *taskId = selected[(NSUInteger)index];
        NSDictionary *definition = nil;
        for (NSDictionary *candidate in definitions) {
            if ([candidate[@"id"] isEqualToString:taskId]) {
                definition = candidate;
                break;
            }
        }
        if (!definition) {
            continue;
        }
        NSString *name = definition[@"name"] ?: taskId;
        YBLogLine(@"──────── %@（%ld/%ld）────────", name, (long)(index + 1), (long)total);

        NSArray *steps = definition[@"steps"];
        BOOL ok = [self runSteps:steps taskName:name];
        if (ok) {
            success++;
            [self.resultLines addObject:[NSString stringWithFormat:@"%@：已完成", name]];
        } else if (self.cancelled) {
            [self.resultLines addObject:[NSString stringWithFormat:@"%@：已中断", name]];
            break;
        } else {
            failed++;
            [self.resultLines addObject:[NSString stringWithFormat:@"%@：未完成（%@）",
                                         name, self.stepError ?: @"步骤失败"]];
        }
        [self sleep:1.0];
    }

    if (self.cancelled) {
        [self finishWithTitle:@"运行已停止"
                       reason:[NSString stringWithFormat:@"手动停止，已完成 %ld/%ld 项。",
                               (long)success, (long)total]];
        return;
    }

    NSString *title = failed == 0 ? @"任务运行完成" : @"任务运行完成（部分未完成）";
    NSString *reason = failed == 0
        ? [NSString stringWithFormat:@"今日已勾选任务全部完成（%ld 项）。", (long)success]
        : [NSString stringWithFormat:@"%ld 项完成，%ld 项未完成，可再次点“运行”补跑。",
           (long)success, (long)failed];
    [self finishWithTitle:title reason:reason];
}

- (void)runCheckOnly:(NSArray<NSDictionary *> *)definitions selected:(NSArray<NSString *> *)selected {
    YBLogLine(@"开始核对今日任务上架情况…");
    NSArray<YBItem *> *items = [YBUi snapshot];
    YBLogLine(@"当前界面：%@", [YBUi describeScreen]);
    NSString *bodyText = [YBWeb jsBodyText];
    if (bodyText.length) {
        NSString *trimmed = bodyText.length > 400 ? [bodyText substringToIndex:400] : bodyText;
        YBLogLine(@"页面文本：%@", trimmed);
    }
    (void)items;

    NSInteger present = 0;
    for (NSString *taskId in selected) {
        NSDictionary *definition = nil;
        for (NSDictionary *candidate in definitions) {
            if ([candidate[@"id"] isEqualToString:taskId]) {
                definition = candidate;
                break;
            }
        }
        if (!definition) {
            continue;
        }
        NSString *name = definition[@"name"] ?: taskId;
        NSString *marker = [self firstTapTextIn:definition[@"steps"]];
        BOOL found = marker.length ? [self existsText:marker fuzzy:YES] : NO;
        if (found) {
            present++;
            [self.resultLines addObject:[NSString stringWithFormat:@"%@：已上架（%@）", name, marker]];
            YBLogLine(@"%@：已上架（%@）", name, marker);
        } else {
            [self.resultLines addObject:[NSString stringWithFormat:@"%@：未找到入口%@",
                                         name, marker.length ? [NSString stringWithFormat:@"（%@）", marker] : @""]];
            YBLogLine(@"%@：未找到入口", name);
        }
    }

    [self finishWithTitle:@"进度核对完成"
                   reason:[NSString stringWithFormat:@"已识别 %ld/%lu 项任务入口。详情见下方。",
                           (long)present, (unsigned long)selected.count]];
}

- (NSString *)firstTapTextIn:(NSArray *)steps {
    if (![steps isKindOfClass:[NSArray class]]) {
        return nil;
    }
    for (id step in steps) {
        if (![step isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        if ([step[@"action"] isEqualToString:@"tap"] && [step[@"text"] isKindOfClass:[NSString class]]) {
            return step[@"text"];
        }
    }
    return nil;
}

#pragma mark - 步骤执行

- (BOOL)runSteps:(NSArray *)steps taskName:(NSString *)taskName {
    self.stepError = nil;
    if (![steps isKindOfClass:[NSArray class]] || steps.count == 0) {
        self.stepError = @"规则未配置步骤";
        return NO;
    }

    for (id rawStep in steps) {
        if (self.cancelled) {
            return NO;
        }
        if (![rawStep isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSDictionary *step = rawStep;
        NSString *action = step[@"action"];
        if (![action isKindOfClass:[NSString class]]) {
            continue;
        }

        if ([action isEqualToString:@"wait"]) {
            double ms = [step[@"ms"] doubleValue];
            if (ms > 0) {
                [self sleep:ms / 1000.0];
            }
        } else if ([action isEqualToString:@"log"]) {
            NSString *text = step[@"text"];
            if (text.length) {
                YBLogLine(@"%@", text);
            }
        } else if ([action isEqualToString:@"tap"]) {
            NSString *text = step[@"text"];
            BOOL fuzzy = [step[@"matches"] isEqualToString:@"contains"];
            NSTimeInterval timeout = [step[@"timeout"] doubleValue] > 0
                ? [step[@"timeout"] doubleValue] / 1000.0 : YBStepTimeoutDefault;
            NSInteger scroll = [step[@"scroll"] integerValue];
            if (text.length == 0) {
                self.stepError = @"tap 步骤缺少 text";
                return NO;
            }
            if (![self tapText:text fuzzy:fuzzy timeout:timeout scrolls:scroll]) {
                self.stepError = [NSString stringWithFormat:@"未找到并点击「%@」", text];
                YBLogLine(@"%@", self.stepError);
                return NO;
            }
        } else if ([action isEqualToString:@"input"]) {
            NSString *text = step[@"text"];
            NSString *hint = step[@"hint"];
            if (text.length == 0) {
                self.stepError = @"input 步骤缺少 text";
                return NO;
            }
            BOOL ok = [YBWeb jsInput:text hint:hint];
            if (!ok) {
                ok = [YBUi inputText:text nearHint:hint];
            }
            if (!ok) {
                self.stepError = @"输入框写入失败";
                YBLogLine(@"%@", self.stepError);
                return NO;
            }
            [self sleep:0.5];
        } else if ([action isEqualToString:@"waitText"]) {
            NSString *text = step[@"text"];
            BOOL fuzzy = [step[@"matches"] isEqualToString:@"contains"];
            NSTimeInterval timeout = [step[@"timeout"] doubleValue] > 0
                ? [step[@"timeout"] doubleValue] / 1000.0 : YBStepTimeoutDefault;
            if (![self waitText:text fuzzy:fuzzy timeout:timeout]) {
                self.stepError = [NSString stringWithFormat:@"等待「%@」超时", text];
                YBLogLine(@"%@", self.stepError);
                return NO;
            }
        } else if ([action isEqualToString:@"waitGone"]) {
            NSString *text = step[@"text"];
            BOOL fuzzy = [step[@"matches"] isEqualToString:@"contains"];
            NSTimeInterval timeout = [step[@"timeout"] doubleValue] > 0
                ? [step[@"timeout"] doubleValue] / 1000.0 : 60.0;
            if (![self waitGone:text fuzzy:fuzzy timeout:timeout]) {
                YBLogLine(@"等待「%@」消失超时，继续后续步骤", text);
            }
        } else if ([action isEqualToString:@"swipe"]) {
            BOOL up = ![step[@"dir"] isEqualToString:@"down"];
            CGFloat delta = up ? 320 : -320;
            [YBUi scrollBy:delta];
            [YBWeb jsScrollBy:delta];
            [self sleep:0.5];
        } else if ([action isEqualToString:@"close"]) {
            NSArray<NSString *> *labels = @[ @"关闭", @"我知道了", @"知道了", @"取消", @"完成", @"稍后再说" ];
            for (NSString *label in labels) {
                if ([self tapText:label fuzzy:NO timeout:1.2 scrolls:0]) {
                    YBLogLine(@"已关闭弹窗「%@」", label);
                    break;
                }
            }
            [self sleep:0.3];
        } else if ([action isEqualToString:@"assert"]) {
            NSString *text = step[@"text"];
            BOOL fuzzy = [step[@"matches"] isEqualToString:@"contains"];
            if (![self existsText:text fuzzy:fuzzy]) {
                self.stepError = [NSString stringWithFormat:@"断言失败：界面上没有「%@」", text];
                YBLogLine(@"%@", self.stepError);
                return NO;
            }
        } else if ([action isEqualToString:@"redeem"]) {
            NSArray *items = step[@"items"];
            BOOL ok = [self runRedeem:items];
            if (!ok) {
                self.stepError = @"兑换流程未完成";
                return NO;
            }
        } else {
            YBLogLine(@"未知动作「%@」，已跳过", action);
        }
    }
    return YES;
}

#pragma mark - 原子操作

- (BOOL)existsText:(NSString *)text fuzzy:(BOOL)fuzzy {
    if (text.length == 0) {
        return NO;
    }
    if ([YBWeb jsExists:text fuzzy:fuzzy]) {
        return YES;
    }
    return [YBUi screenHasText:text exact:!fuzzy];
}

- (BOOL)tapText:(NSString *)text fuzzy:(BOOL)fuzzy timeout:(NSTimeInterval)timeout scrolls:(NSInteger)scrolls {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:MAX(0.5, timeout)];
    NSInteger scrollsLeft = MAX(0, scrolls);
    BOOL waited = NO;
    NSDate *nextPopupCheck = [NSDate date];

    while ([deadline timeIntervalSinceNow] > 0) {
        if (self.cancelled) {
            return NO;
        }

        if ([YBWeb jsTap:text fuzzy:fuzzy]) {
            [self sleep:0.8];
            return YES;
        }

        NSArray<YBItem *> *items = [YBUi snapshot];
        YBItem *item = [YBUi findText:text inItems:items exact:!fuzzy];
        if (item) {
            if ([YBUi tapItem:item]) {
                YBLogLine(@"已点击「%@」（%@）", text, item.ident.length ? item.ident : item.text);
                [self sleep:0.9];
                return YES;
            }
        }

        if ([[NSDate date] timeIntervalSinceDate:nextPopupCheck] > 0.0) {
            nextPopupCheck = [NSDate dateWithTimeIntervalSinceNow:2.0];
            for (NSString *label in @[ @"关闭", @"我知道了", @"知道了" ]) {
                YBItem *popup = [YBUi findText:label inItems:items exact:YES];
                if (popup) {
                    [YBUi tapItem:popup];
                    YBLogLine(@"自动关闭遮挡弹窗「%@」", label);
                    break;
                }
            }
        }

        if (scrollsLeft > 0) {
            if (!waited) {
                waited = YES;
            } else {
                [YBUi scrollBy:300];
                [YBWeb jsScrollBy:300];
                scrollsLeft--;
                YBLogLine(@"滚动查找「%@」（剩余 %ld 次）", text, (long)scrollsLeft);
                [self sleep:0.6];
                continue;
            }
        }

        [self sleep:YBPollInterval];
    }
    return NO;
}

- (BOOL)waitText:(NSString *)text fuzzy:(BOOL)fuzzy timeout:(NSTimeInterval)timeout {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:MAX(0.5, timeout)];
    while ([deadline timeIntervalSinceNow] > 0) {
        if (self.cancelled) {
            return NO;
        }
        if ([self existsText:text fuzzy:fuzzy]) {
            return YES;
        }
        [self sleep:YBPollInterval];
    }
    return NO;
}

- (BOOL)waitGone:(NSString *)text fuzzy:(BOOL)fuzzy timeout:(NSTimeInterval)timeout {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:MAX(0.5, timeout)];
    NSTimeInterval started = [NSDate timeIntervalSinceReferenceDate];
    while ([deadline timeIntervalSinceNow] > 0) {
        if (self.cancelled) {
            return NO;
        }
        if (![self existsText:text fuzzy:fuzzy]) {
            return YES;
        }
        if ([NSDate timeIntervalSinceReferenceDate] - started > 1.2) {
            YBLogLine(@"仍在生成中，继续等待…");
            started = [NSDate timeIntervalSinceReferenceDate];
        }
        [self sleep:0.8];
    }
    return NO;
}

#pragma mark - 兑换

- (BOOL)runRedeem:(NSArray *)stepItems {
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    if ([stepItems isKindOfClass:[NSArray class]]) {
        for (id value in stepItems) {
            if ([value isKindOfClass:[NSString class]] && [value length]) {
                [items addObject:value];
            }
        }
    }
    if (items.count == 0) {
        NSString *configured = [[YBStore shared] stringForKey:@"redeem_items"];
        for (NSString *part in [configured componentsSeparatedByString:@","]) {
            NSString *trimmed = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (trimmed.length) {
                [items addObject:trimmed];
            }
        }
    }
    if (items.count == 0) {
        YBLogLine(@"兑换：未配置商品清单，已跳过（可在面板「兑换清单」里填写）");
        [self.resultLines addObject:@"积分兑换：未配置商品，已跳过"];
        return YES;
    }

    [self.resultLines addObject:[NSString stringWithFormat:@"积分兑换：目标 %lu 项", (unsigned long)items.count]];
    NSInteger redeemed = 0;
    NSInteger skipped = 0;

    for (NSString *itemName in items) {
        if (self.cancelled) {
            return NO;
        }
        YBLogLine(@"兑换：查找「%@」", itemName);
        if (![self tapText:itemName fuzzy:NO timeout:8.0 scrolls:8]) {
            YBLogLine(@"兑换：商城未找到「%@」，跳过", itemName);
            skipped++;
            continue;
        }

        BOOL blocked = NO;
        for (NSString *marker in @[ @"已达上限", @"补货中", @"已兑完", @"已抢光", @"积分不足", @"已兑换" ]) {
            if ([self existsText:marker fuzzy:YES]) {
                YBLogLine(@"兑换：「%@」状态为「%@」，跳过", itemName, marker);
                skipped++;
                blocked = YES;
                break;
            }
        }
        if (blocked) {
            continue;
        }

        if (![self waitText:@"立即兑换" fuzzy:YES timeout:6.0]) {
            YBLogLine(@"兑换：「%@」未弹出确认页，跳过", itemName);
            skipped++;
            continue;
        }
        if (![self tapText:@"立即兑换" fuzzy:NO timeout:5.0 scrolls:0]) {
            YBLogLine(@"兑换：「%@」确认按钮点击失败", itemName);
            skipped++;
            continue;
        }

        BOOL got = [self waitText:@"去使用" fuzzy:YES timeout:10.0];
        if (!got) {
            BOOL needBind = [self existsText:@"绑定" fuzzy:YES];
            YBLogLine(@"兑换：「%@」%@", itemName, needBind ? @"需要先手动绑定账号" : @"未兑换成功");
            skipped++;
            continue;
        }

        [self tapText:@"去使用" fuzzy:NO timeout:5.0 scrolls:0];
        [self waitText:@"立即使用" fuzzy:YES timeout:8.0];
        [self tapText:@"立即使用" fuzzy:NO timeout:5.0 scrolls:0];
        redeemed++;
        YBLogLine(@"兑换：已成功兑换「%@」", itemName);
        [self.resultLines addObject:[NSString stringWithFormat:@"兑换成功：%@", itemName]];
        [self tapText:@"返回" fuzzy:NO timeout:3.0 scrolls:0];
        [self sleep:1.0];
    }

    [self.resultLines addObject:[NSString stringWithFormat:@"兑换汇总：成功 %ld 项，跳过 %ld 项",
                                 (long)redeemed, (long)skipped]];
    return YES;
}

#pragma mark - 收尾

- (BOOL)sleep:(NSTimeInterval)seconds {
    if (seconds <= 0) {
        return !self.cancelled;
    }
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while ([deadline timeIntervalSinceNow] > 0) {
        if (self.cancelled) {
            return NO;
        }
        [NSThread sleepForTimeInterval:MIN(0.1, MAX(0.01, [deadline timeIntervalSinceNow]))];
    }
    return !self.cancelled;
}

- (void)finishWithTitle:(NSString *)title reason:(NSString *)reason {
    NSMutableString *body = [NSMutableString string];
    if (reason.length) {
        [body appendFormat:@"%@\n\n", reason];
    }
    for (NSString *line in self.resultLines) {
        [body appendFormat:@"%@\n", line];
    }
    if (body.length == 0) {
        [body appendString:@"本次没有可汇报的结果。"];
    }

    YBLogLine(@"%@：%@", title, reason ?: @"");

    YBStore *store = [YBStore shared];
    [store setString:title forKey:@"report_title"];
    [store setString:body forKey:@"report_body"];

    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:YBDidFinishRunNotification
                                                            object:body];
    });

    self.running = NO;
    self.cancelled = NO;
}

@end
