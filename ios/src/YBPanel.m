//
//  YBPanel.m
//

#import "YBPanel.h"
#import "YBStore.h"
#import "YBEngine.h"
#import "YBUi.h"

static const CGFloat YBBallSize = 56.0;
static const CGFloat YBCardWidth = 300.0;
static const CGFloat YBCardHeight = 360.0;

#pragma mark - 穿透点击的根视图

@interface YBPanelRootView : UIView
@end

@implementation YBPanelRootView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
    }
    return self;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    // 命中空白区域时放弃响应，交还给元宝自己
    return (hit == self) ? nil : hit;
}

@end

#pragma mark - YBPanel

@interface YBPanel ()
@property (atomic, assign, readwrite) BOOL installed;
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) YBPanelRootView *rootView;
@property (nonatomic, strong) UIButton *ball;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, assign) BOOL expanded;

// 前向声明
- (void)buildBall;
- (void)buildCard;
- (UIButton *)makeButton:(NSString *)title action:(SEL)action;
- (void)toggleExpanded;
- (void)positionCard;
- (void)handlePan:(UIPanGestureRecognizer *)pan;
- (void)onRun:(id)sender;
- (void)onCheck:(id)sender;
- (void)onRedeem:(id)sender;
- (void)onLogs:(id)sender;
- (void)onRules:(id)sender;
- (void)onClear:(id)sender;
- (void)onHide:(id)sender;
- (UIViewController *)hostController;
- (void)presentAlertTitle:(NSString *)title message:(NSString *)message;
- (void)toast:(NSString *)text;
- (void)handleLog:(NSNotification *)notification;
- (void)handleReport:(NSNotification *)notification;
- (void)applicationDidBecomeActive;
- (void)refreshLog;
@end

@implementation YBPanel

+ (instancetype)shared {
    static YBPanel *instance = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[YBPanel alloc] init];
    });
    return instance;
}

- (void)install {
    if (self.installed) {
        return;
    }
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self install];
        });
        return;
    }

    CGRect screen = [UIScreen mainScreen].bounds;

    UIWindowScene *scene = nil;
    for (UIScene *candidate in [UIApplication sharedApplication].connectedScenes) {
        if ([candidate isKindOfClass:[UIWindowScene class]] &&
            candidate.activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)candidate;
            break;
        }
    }
    UIWindow *window = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                             : [[UIWindow alloc] initWithFrame:screen];
    window.tag = YB_TAG;
    window.windowLevel = UIWindowLevelAlert + 100.0;
    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;
    window.hidden = NO;

    YBPanelRootView *root = [[YBPanelRootView alloc] initWithFrame:screen];
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UIViewController *controller = [[UIViewController alloc] init];
    controller.view = root;
    window.rootViewController = controller;
    // 只让窗口可见，不要抢元宝的 keyWindow（否则输入框会失焦）
    window.hidden = NO;

    self.window = window;
    self.rootView = root;

    [self buildBall];
    [self buildCard];

    self.installed = YES;
    YBLogLine(@"悬浮面板已就绪（点击右侧小球展开）");

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleLog:)
                                                 name:YBDidLogNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleReport:)
                                                 name:YBDidFinishRunNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationDidBecomeActive)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
}

#pragma mark - 构建 UI

