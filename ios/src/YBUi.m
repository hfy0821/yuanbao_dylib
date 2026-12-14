//
//  YBUi.m
//

#import "YBUi.h"

static const NSInteger YBMaxDepth = 64;
static const NSInteger YBMaxNodes = 6000;

@interface YBUi (Private)
+ (void)collectEditableIn:(UIView *)view into:(NSMutableArray<UIView *> *)fields depth:(NSInteger)depth;
+ (void)collectScrollViewsIn:(UIView *)view into:(NSMutableArray<UIScrollView *> *)out depth:(NSInteger)depth;
@end

@implementation YBItem
@end

#pragma mark - 文本提取

static NSString *YBNormalize(NSString *text) {
    if (text.length == 0) {
        return @"";
    }
    static NSCharacterSet *set = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *m = [[NSCharacterSet whitespaceAndNewlineCharacterSet] mutableCopy];
        [m addCharactersInString:@"\u00a0\u200b\u3000"];
        set = [m copy];
    });
    NSArray<NSString *> *parts = [text componentsSeparatedByCharactersInSet:set];
    return [parts componentsJoinedByString:@""];
}

@implementation YBUi

+ (NSString *)textOfView:(UIView *)view {
    if (!view) {
        return @"";
    }
    NSMutableArray<NSString *> *chunks = [NSMutableArray array];

    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        if (label.text.length) {
            [chunks addObject:label.text];
        } else if (label.attributedText.length) {
            [chunks addObject:label.attributedText.string];
        }
    } else if ([view isKindOfClass:[UIButton class]]) {
        UIButton *button = (UIButton *)view;
        NSString *title = [button titleForState:UIControlStateNormal];
        if (title.length == 0) {
            title = [button titleForState:UIControlStateSelected];
        }
        if (title.length == 0) {
            title = [button titleForState:UIControlStateHighlighted];
        }
        if (title.length) {
            [chunks addObject:title];
        }
        UIImage *image = [button imageForState:UIControlStateNormal];
        if (image == nil && title.length == 0) {
            // 纯图标按钮：依赖 accessibilityLabel
        }
    } else if ([view isKindOfClass:[UITextField class]]) {
        UITextField *field = (UITextField *)view;
        if (field.placeholder.length) {
            [chunks addObject:field.placeholder];
        }
        if (field.text.length) {
            [chunks addObject:field.text];
        }
    } else if ([view isKindOfClass:[UITextView class]]) {
        UITextView *textView = (UITextView *)view;
        if (textView.text.length) {
            [chunks addObject:textView.text];
        }
    } else if ([view isKindOfClass:[UISearchBar class]]) {
        UISearchBar *bar = (UISearchBar *)view;
        if (bar.placeholder.length) {
            [chunks addObject:bar.placeholder];
        }
        if (bar.text.length) {
            [chunks addObject:bar.text];
        }
    }

    NSString *label = [view accessibilityLabel];
    if (label.length && ![chunks containsObject:label]) {
        [chunks addObject:label];
    }
    NSString *value = [view accessibilityValue];
    if (value.length && ![chunks containsObject:value]) {
        [chunks addObject:value];
    }

    return [chunks componentsJoinedByString:@" "];
}

#pragma mark - 快照

