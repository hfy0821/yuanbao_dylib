//
//  YBWeb.m
//

#import "YBWeb.h"
#import <objc/runtime.h>

static const void *YBConfigInjectedKey = &YBConfigInjectedKey;

#pragma mark - 注入脚本

static NSString *YBJavaScriptSource(void) {
    static NSString *source = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        source = [@[
            @"(function(){if(window.__ybh)return;window.__ybh=1;",
            @"function N(s){return (s==null?'':String(s)).replace(/[\\s\\u00a0\\u200b\\u3000]+/g,'');}",
            @"function vis(el){try{var r=el.getBoundingClientRect();if(r.width<2||r.height<2)return false;var s=window.getComputedStyle(el);if(!s)return true;if(s.display==='none'||s.visibility==='hidden')return false;if(parseFloat(s.opacity||'1')<0.05)return false;return true;}catch(e){return false;}}",
            @"function dep(el){var d=0,p=el;while(p){d++;p=p.parentElement;}return d;}",
            @"function pick(t,fuzzy){t=N(t);var els=document.querySelectorAll('*');var best=null,bd=-1;for(var i=0;i<els.length;i++){var el=els[i];var tx=N(el.innerText||el.textContent||'');if(!tx)continue;var hit=fuzzy?(tx.indexOf(t)>=0):(tx===t);if(!hit)continue;if(!vis(el))continue;var inner=0;for(var j=0;j<el.children.length;j++){var ct=N(el.children[j].innerText||el.children[j].textContent||'');if(ct===t)inner++;}if(inner>0)continue;var d=dep(el);if(d>bd){best=el;bd=d;}}return best;}",
            @"function fire(el,type){try{var e=new MouseEvent(type,{bubbles:true,cancelable:true,view:window});el.dispatchEvent(e);}catch(e){}}",
            @"function hit(el){try{el.scrollIntoView({block:'center'});}catch(e){}fire(el,'pointerdown');fire(el,'mousedown');try{if(el.focus)el.focus();}catch(e){}fire(el,'pointerup');fire(el,'mouseup');try{if(el.click)el.click();}catch(e){}fire(el,'click');return true;}",
            @"window.__ybhTap=function(t,fuzzy){var el=pick(t,fuzzy);if(!el)return 'none';return hit(el)?'ok':'fail';};",
            @"window.__ybhExists=function(t,fuzzy){return pick(t,fuzzy)?'1':'0';};",
            @"window.__ybhSet=function(hint,value){var nodes=document.querySelectorAll('input,textarea,[contenteditable=\"true\"]');var best=null;for(var i=0;i<nodes.length;i++){var el=nodes[i];if(!vis(el))continue;var ph=N(el.getAttribute('placeholder')||el.getAttribute('aria-label')||'');if(hint&&ph&&ph.indexOf(N(hint))>=0){best=el;break;}if(!best)best=el;}if(!best)return 'none';try{best.focus();}catch(e){}if(best.tagName==='INPUT'||best.tagName==='TEXTAREA'){var proto=best.tagName==='INPUT'?HTMLInputElement.prototype:HTMLTextAreaElement.prototype;var d=Object.getOwnPropertyDescriptor(proto,'value');try{if(d&&d.set){d.set.call(best,value);}else{best.value=value;}}catch(e){best.value=value;}fire(best,'input');fire(best,'change');return 'ok';}if(best.isContentEditable){try{best.innerText=value;}catch(e){return 'fail';}fire(best,'input');return 'ok';}return 'fail';};",
            @"window.__ybhText=function(){try{return N(document.body?document.body.innerText:'').slice(0,3000);}catch(e){return '';}};",
            @"window.__ybhScroll=function(dy){try{window.scrollBy(0,dy);return 'ok';}catch(e){return 'fail';}};",
            @"})();"
        ] componentsJoinedByString:@""];
    });
    return source;
}

#pragma mark - WKWebView 初始化挂钩

static void YBPrepareConfiguration(WKWebViewConfiguration *configuration) {
    if (!configuration) {
        return;
    }
    if (objc_getAssociatedObject(configuration, YBConfigInjectedKey)) {
        return;
    }
    objc_setAssociatedObject(configuration, YBConfigInjectedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    WKUserContentController *controller = configuration.userContentController;
    if (!controller) {
        controller = [[WKUserContentController alloc] init];
        configuration.userContentController = controller;
    }
    WKUserScript *script = [[WKUserScript alloc] initWithSource:YBJavaScriptSource()
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                               forMainFrameOnly:NO];
    [controller addUserScript:script];
}

@interface WKWebView (YBInject)
- (instancetype)ybh_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration;
- (instancetype)ybh_initWithCoder:(NSCoder *)coder;
@end

@implementation WKWebView (YBInject)

- (instancetype)ybh_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    @try {
        YBPrepareConfiguration(configuration);
    } @catch (__unused NSException *e) {
    }
    return [self ybh_initWithFrame:frame configuration:configuration];
}

- (instancetype)ybh_initWithCoder:(NSCoder *)coder {
    id instance = [self ybh_initWithCoder:coder];
    @try {
        if ([instance isKindOfClass:[WKWebView class]]) {
            [(WKWebView *)instance evaluateJavaScript:YBJavaScriptSource() completionHandler:nil];
        }
    } @catch (__unused NSException *e) {
    }
    return instance;
}