- (void)buildBall {
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat savedX = [[YBStore shared] integerForKey:@"ball_x" defaultValue:0];
    CGFloat savedY = [[YBStore shared] integerForKey:@"ball_y" defaultValue:0];
    if (savedX <= 0 || savedY <= 0) {
        savedX = screen.size.width - YBBallSize - 10;
        savedY = screen.size.height * 0.55;
    }

    UIButton *ball = [UIButton buttonWithType:UIButtonTypeCustom];
    ball.frame = CGRectMake(savedX, savedY, YBBallSize, YBBallSize);
    ball.backgroundColor = [UIColor colorWithRed:0.13 green:0.55 blue:0.45 alpha:0.92];
    ball.layer.cornerRadius = YBBallSize / 2.0;
    ball.layer.shadowColor = [UIColor blackColor].CGColor;
    ball.layer.shadowOpacity = 0.3;
    ball.layer.shadowRadius = 6.0;
    ball.layer.shadowOffset = CGSizeMake(0, 2);
    ball.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    [ball setTitle:@"元宝" forState:UIControlStateNormal];
    [ball setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [ball addTarget:self action:@selector(toggleExpanded) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [ball addGestureRecognizer:pan];

    [self.rootView addSubview:ball];
    self.ball = ball;
}

- (UIButton *)makeButton:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    button.layer.cornerRadius = 9.0;
    button.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)buildCard {
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat width = MIN(YBCardWidth, screen.size.width - 24);
    CGFloat height = MIN(YBCardHeight, screen.size.height - 120);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(12, 0, width, height)];
    card.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
    card.layer.cornerRadius = 16.0;
    card.layer.borderWidth = 0.5;
    card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    card.hidden = YES;
    card.clipsToBounds = NO;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, 12, width - 28, 20)];
    title.text = @"元宝助手 · 注入版";
    title.font = [UIFont boldSystemFontOfSize:14.0];
    title.textColor = [UIColor whiteColor];
    [card addSubview:title];
    self.titleLabel = title;

    UITextView *logView = [[UITextView alloc] initWithFrame:CGRectMake(10, 38, width - 20, height - 38 - 108)];
    logView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    logView.layer.cornerRadius = 10.0;
    logView.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    logView.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    logView.editable = NO;
    logView.scrollEnabled = YES;
    logView.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    [card addSubview:logView];
    self.logView = logView;

    CGFloat buttonY = height - 62;
    CGFloat gap = 8.0;
    CGFloat buttonWidth = (width - 20 - gap * 2) / 3.0;
    NSArray<NSString *> *titles = @[ @"运行", @"核对", @"兑换", @"日志", @"规则", @"清空", @"隐藏" ];
    NSArray<NSString *> *selectors = @[ @"onRun:", @"onCheck:", @"onRedeem:", @"onLogs:", @"onRules:", @"onClear:", @"onHide:" ];
    for (NSInteger i = 0; i < (NSInteger)titles.count; i++) {
        NSInteger row = i / 3;
        NSInteger column = i % 3;
        CGFloat x = 10 + column * (buttonWidth + gap);
        CGFloat y = buttonY + row * 30.0;
        UIButton *button = [self makeButton:titles[(NSUInteger)i] action:NSSelectorFromString(selectors[(NSUInteger)i])];
        button.frame = CGRectMake(x, y, buttonWidth, 26.0);
        [card addSubview:button];
    }

    [self.rootView addSubview:card];
    self.card = card;
}

#pragma mark - 交互

- (void)toggleExpanded {
    self.expanded = !self.expanded;
    if (self.expanded) {
        [self positionCard];
        self.card.hidden = NO;
        [self refreshLog];
    } else {
        self.card.hidden = YES;
    }
}

- (void)positionCard {
    CGRect screen = [UIScreen mainScreen].bounds;
    CGRect cardFrame = self.card.frame;
    CGFloat ballX = self.ball.frame.origin.x;
    CGFloat ballY = self.ball.frame.origin.y;
    CGFloat x = (ballX > screen.size.width / 2.0)
        ? (CGRectGetMinX(self.ball.frame) - cardFrame.size.width - 8)
        : (CGRectGetMaxX(self.ball.frame) + 8);
    x = MAX(8, MIN(x, screen.size.width - cardFrame.size.width - 8));
    CGFloat y = ballY + YBBallSize / 2.0 - cardFrame.size.height / 2.0;
    y = MAX(60, MIN(y, screen.size.height - cardFrame.size.height - 40));
    cardFrame.origin = CGPointMake(x, y);
    self.card.frame = cardFrame;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *ball = self.ball;
    CGPoint translation = [pan translationInView:self.rootView];
    CGPoint center = CGPointMake(ball.center.x + translation.x, ball.center.y + translation.y);
    [pan setTranslation:CGPointZero inView:self.rootView];

    CGRect screen = [UIScreen mainScreen].bounds;
    center.x = MAX(YBBallSize / 2.0 + 4, MIN(center.x, screen.size.width - YBBallSize / 2.0 - 4));
    center.y = MAX(YBBallSize / 2.0 + 60, MIN(center.y, screen.size.height - YBBallSize / 2.0 - 40));
    ball.center = center;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [[YBStore shared] setInteger:(NSInteger)CGRectGetMinX(ball.frame) forKey:@"ball_x"];
        [[YBStore shared] setInteger:(NSInteger)CGRectGetMinY(ball.frame) forKey:@"ball_y"];
        if (self.expanded) {
            [self positionCard];
        }
    }
}