static void YBCollectElement(id object, NSInteger depth, NSMutableArray<YBItem *> *out) {
    if (!object || depth > YBMaxDepth || out.count > (NSUInteger)YBMaxNodes) {
        return;
    }

    if ([object isKindOfClass:[UIView class]]) {
        UIView *view = (UIView *)object;
        if (view.isHidden || view.alpha < 0.01) {
            return;
        }

        NSString *text = [[YBUi textOfView:view] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *ident = [view accessibilityIdentifier];

        BOOL meaningful = text.length > 0 || ident.length > 0;
        if (meaningful && view.window) {
            CGRect frame = [view convertRect:view.bounds toView:nil];
            if (frame.size.width >= 1.0 && frame.size.height >= 1.0) {
                YBItem *item = [[YBItem alloc] init];
                item.view = view;
                item.text = text ?: @"";
                item.ident = ident ?: @"";
                item.frame = frame;
                item.point = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
                item.tappable = ([view isKindOfClass:[UIControl class]] ||
                                 view.gestureRecognizers.count > 0 ||
                                 ([view isUserInteractionEnabled] && ([view accessibilityTraits] & UIAccessibilityTraitButton)));
                [out addObject:item];
            }
        }

        // 优先走 accessibilityElements（WKWebView 的 H5 内容只在这层可见）
        NSArray *elements = nil;
        if ([view respondsToSelector:@selector(accessibilityElements)]) {
            elements = [view accessibilityElements];
        }
        if ([elements isKindOfClass:[NSArray class]] && elements.count > 0) {
            NSInteger budget = MIN((NSInteger)elements.count, (NSInteger)400);
            for (NSInteger i = 0; i < budget; i++) {
                YBCollectElement(elements[(NSUInteger)i], depth + 1, out);
                if (out.count > (NSUInteger)YBMaxNodes) {
                    return;
                }
            }
            return;
        }

        NSInteger count = MIN((NSInteger)view.subviews.count, (NSInteger)300);
        for (NSInteger i = 0; i < count; i++) {
            YBCollectElement(view.subviews[(NSUInteger)i], depth + 1, out);
            if (out.count > (NSUInteger)YBMaxNodes) {
                return;
            }
        }
        return;
    }

    // UIAccessibilityElement：屏幕坐标，activationPoint 可直接点
    if ([object respondsToSelector:@selector(accessibilityLabel)]) {
        NSString *label = [object accessibilityLabel];
        NSString *value = [object accessibilityValue];
        NSMutableArray<NSString *> *chunks = [NSMutableArray array];
        if ([label isKindOfClass:[NSString class]] && label.length) {
            [chunks addObject:label];
        }
        if ([value isKindOfClass:[NSString class]] && value.length && ![chunks containsObject:value]) {
            [chunks addObject:value];
        }
        NSString *text = [chunks componentsJoinedByString:@" "];

        CGRect frame = CGRectZero;
        CGPoint point = CGPointZero;
        if ([object respondsToSelector:@selector(accessibilityFrame)]) {
            frame = [object accessibilityFrame];
        }
        if ([object respondsToSelector:@selector(accessibilityActivationPoint)]) {
            point = [object accessibilityActivationPoint];
        }

        if (text.length && frame.size.width >= 1.0 && frame.size.height >= 1.0) {
            YBItem *item = [[YBItem alloc] init];
            item.element = object;
            if ([object isKindOfClass:[UIView class]]) {
                item.view = (UIView *)object;
            }
            item.text = text;
            item.ident = [object respondsToSelector:@selector(accessibilityIdentifier)]
                ? ([object accessibilityIdentifier] ?: @"")
                : @"";
            item.frame = frame;
            item.point = (point.x > 0 || point.y > 0) ? point : CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
            UIAccessibilityTraits traits = [object respondsToSelector:@selector(accessibilityTraits)]
                ? [object accessibilityTraits]
                : 0;
            item.tappable = (traits & (UIAccessibilityTraitButton | UIAccessibilityTraitLink)) != 0;
            [out addObject:item];
        }

        // 有子元素（例如 WebKit 的 AX 容器）继续下钻
        if ([object respondsToSelector:@selector(accessibilityElements)]) {
            NSArray *children = [(id)object accessibilityElements];
            if ([children isKindOfClass:[NSArray class]] && children.count > 0) {
                NSInteger budget = MIN((NSInteger)children.count, (NSInteger)300);
                for (NSInteger i = 0; i < budget; i++) {
                    YBCollectElement(children[(NSUInteger)i], depth + 1, out);
                    if (out.count > (NSUInteger)YBMaxNodes) {
                        return;
                    }
                }
            }
        }
    }
}

+ (NSArray<YBItem *> *)snapshot {
    NSMutableArray<YBItem *> *items = [NSMutableArray array];
    YBRunOnMainBlocking(^BOOL {
        UIApplication *app = [UIApplication sharedApplication];
        NSArray<UIWindow *> *windows = app.windows;
        for (UIWindow *window in windows) {
            if (window.tag == YB_TAG || window.hidden || window.alpha < 0.01) {
                continue;
            }
            if (![window isKindOfClass:[UIWindow class]]) {
                continue;
            }
            YBCollectElement(window, 0, items);
            if (items.count > (NSUInteger)YBMaxNodes) {
                break;
            }
        }
        return YES;
    });
    return [items copy];
}

+ (NSString *)describeScreen {
    NSArray<YBItem *> *items = [self snapshot];
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSInteger length = 0;
    for (YBItem *item in items) {
        NSString *text = YBNormalize(item.text);
        if (text.length == 0 || text.length > 40) {
            continue;
        }
        if ([seen containsObject:text]) {
            continue;
        }
        [seen addObject:text];
        [labels addObject:text];
        length += (NSInteger)text.length;
        if (labels.count >= 12 || length >= 180) {
            break;
        }
    }
    return labels.count ? [labels componentsJoinedByString:@" / "]
                        : [NSString stringWithFormat:@"无可读控件（节点数=%lu）", (unsigned long)items.count];
}

#pragma mark - 查找

+ (YBItem *)findText:(NSString *)text inItems:(NSArray<YBItem *> *)items exact:(BOOL)exact {
    NSString *key = YBNormalize(text);
    if (key.length == 0) {
        return nil;
    }
    YBItem *best = nil;
    CGFloat bestArea = CGFLOAT_MAX;
    for (YBItem *item in items) {
        NSString *candidate = YBNormalize(item.text);
        if (candidate.length == 0) {
            continue;
        }
        BOOL hit = exact ? [candidate isEqualToString:key] : ([candidate containsString:key] || [key containsString:candidate]);
        if (!hit) {
            continue;
        }
        CGFloat area = item.frame.size.width * item.frame.size.height;
        BOOL better = NO;
        if (best == nil) {
            better = YES;
        } else if (item.tappable && !best.tappable) {
            better = YES;
        } else if (item.tappable == best.tappable && area < bestArea) {
            better = YES;
        }
        if (better) {
            best = item;
            bestArea = area;
        }
    }
    return best;
}

+ (YBItem *)findIdent:(NSString *)ident inItems:(NSArray<YBItem *> *)items {
    if (ident.length == 0) {
        return nil;
    }
    for (YBItem *item in items) {
        if ([item.ident isEqualToString:ident]) {
            return item;
        }
    }
    return nil;
}

+ (BOOL)screenHasText:(NSString *)text exact:(BOOL)exact {
    return [self findText:text inItems:[self snapshot] exact:exact] != nil;
}

#pragma mark - 点击

+ (BOOL)tapItem:(YBItem *)item {
    if (!item) {
        return NO;
    }
    __block BOOL ok = NO;
    YBRunOnMainBlocking(^BOOL {
        UIView *view = item.view;

        // 1) 原生控件：直接派发 touch 事件
        UIControl *control = nil;
        if ([view isKindOfClass:[UIControl class]]) {
            control = (UIControl *)view;
        } else {
            UIView *probe = view.superview;
            NSInteger guard = 0;
            while (probe && guard++ < 6) {
                if ([probe isKindOfClass:[UIControl class]] && probe.window) {
                    control = (UIControl *)probe;
                    break;
                }
                probe = probe.superview;
            }
        }
        if (control && control.enabled && control.userInteractionEnabled && control.window) {
            [control sendActionsForControlEvents:UIControlEventTouchDown];
            [control sendActionsForControlEvents:UIControlEventTouchUpInside];
            ok = YES;
            return YES;
        }

        // 2) 手势识别器：KVC 触发 ended 状态（WebView / SwiftUI 常见）
        if (view && view.window) {
            for (UIGestureRecognizer *gr in view.gestureRecognizers) {
                if (![gr isKindOfClass:[UITapGestureRecognizer class]]) {
                    continue;
                }
                @try {
                    [gr setValue:@(UIGestureRecognizerStateEnded) forKey:@"state"];
                    ok = YES;
                } @catch (__unused NSException *e) {
                }
                if (ok) {
                    return YES;
                }
            }
        }

        // 3) AX 元素自我激活（WebKit H5 节点走这条）
        id element = item.element ?: view;
        if ([element respondsToSelector:@selector(accessibilityActivate)]) {
            @try {
                if ([element accessibilityActivate]) {
                    ok = YES;
                    return YES;
                }
            } @catch (__unused NSException *e) {
            }
        }

        // 4) 兜底：对 AX 元素的 activationPoint 做一次 UIControl 命中
        if (view && view.window) {
            CGPoint windowPoint = item.point;
            UIView *hit = [view.window hitTest:windowPoint withEvent:nil];
            NSInteger guard = 0;
            while (hit && guard++ < 6) {
                if ([hit isKindOfClass:[UIControl class]]) {
                    UIControl *c = (UIControl *)hit;
                    [c sendActionsForControlEvents:UIControlEventTouchUpInside];
                    ok = YES;
                    return YES;
                }
                if (hit.gestureRecognizers.count > 0) {
                    for (UIGestureRecognizer *gr in hit.gestureRecognizers) {
                        if (![gr isKindOfClass:[UITapGestureRecognizer class]]) {
                            continue;
                        }
                        @try {
                            [gr setValue:@(UIGestureRecognizerStateEnded) forKey:@"state"];
                            ok = YES;
                        } @catch (__unused NSException *e) {
                        }
                    }
                    if (ok) {
                        return YES;
                    }
                }
                hit = hit.superview;
            }
        }
        return YES;
    });
    return ok;
}

#pragma mark - 输入

+ (BOOL)inputText:(NSString *)text nearHint:(NSString *)hint {
    if (text.length == 0) {
        return NO;
    }
    __block BOOL ok = NO;
    NSString *needle = YBNormalize(hint);
    YBRunOnMainBlocking(^BOOL {
        NSMutableArray<UIView *> *fields = [NSMutableArray array];
        for (UIWindow *window in [UIApplication sharedApplication].windows) {
            if (window.tag == YB_TAG || window.hidden) {
                continue;
            }
            [self collectEditableIn:window into:fields depth:0];
        }

        UIView *target = nil;
        if (needle.length) {
            for (UIView *candidate in fields) {
                NSString *signature = YBNormalize([YBUi textOfView:candidate]);
                if ([signature containsString:needle]) {
                    target = candidate;
                    break;
                }
            }
        }
        if (!target) {
            for (UIView *candidate in fields) {
                if ([candidate isFirstResponder]) {
                    target = candidate;
                    break;
                }
            }
        }
        if (!target) {
            target = fields.firstObject;
        }
        if (!target) {
            return YES;
        }

        if ([target isKindOfClass:[UITextField class]]) {
            UITextField *field = (UITextField *)target;
            if (field.enabled == NO || field.userInteractionEnabled == NO) {
                return YES;
            }
            [field becomeFirstResponder];
            field.text = text;
            [field sendActionsForControlEvents:UIControlEventEditingChanged];
            ok = YES;
        } else if ([target isKindOfClass:[UITextView class]]) {
            UITextView *textView = (UITextView *)target;
            [textView becomeFirstResponder];
            textView.text = text;
            [[NSNotificationCenter defaultCenter] postNotificationName:UITextViewTextDidChangeNotification
                                                                object:textView];
            ok = YES;
        } else if ([target conformsToProtocol:@protocol(UIKeyInput)]) {
            [target becomeFirstResponder];
            id<UIKeyInput> input = (id<UIKeyInput>)target;
            if ([input hasText]) {
                [input deleteBackward];
            }
            [input insertText:text];
            ok = YES;
        }
        return YES;
    });
    return ok;
}

+ (void)collectEditableIn:(UIView *)view into:(NSMutableArray<UIView *> *)fields depth:(NSInteger)depth {
    if (!view || depth > 40 || fields.count > 40) {
        return;
    }
    if (view.isHidden || view.alpha < 0.01 || !view.window) {
        return;
    }
    if ([view isKindOfClass:[UITextField class]] || [view isKindOfClass:[UITextView class]]) {
        if (view.isUserInteractionEnabled) {
            [fields addObject:view];
        }
    }
    for (UIView *sub in view.subviews) {
        [self collectEditableIn:sub into:fields depth:depth + 1];
    }
}

#pragma mark - 滚动

+ (BOOL)scrollBy:(CGFloat)delta {
    __block BOOL ok = NO;
    YBRunOnMainBlocking(^BOOL {
        NSMutableArray<UIScrollView *> *all = [NSMutableArray array];
        for (UIWindow *window in [UIApplication sharedApplication].windows) {
            if (window.tag == YB_TAG || window.hidden) {
                continue;
            }
            [self collectScrollViewsIn:window into:all depth:0];
        }
        UIScrollView *best = nil;
        CGFloat bestArea = 0;
        for (UIScrollView *scroll in all) {
            if (!scroll.window || scroll.hidden || scroll.alpha < 0.01) {
                continue;
            }
            if (scroll.contentSize.height <= scroll.bounds.size.height + 8) {
                continue;
            }
            CGRect frame = [scroll convertRect:scroll.bounds toView:nil];
            // 跳过屏幕外的滚动视图（Tab 页、隐藏容器）
            if (frame.size.height < 120 || CGRectGetMaxY(frame) <= 80) {
                continue;
            }
            CGFloat area = frame.size.width * frame.size.height;
            if (area > bestArea) {
                bestArea = area;
                best = scroll;
            }
        }
        if (!best) {
            return YES;
        }
        CGFloat maxY = MAX(0, best.contentSize.height - best.bounds.size.height + best.contentInset.bottom);
        CGFloat targetY = MIN(MAX(0, best.contentOffset.y + delta), maxY);
        if (fabs(targetY - best.contentOffset.y) < 1.0) {
            ok = NO;
            return YES;
        }
        [best setContentOffset:CGPointMake(best.contentOffset.x, targetY) animated:YES];
        ok = YES;
        return YES;
    });
    return ok;
}

+ (void)collectScrollViewsIn:(UIView *)view into:(NSMutableArray<UIScrollView *> *)out depth:(NSInteger)depth {
    if (!view || depth > 40 || out.count > 200) {
        return;
    }
    if ([view isKindOfClass:[UIScrollView class]]) {
        [out addObject:(UIScrollView *)view];
    }
    for (UIView *sub in view.subviews) {
        [self collectScrollViewsIn:sub into:out depth:depth + 1];
    }
}

#pragma mark - 状态

+ (BOOL)isGenerating {
    NSArray<YBItem *> *items = [self snapshot];
    for (YBItem *item in items) {
        NSString *text = YBNormalize(item.text);
        if ([text containsString:@"停止生成"] || [text containsString:@"中断模型"] || [text containsString:@"停止回答"]) {
            return YES;
        }
    }
    return NO;
}

@end