@end

#pragma mark - YBWeb

@interface YBWeb (Private)
+ (void)collectWebViewsIn:(UIView *)view into:(NSMutableArray<WKWebView *> *)out depth:(NSInteger)depth;
+ (NSString *)run:(NSString *)script;
@end

@implementation YBWeb

+ (void)installHook {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = NSClassFromString(@"WKWebView");
        if (!cls) {
            YBLogLine(@"JS 通道：未找到 WKWebView，H5 操作不可用");
            return;
        }
        SEL frameSel = @selector(initWithFrame:configuration:);
        SEL frameNew = @selector(ybh_initWithFrame:configuration:);
        SEL coderSel = @selector(initWithCoder:);
        SEL coderNew = @selector(ybh_initWithCoder:);

        Method a = class_getInstanceMethod(cls, frameSel);
        Method b = class_getInstanceMethod(cls, frameNew);
        if (a && b) {
            method_exchangeImplementations(a, b);
        }
        Method c = class_getInstanceMethod(cls, coderSel);
        Method d = class_getInstanceMethod(cls, coderNew);
        if (c && d) {
            method_exchangeImplementations(c, d);
        }
        YBLogLine(@"JS 通道：WKWebView 注入挂钩已就绪");
    });
}

+ (NSArray<WKWebView *> *)visibleWebViews {
    NSMutableArray<WKWebView *> *result = [NSMutableArray array];
    YBRunOnMainBlocking(^BOOL {
        for (UIWindow *window in [UIApplication sharedApplication].windows) {
            if (window.tag == YB_TAG || window.hidden) {
                continue;
            }
            [self collectWebViewsIn:window into:result depth:0];
        }
        return YES;
    });
    return result;
}

+ (void)collectWebViewsIn:(UIView *)view into:(NSMutableArray<WKWebView *> *)out depth:(NSInteger)depth {
    if (!view || depth > 40 || out.count > 16) {
        return;
    }
    if ([view isKindOfClass:[WKWebView class]] && view.window && !view.hidden) {
        [out addObject:(WKWebView *)view];
    }
    for (UIView *sub in view.subviews) {
        [self collectWebViewsIn:sub into:out depth:depth + 1];
    }
}

+ (NSString *)jsLiteral:(NSString *)text {
    NSString *value = text ?: @"";
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[ value ] options:0 error:NULL];
    if (!data) {
        return @"''";
    }
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    // ["xxx"] -> "xxx"
    if (json.length >= 2) {
        return [json substringWithRange:NSMakeRange(1, json.length - 2)];
    }
    return @"''";
}

+ (id)evaluateIn:(WKWebView *)webView script:(NSString *)script {
    if (!webView || script.length == 0) {
        return nil;
    }
    if ([NSThread isMainThread]) {
        // 主线程不做阻塞等待，直接异步求值
        [webView evaluateJavaScript:script completionHandler:nil];
        return nil;
    }
    __block id value = nil;
    dispatch_semaphore_t sema = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
                value = result;
                dispatch_semaphore_signal(sema);
            }];
        } @catch (__unused NSException *e) {
            dispatch_semaphore_signal(sema);
        }
    });
    dispatch_semaphore_wait(sema, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)));
    return value;
}

+ (NSString *)run:(NSString *)script {
    for (WKWebView *webView in [self visibleWebViews]) {
        if (!webView.URL) {
            continue;
        }
        id value = [self evaluateIn:webView script:script];
        if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
            return (NSString *)value;
        }
    }
    return nil;
}

+ (BOOL)jsTap:(NSString *)text fuzzy:(BOOL)fuzzy {
    NSString *script = [NSString stringWithFormat:@"(window.__ybhTap&&window.__ybhTap(%@,%@))||'none'",
                        [self jsLiteral:text], fuzzy ? @"true" : @"false"];
    NSString *result = [self run:script];
    BOOL ok = [result isEqualToString:@"ok"];
    if (ok) {
        YBLogLine(@"H5：已点击「%@」", text);
    }
    return ok;
}

+ (BOOL)jsExists:(NSString *)text fuzzy:(BOOL)fuzzy {
    NSString *script = [NSString stringWithFormat:@"(window.__ybhExists&&window.__ybhExists(%@,%@))||'0'",
                        [self jsLiteral:text], fuzzy ? @"true" : @"false"];
    return [[self run:script] isEqualToString:@"1"];
}

+ (BOOL)jsInput:(NSString *)value hint:(NSString *)hint {
    NSString *script = [NSString stringWithFormat:@"(window.__ybhSet&&window.__ybhSet(%@,%@))||'none'",
                        [self jsLiteral:hint ?: @""], [self jsLiteral:value]];
    BOOL ok = [[self run:script] isEqualToString:@"ok"];
    if (ok) {
        YBLogLine(@"H5：已写入输入内容");
    }
    return ok;
}

+ (BOOL)jsScrollBy:(CGFloat)dy {
    NSString *script = [NSString stringWithFormat:@"(window.__ybhScroll&&window.__ybhScroll(%ld))||'fail'",
                        (long)dy];
    return [[self run:script] isEqualToString:@"ok"];
}

+ (NSString *)jsBodyText {
    return [self run:@"(window.__ybhText&&window.__ybhText())||''"];
}

@end