#pragma mark - 动作

- (void)onRun:(id)sender {
    if ([YBEngine shared].isRunning) {
        [[YBEngine shared] stop];
        return;
    }
    [[YBEngine shared] startWithTaskIds:@[] checkOnly:NO];
}

- (void)onCheck:(id)sender {
    if ([YBEngine shared].isRunning) {
        [[YBEngine shared] stop];
        return;
    }
    [[YBEngine shared] startWithTaskIds:@[] checkOnly:YES];
}

- (void)onRedeem:(id)sender {
    if ([YBEngine shared].isRunning) {
        [[YBEngine shared] stop];
        return;
    }
    [[YBEngine shared] startWithTaskIds:@[ @"redeem" ] checkOnly:NO];
}

- (void)onLogs:(id)sender {
    [self refreshLog];
    NSString *text = [[YBStore shared] lastRunLog];
    UIPasteboard *pasteboard = [UIPasteboard generalPasteboard];
    pasteboard.string = text;
    [self toast:@"最近一次运行记录已复制"];
}

- (void)onRules:(id)sender {
    NSString *json = [[YBEngine shared] rulesJSON];
    NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *path = [documents stringByAppendingPathComponent:@"YuanBaoHelper.rules.json"];
    NSError *error = nil;
    [json writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error];
    [UIPasteboard generalPasteboard].string = json;

    NSString *status = error ? (error.localizedDescription ?: @"写入失败")
                             : [NSString stringWithFormat:@"规则长度 %lu 字节", (unsigned long)json.length];
    NSString *head = [json substringToIndex:MIN((NSUInteger)700, json.length)];
    [self presentAlertTitle:@"规则已导出"
                    message:[NSString stringWithFormat:
                             @"已复制到剪贴板，并写入：\nDocuments/YuanBaoHelper.rules.json\n\n用 Filza 进入元宝沙盒修改该文件后，重启元宝生效。\n\n%@\n\n%@",
                             status, head]];
}

- (void)onClear:(id)sender {
    [[YBStore shared] clearLogs];
    [self refreshLog];
    [self toast:@"日志已清空"];
}

- (void)onHide:(id)sender {
    self.expanded = NO;
    self.card.hidden = YES;
}

- (UIViewController *)hostController {
    return self.window.rootViewController;
}

- (void)presentAlertTitle:(NSString *)title message:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *host = [self hostController];
        if (!host || host.presentedViewController) {
            return;
        }
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                      message:message
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
        [host presentViewController:alert animated:YES completion:nil];
    });
}

- (void)toast:(NSString *)text {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 240, 34)];
    label.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.82];
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:12.0];
    label.textAlignment = NSTextAlignmentCenter;
    label.layer.cornerRadius = 8.0;
    label.clipsToBounds = YES;
    label.text = text;
    label.center = self.rootView.center;
    [self.rootView addSubview:label];
    [UIView animateWithDuration:0.35 delay:1.4 options:0 animations:^{
        label.alpha = 0.0;
    } completion:^(BOOL finished) {
        [label removeFromSuperview];
    }];
}

#pragma mark - 通知

- (void)handleLog:(NSNotification *)notification {
    NSString *line = notification.object;
    if (![line isKindOfClass:[NSString class]] || !self.expanded) {
        return;
    }
    UITextView *logView = self.logView;
    NSString *combined = [NSString stringWithFormat:@"%@\n%@", logView.text ?: @"", line];
    if (combined.length > 9000) {
        combined = [combined substringFromIndex:combined.length - 9000];
    }
    logView.text = combined;
    NSRange range = NSMakeRange(combined.length, 0);
    [logView scrollRangeToVisible:range];
}

- (void)handleReport:(NSNotification *)notification {
    NSString *body = notification.object;
    if (![body isKindOfClass:[NSString class]]) {
        return;
    }
    [self presentAlertTitle:@"运行结果" message:body];
}

- (void)applicationDidBecomeActive {
    if (self.window && self.window.hidden) {
        self.window.hidden = NO;
    }
}

- (void)refreshLog {
    if (!self.logView) {
        return;
    }
    self.logView.text = [[YBStore shared] lastRunLog];
    NSRange range = NSMakeRange(self.logView.text.length, 0);
    [self.logView scrollRangeToVisible:range];
}

@end
