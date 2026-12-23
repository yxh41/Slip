#import "SLConfig.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdarg.h>
#import <stdio.h>
#import <unistd.h>

static const char *SLPrimaryLogPath = "/var/jb/var/mobile/Library/Preferences/Slip-Diagnostic.log";
static const char *SLFallbackLogPath = "/var/mobile/Library/Preferences/Slip-Diagnostic.log";
static const char *SLTargetPath = "/var/jb/var/mobile/Library/Preferences/com.yxh41.slip.target";
static const off_t SLLogMaxBytes = 512 * 1024;

static pthread_mutex_t sLogLock = PTHREAD_MUTEX_INITIALIZER;

static const char *SLLogPath(void) {
    static const char *path = NULL;
    if (!path) {
        path = (access("/var/jb", F_OK) == 0) ? SLPrimaryLogPath : SLFallbackLogPath;
    }
    return path;
}

void SLLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    NSDate *now = [NSDate date];
    static NSDateFormatter *fm = nil;
    if (!fm) {
        fm = [[NSDateFormatter alloc] init];
        fm.dateFormat = @"HH:mm:ss.SSS";
    }
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [fm stringFromDate:now], msg];

    pthread_mutex_lock(&sLogLock);
    const char *path = SLLogPath();
    FILE *f = fopen(path, "a");
    if (f) {
        fseek(f, 0, SEEK_END);
        if (ftell(f) > SLLogMaxBytes) {
            fclose(f);
            truncate(path, 0);
            f = fopen(path, "a");
        }
        if (f) {
            fputs(line.UTF8String, f);
            fclose(f);
        }
    }
    pthread_mutex_unlock(&sLogLock);
    NSLog(@"[Slip] %@", msg);
}

NSString *SLTargetBundleId(void) {
    NSString *fallback = @"com.apple.mobilesafari";
    const char *path = SLTargetPath;
    if (access(path, F_OK) != 0) return fallback;
    NSError *err = nil;
    NSString *raw = [NSString stringWithContentsOfFile:@(path) encoding:NSUTF8StringEncoding error:&err];
    if (err || raw.length == 0) return fallback;
    NSString *bid = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    // 只允许合法 bundleID 字符，避免被写入的内容污染调用
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"];
    if (bid.length < 4 || bid.length > 120 ||
        [bid rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        SLLog(@"[config] 目标 bundleID 非法，回落 Safari: %@", bid);
        return fallback;
    }
    return bid;
}

static UIWindowScene *SLActiveWindowScene(void) {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindowScene *fallback = nil;
    for (UIScene *s in app.connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!fallback) fallback = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
    }
    return fallback;
}

CGSize SLSceneCanvasSize(void) {
    CGSize s = UIScreen.mainScreen.bounds.size;
    CGFloat w = MIN(s.width, s.height);
    CGFloat h = MAX(s.width, s.height);
    if (w < 1.0 || h < 1.0) { w = 390.0; h = 844.0; }
    return CGSizeMake(w, h);
}

CGSize SLCardFloatSize(void) {
    CGRect bounds = SLActiveWindowScene().coordinateSpace.bounds;
    CGFloat sh = bounds.size.height > 0 ? bounds.size.height : 844.0;
    CGSize canvas = SLSceneCanvasSize();
    // 🔴 v0.1.4：卡片必须与场景画布同比例（390:844），整屏内容等比缩放后铺满卡片、不裁切。
    // 旧版硬按 9:16 做卡片，但场景仍是 390x844 ⇒ 内容要么被裁、要么对不上小窗。
    CGFloat h = MIN(sh * 0.72, 640.0);
    CGFloat w = round(h * canvas.width / canvas.height);
    h = round(w * canvas.height / canvas.width);
    return CGSizeMake(w, h);
}

CGFloat SLDockedWidth(void) {
    return 156.0;
}

CGFloat SLTriggerZoneWidth(void) {
    return 64.0;
}

CGFloat SLTriggerZoneHeight(void) {
    return 80.0;
}

static NSString *sSLHostedBundleId = nil;
static pthread_mutex_t sSLHostedLock = PTHREAD_MUTEX_INITIALIZER;

void SLSetHostedBundleId(NSString *bid) {
    pthread_mutex_lock(&sSLHostedLock);
    sSLHostedBundleId = bid.length ? [bid copy] : nil;
    pthread_mutex_unlock(&sSLHostedLock);
}

NSString *SLHostedBundleId(void) {
    pthread_mutex_lock(&sSLHostedLock);
    NSString *v = sSLHostedBundleId;
    pthread_mutex_unlock(&sSLHostedLock);
    return v;
}

/// 取对象的 bundleIdentifier / displayIdentifier。
/// 🔴 v0.1.1：主屏上 `-_accessibilityFrontMostApplication` 返回的是 **SpringBoard 自己**
///    （bundleID = com.apple.springboard），不是 nil ⇒ 必须比 bundleID，
///    不能拿「非 nil」当「有前台 App」，否则主屏触发层永远被当成阻塞。
static NSString *SLFrontBundleId(id app) {
    if (!app) return nil;
    for (NSString *nm in @[ @"bundleIdentifier", @"displayIdentifier" ]) {
        SEL s = NSSelectorFromString(nm);
        if (![app respondsToSelector:s]) continue;
        id v = ((id (*)(id, SEL))objc_msgSend)(app, s);
        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return (NSString *)v;
    }
    return nil;
}

BOOL SLInteractionBlocked(void) {
    // 前台有普通 App 时，主屏触发不该抢；只有前台就是 SpringBoard 自己在主屏时才放行。
    Class sb = NSClassFromString(@"SpringBoard");
    id sbApp = (sb && [sb respondsToSelector:@selector(sharedApplication)])
        ? ((id (*)(id, SEL))objc_msgSend)(sb, @selector(sharedApplication)) : nil;
    SEL frontSel = NSSelectorFromString(@"_accessibilityFrontMostApplication");
    if (sbApp && [sbApp respondsToSelector:frontSel]) {
        id front = ((id (*)(id, SEL))objc_msgSend)(sbApp, frontSel);
        NSString *fb = SLFrontBundleId(front);
        if (fb.length) {
            if (![fb isEqualToString:@"com.apple.springboard"]) {
                // 🔴 v0.1.2：Slip 打开后 launchApplicationWithIdentifier 会把托管 App 变成前台，
                // 旧逻辑对「前台≠SpringBoard」一律阻塞 ⇒ 成功触发一次后，窗口没关之前触发区永远失效。
                // 只放行「前台正是 Slip 当前托管的那个 App」（挂靠态再触发同目标会拉回浮卡；换目标走新开先关旧）。
                NSString *hosted = SLHostedBundleId();
                if (!(hosted.length && [fb isEqualToString:hosted])) return YES;
            }
        }
    }
    Class ls = NSClassFromString(@"SBLockScreenManager");
    id lsMgr = (ls && [ls respondsToSelector:@selector(sharedInstance)])
        ? ((id (*)(id, SEL))objc_msgSend)(ls, @selector(sharedInstance)) : nil;
    SEL visSel = NSSelectorFromString(@"isLockScreenVisible");
    if (lsMgr && [lsMgr respondsToSelector:visSel]) {
        BOOL vis = ((BOOL (*)(id, SEL))objc_msgSend)(lsMgr, visSel);
        if (vis) return YES;
    }
    return NO;
}
