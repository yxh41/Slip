#import "SLConfig.h"
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdarg.h>
#import <stdio.h>
#import <unistd.h>

static const char *SLPrimaryLogPath = "/var/jb/var/mobile/Library/Preferences/Slip-Diagnostic.log";
static const char *SLFallbackLogPath = "/var/mobile/Library/Preferences/Slip-Diagnostic.log";
static const char *SLPrefsDir = "/var/jb/var/mobile/Library/Preferences";
static const char *SLFallbackPrefsDir = "/var/mobile/Library/Preferences";
static const char *SLTargetPath = "/var/jb/var/mobile/Library/Preferences/com.yxh41.slip.target";
static const char *SLLastPath = "/var/jb/var/mobile/Library/Preferences/com.yxh41.slip.last";
static const char *SLFavPath = "/var/jb/var/mobile/Library/Preferences/com.yxh41.slip.favorites";
static const off_t SLLogMaxBytes = 512 * 1024;

static NSString *SLPrefsFile(const char *name) {
    const char *dir = (access("/var/jb", F_OK) == 0) ? SLPrefsDir : SLFallbackPrefsDir;
    return [NSString stringWithFormat:@"%s/%s", dir, name];
}

static BOOL SLValidBundleId(NSString *bid) {
    if (bid.length < 4 || bid.length > 120) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"];
    return [bid rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound;
}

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
    // v0.1.24（C 批）：选择器/上次打开记在 last，优先于手动 target；都没有则 Safari。
    for (NSString *path in @[ SLPrefsFile("com.yxh41.slip.last"), @(SLTargetPath) ]) {
        if (access(path.UTF8String, F_OK) != 0) continue;
        NSError *err = nil;
        NSString *raw = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&err];
        if (err || raw.length == 0) continue;
        NSString *bid = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (SLValidBundleId(bid)) return bid;
        SLLog(@"[config] 目标 bundleID 非法，忽略: %@", bid);
    }
    return fallback;
}

void SLRememberTarget(NSString *bundleId) {
    if (!SLValidBundleId(bundleId)) return;
    NSError *err = nil;
    [bundleId writeToFile:SLPrefsFile("com.yxh41.slip.last")
               atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (err) SLLog(@"[config] 记住目标失败 %@: %@", bundleId, err.localizedDescription);
    else SLLog(@"[config] 记住目标 %@", bundleId);
}

NSString *SLLastTargetBundleId(void) {
    NSString *raw = [NSString stringWithContentsOfFile:SLPrefsFile("com.yxh41.slip.last")
                                              encoding:NSUTF8StringEncoding error:nil];
    NSString *bid = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return SLValidBundleId(bid) ? bid : nil;
}

NSArray<NSString *> *SLFavorites(void) {
    NSString *path = SLPrefsFile("com.yxh41.slip.favorites");
    NSError *err = nil;
    NSString *raw = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&err];
    if (err || raw.length == 0) return @[];
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *bid = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (SLValidBundleId(bid) && ![seen containsObject:bid]) {
            [seen addObject:bid];
            [out addObject:bid];
        }
    }
    return out;
}

BOOL SLToggleFavorite(NSString *bundleId) {
    if (!SLValidBundleId(bundleId)) return NO;
    NSMutableArray *favs = [SLFavorites() mutableCopy];
    BOOL added = ![favs containsObject:bundleId];
    if (added) [favs addObject:bundleId];
    else [favs removeObject:bundleId];
    NSString *content = [favs componentsJoinedByString:@"\n"];
    NSError *err = nil;
    [content writeToFile:SLPrefsFile("com.yxh41.slip.favorites")
              atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (err) SLLog(@"[config] 收藏写入失败: %@", err.localizedDescription);
    else SLLog(@"[config] 收藏 %@ ⇒ %@", bundleId, added ? @"已收藏" : @"已取消");
    return added;
}

NSArray<NSDictionary *> *SLInstalledApps(void) {
    Class cls = NSClassFromString(@"LSApplicationWorkspace");
    id ws = (cls && [cls respondsToSelector:@selector(defaultWorkspace)])
        ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(defaultWorkspace)) : nil;
    if (!ws || ![ws respondsToSelector:@selector(allApplications)]) {
        SLLog(@"[config] 无法取 LSApplicationWorkspace.allApplications");
        return @[];
    }
    NSArray *apps = ((id (*)(id, SEL))objc_msgSend)(ws, @selector(allApplications));
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id proxy in apps) {
        @try {
            SEL bidSel = @selector(bundleIdentifier);
            if (![proxy respondsToSelector:bidSel]) continue;
            NSString *bid = ((id (*)(id, SEL))objc_msgSend)(proxy, bidSel);
            if (![bid isKindOfClass:[NSString class]] || !SLValidBundleId(bid) || [seen containsObject:bid]) continue;
            SEL typeSel = @selector(applicationType);
            if ([proxy respondsToSelector:typeSel]) {
                NSString *type = ((id (*)(id, SEL))objc_msgSend)(proxy, typeSel);
                // 只列用户 App，排除系统组件与越狱插件容器
                if ([type isKindOfClass:[NSString class]] && ![type isEqualToString:@"User"]) continue;
            }
            SEL nameSel = @selector(localizedName);
            NSString *name = ([proxy respondsToSelector:nameSel])
                ? ((id (*)(id, SEL))objc_msgSend)(proxy, nameSel) : nil;
            if (![name isKindOfClass:[NSString class]] || name.length == 0) name = bid;
            [seen addObject:bid];
            [out addObject:@{ @"bid": bid, @"name": name }];
        } @catch (NSException *e) {}
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    SLLog(@"[config] 已安装 App 列表 count=%lu", (unsigned long)out.count);
    return out;
}

/// v0.1.84：按 bundleID 直接问 LSApplicationProxy 要显示名（含系统 App，且不扫全表，扇形弹出不卡）。
NSString *SLAppNameForBundleId(NSString *bundleId) {
    if (bundleId.length == 0) return nil;
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    SEL proxySel = NSSelectorFromString(@"applicationProxyForIdentifier:");
    id proxy = (proxyCls && [proxyCls respondsToSelector:proxySel])
        ? ((id (*)(id, SEL, id))objc_msgSend)(proxyCls, proxySel, bundleId) : nil;
    if (!proxy) return nil;
    NSString *name = nil;
    @try {
        if ([proxy respondsToSelector:@selector(localizedName)]) {
            name = ((id (*)(id, SEL))objc_msgSend)(proxy, @selector(localizedName));
        }
    } @catch (NSException *e) {}
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    return name;
}

/// v0.1.84：全部应用（含系统 App），收藏添加页用；扇形菜单只用上面的单点查询，不扫全表。
NSArray<NSDictionary *> *SLAllApps(void) {
    Class cls = NSClassFromString(@"LSApplicationWorkspace");
    id ws = (cls && [cls respondsToSelector:@selector(defaultWorkspace)])
        ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(defaultWorkspace)) : nil;
    if (!ws || ![ws respondsToSelector:@selector(allApplications)]) return @[];
    NSArray *apps = ((id (*)(id, SEL))objc_msgSend)(ws, @selector(allApplications));
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id proxy in apps) {
        @try {
            SEL bidSel = @selector(bundleIdentifier);
            if (![proxy respondsToSelector:bidSel]) continue;
            NSString *bid = ((id (*)(id, SEL))objc_msgSend)(proxy, bidSel);
            if (![bid isKindOfClass:[NSString class]] || !SLValidBundleId(bid) || [seen containsObject:bid]) continue;
            NSString *name = nil;
            if ([proxy respondsToSelector:@selector(localizedName)]) {
                name = ((id (*)(id, SEL))objc_msgSend)(proxy, @selector(localizedName));
            }
            if (![name isKindOfClass:[NSString class]] || name.length == 0) name = bid;
            [seen addObject:bid];
            [out addObject:@{ @"bid": bid, @"name": name }];
        } @catch (NSException *e) {}
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    SLLog(@"[config] 全部 App 列表 count=%lu", (unsigned long)out.count);
    return out;
}

#pragma mark - v0.1.30（D2）设置项存储

/// 设置文件：纯文本 key=value，每行一项；缺省由各读取点的 fallback 决定。
static NSMutableDictionary<NSString *, NSString *> *SLReadSettings(void) {
    NSMutableDictionary<NSString *, NSString *> *out = [NSMutableDictionary dictionary];
    NSError *err = nil;
    NSString *raw = [NSString stringWithContentsOfFile:SLPrefsFile("com.yxh41.slip.settings")
                                             encoding:NSUTF8StringEncoding error:&err];
    if (err || raw.length == 0) return out;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *k = [[line substringToIndex:eq.location] stringByTrimmingCharactersInSet:ws];
        NSString *v = [[line substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:ws];
        if (k.length > 0 && v.length > 0) out[k] = v;
    }
    return out;
}

static void SLWriteSettings(NSDictionary<NSString *, NSString *> *dict) {
    NSArray<NSString *> *keys = [[dict allKeys] sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *k in keys) [lines addObject:[NSString stringWithFormat:@"%@=%@", k, dict[k]]];
    NSString *content = [lines componentsJoinedByString:@"\n"];
    NSError *err = nil;
    BOOL ok = [content writeToFile:SLPrefsFile("com.yxh41.slip.settings")
                        atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (err || !ok) SLLog(@"[config] 设置写入失败: %@", err.localizedDescription ?: @"unknown");
}

NSString *SLSettingString(NSString *key, NSString *fallback) {
    if (key.length == 0) return fallback;
    NSString *v = SLReadSettings()[key];
    return v.length > 0 ? v : fallback;
}

BOOL SLSettingBool(NSString *key, BOOL fallback) {
    if (key.length == 0) return fallback;
    NSString *v = SLReadSettings()[key].lowercaseString;
    if (v.length == 0) return fallback;
    if ([v isEqualToString:@"1"] || [v isEqualToString:@"true"] || [v isEqualToString:@"yes"] ||
        [v isEqualToString:@"on"]) return YES;
    if ([v isEqualToString:@"0"] || [v isEqualToString:@"false"] || [v isEqualToString:@"no"] ||
        [v isEqualToString:@"off"]) return NO;
    return fallback;
}

void SLSetSettingString(NSString *key, NSString *value) {
    if (key.length == 0 || value.length == 0) return;
    NSMutableDictionary *dict = SLReadSettings();
    dict[key] = value;
    SLWriteSettings(dict);
    SLLog(@"[config] 设置 %@=%@", key, value);
}

void SLSetSettingBool(NSString *key, BOOL value) {
    SLSetSettingString(key, value ? @"1" : @"0");
}

void SLResetSettings(void) {
    NSString *path = SLPrefsFile("com.yxh41.slip.settings");
    if (access(path.UTF8String, F_OK) == 0) unlink(path.UTF8String);
    SLLog(@"[config] 设置恢复默认");
}

void SLSetDefaultTarget(NSString *bundleId) {
    if (!SLValidBundleId(bundleId)) return;
    NSError *err = nil;
    [bundleId writeToFile:SLPrefsFile("com.yxh41.slip.target")
               atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (err) SLLog(@"[config] 默认目标写入失败 %@: %@", bundleId, err.localizedDescription);
    SLRememberTarget(bundleId);
    SLLog(@"[config] 默认目标 ⇒ %@", bundleId);
}

// v0.1.73：卡片圆角。0~60（默认 24），最大 60；0 是合法直角。
const CGFloat SLCardCornerRadiusMin = 0.0;
const CGFloat SLCardCornerRadiusMax = 60.0;

CGFloat SLCardCornerRadius(void) {
    NSString *raw = SLSettingString(@"cornerRadius", @"24");
    if (raw.length == 0) return 24.0;
    double r = [raw doubleValue];
    if (isnan(r) || r < 0.0) r = 24.0;
    if (r < SLCardCornerRadiusMin) r = SLCardCornerRadiusMin;
    if (r > SLCardCornerRadiusMax) r = SLCardCornerRadiusMax;
    return (CGFloat)r;
}

void SLSetCardCornerRadius(CGFloat radius) {
    if (isnan(radius) || radius < 0.0) radius = 24.0;
    if (radius < SLCardCornerRadiusMin) radius = SLCardCornerRadiusMin;
    if (radius > SLCardCornerRadiusMax) radius = SLCardCornerRadiusMax;
    SLSetSettingString(@"cornerRadius", [NSString stringWithFormat:@"%.1f", radius]);
}

// v0.1.93：浮窗外围柔和阴影强度 0~100%（默认 30%，0=关闭）。
const CGFloat SLCardShadowLevelMin = 0.0;
const CGFloat SLCardShadowLevelMax = 100.0;

CGFloat SLCardShadowLevel(void) {
    NSString *raw = SLSettingString(@"cardShadow", @"30");
    double v = [raw doubleValue];
    if (isnan(v) || v < 0.0) v = 30.0;
    if (v < SLCardShadowLevelMin) v = SLCardShadowLevelMin;
    if (v > SLCardShadowLevelMax) v = SLCardShadowLevelMax;
    return (CGFloat)v;
}

void SLSetCardShadowLevel(CGFloat level) {
    if (isnan(level) || level < 0.0) level = 30.0;
    if (level < SLCardShadowLevelMin) level = SLCardShadowLevelMin;
    if (level > SLCardShadowLevelMax) level = SLCardShadowLevelMax;
    SLSetSettingString(@"cardShadow", [NSString stringWithFormat:@"%.0f", level]);
}

// v0.1.31（D3）：卡片自由缩放。0.60~1.35，非法/缺失值回退 1.0。
const CGFloat SLCardScaleMin = 0.60;
const CGFloat SLCardScaleMax = 1.35;

CGFloat SLCardScale(void) {
    NSString *raw = SLSettingString(@"cardScale", @"1");
    CGFloat s = [raw doubleValue];
    if (s <= 0.0) s = 1.0;
    if (s < SLCardScaleMin) s = SLCardScaleMin;
    if (s > SLCardScaleMax) s = SLCardScaleMax;
    return s;
}

/// v0.1.36（P0-5）：双窗口各自比例键（cardScale0 / cardScale1）；未设置为 "0"。
static NSString *SLSlotScaleKey(NSInteger slot) {
    return [NSString stringWithFormat:@"cardScale%ld", (long)(slot == 1 ? 1 : 0)];
}

CGFloat SLCardScaleForSlot(NSInteger slot) {
    NSString *raw = SLSettingString(SLSlotScaleKey(slot), @"0");
    CGFloat s = [raw doubleValue];
    if (s <= 0.0) return 0.0;   // 未单独设置 ⇒ 跟随默认档位
    if (s < SLCardScaleMin) s = SLCardScaleMin;
    if (s > SLCardScaleMax) s = SLCardScaleMax;
    return s;
}

void SLSetCardScaleForSlot(NSInteger slot, CGFloat scale) {
    NSString *key = SLSlotScaleKey(slot);
    if (scale <= 0.0) {
        SLSetSettingString(key, @"0");   // 清独立比例 ⇒ 回默认档位
        return;
    }
    if (scale < SLCardScaleMin) scale = SLCardScaleMin;
    if (scale > SLCardScaleMax) scale = SLCardScaleMax;
    SLSetSettingString(key, [NSString stringWithFormat:@"%.3f", scale]);
}

void SLSetCardScale(CGFloat scale) {
    if (scale <= 0.0) scale = 1.0;
    if (scale < SLCardScaleMin) scale = SLCardScaleMin;
    if (scale > SLCardScaleMax) scale = SLCardScaleMax;
    SLSetSettingString(@"cardScale", [NSString stringWithFormat:@"%.3f", scale]);
    // v0.1.36（P0-5）：改默认档位时清掉两窗独立比例，双窗统一跟随新档位
    SLSetCardScaleForSlot(0, 0.0);
    SLSetCardScaleForSlot(1, 0.0);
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

BOOL SLVideoLandscapeEnabled(void) {
    return SLSettingBool(@"videoLandscape", YES);
}

void SLSetVideoLandscapeEnabled(BOOL enabled) {
    SLSetSettingBool(@"videoLandscape", enabled);
}

BOOL SLSuppressAutoPiPEnabled(void) {
    return SLSettingBool(@"suppressAutoPiP", YES);
}

void SLSetSuppressAutoPiPEnabled(BOOL enabled) {
    SLSetSettingBool(@"suppressAutoPiP", enabled);
}

// v0.1.103：SpringBoard 的「设置 → 通用 → 画中画 → 自动启动画中画」开关，
// 与上滑停驻悬挂用的是同一个手势（全屏视频上滑离开 ⇒ 自动 PIP）。
// 只在 Slip 确认停住到悬挂过渡完成这段时间内临时关掉，结束立刻恢复用户原值，
// 手动点 App 内画中画按钮不受影响。
static BOOL sSlAutoPIPSuppressed = NO;
static BOOL sSlAutoPIPOriginal = YES;
static BOOL sSlAutoPIPKeyExisted = NO;
static NSUInteger sSlAutoPIPRestoreSeq = 0;

void SLSlSetAutoPIPSuppressed(BOOL suppress) {
    if (!SLSuppressAutoPiPEnabled()) return;
    CFStringRef domain = CFSTR("com.apple.springboard");
    CFStringRef key = CFSTR("SBAllowAutoPIP");
    if (suppress) {
        sSlAutoPIPRestoreSeq++;
        if (sSlAutoPIPSuppressed) return;
        CFPropertyListRef cur = CFPreferencesCopyAppValue(key, domain);
        sSlAutoPIPKeyExisted = (cur != NULL);
        sSlAutoPIPOriginal = (cur == kCFBooleanFalse) ? NO : YES;
        if (cur) CFRelease(cur);
        CFPreferencesSetAppValue(key, kCFBooleanFalse, domain);
        Boolean ok = CFPreferencesAppSynchronize(domain);
        sSlAutoPIPSuppressed = YES;
        SLLog(@"[config] 上滑悬挂 临时抑制系统自动画中画 SBAllowAutoPIP=0 原值=%d 同步=%d 键存在=%d",
              sSlAutoPIPOriginal, (int)ok, sSlAutoPIPKeyExisted);
    } else if (sSlAutoPIPSuppressed) {
        sSlAutoPIPSuppressed = NO;
        if (sSlAutoPIPKeyExisted) {
            CFPreferencesSetAppValue(key, sSlAutoPIPOriginal ? kCFBooleanTrue : kCFBooleanFalse, domain);
        } else {
            CFPreferencesSetAppValue(key, NULL, domain);
        }
        Boolean ok = CFPreferencesAppSynchronize(domain);
        SLLog(@"[config] 上滑悬挂 恢复系统自动画中画 SBAllowAutoPIP=%d 同步=%d",
              sSlAutoPIPOriginal, (int)ok);
    }
}

void SLSlScheduleAutoPIPRestore(void) {
    if (!sSlAutoPIPSuppressed) return;
    NSUInteger seq = ++sSlAutoPIPRestoreSeq;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (seq == sSlAutoPIPRestoreSeq) SLSlSetAutoPIPSuppressed(NO);
    });
}

CGSize SLSceneCanvasSize(void) {
    CGSize s = UIScreen.mainScreen.bounds.size;
    CGFloat w = MIN(s.width, s.height);
    CGFloat h = MAX(s.width, s.height);
    if (w < 1.0 || h < 1.0) { w = 390.0; h = 844.0; }
    return CGSizeMake(w, h);
}

CGSize SLVideoLandscapeCanvasSize(void) {
    CGSize p = SLSceneCanvasSize();
    return CGSizeMake(p.height, p.width);
}

CGSize SLVideoLandscapeCardSize(void) {
    CGSize s = UIScreen.mainScreen.bounds.size;
    CGFloat sw = MIN(s.width, s.height);
    CGSize canvas = SLVideoLandscapeCanvasSize();
    CGFloat w = round(sw * 0.94);
    CGFloat h = round(w * canvas.height / MAX(1.0, canvas.width));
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

// v0.1.35（D4 双窗口）：托管集合从「单个 bundleID」升级为小列表，两个窗口各记一条，
// 闸门对列表中任意一个前台 App 都放行（否则打开第二个窗口后触发层会失效）。
#define SL_MAX_HOSTED 4
static NSMutableArray<NSString *> *sSLHostedBundleIds = nil;
static pthread_mutex_t sSLHostedLock = PTHREAD_MUTEX_INITIALIZER;

void SLHostedAddBundleId(NSString *bid) {
    if (bid.length == 0) return;
    pthread_mutex_lock(&sSLHostedLock);
    if (!sSLHostedBundleIds) sSLHostedBundleIds = [NSMutableArray array];
    if (![sSLHostedBundleIds containsObject:bid]) {
        [sSLHostedBundleIds addObject:[bid copy]];
        if (sSLHostedBundleIds.count > SL_MAX_HOSTED) {
            [sSLHostedBundleIds removeObjectAtIndex:0];
        }
    }
    int n = (int)sSLHostedBundleIds.count;
    pthread_mutex_unlock(&sSLHostedLock);
    SLLog(@"[config] 托管集合 + %@ ⇒ %d 个", bid, n);
}

void SLHostedRemoveBundleId(NSString *bid) {
    if (bid.length == 0) return;
    pthread_mutex_lock(&sSLHostedLock);
    [sSLHostedBundleIds removeObject:bid];
    int n = (int)sSLHostedBundleIds.count;
    pthread_mutex_unlock(&sSLHostedLock);
    SLLog(@"[config] 托管集合 - %@ ⇒ %d 个", bid, n);
}

BOOL SLIsHostedBundleId(NSString *bid) {
    if (bid.length == 0) return NO;
    pthread_mutex_lock(&sSLHostedLock);
    BOOL hit = [sSLHostedBundleIds containsObject:bid];
    pthread_mutex_unlock(&sSLHostedLock);
    return hit;
}

#pragma mark - v0.1.6 托管场景保护（v0.1.35 D4：多场景槽位）

/// v0.1.35 D4：双窗口需要同时保护两条 FBScene；从单场景升级为定长槽位列表（最多 4 条）。
#define SL_MAX_PROTECTED 4
static NSMutableArray *sSLProtectedScenes = nil;      // 强引用持有 scene 指针
static NSMutableArray *sSLProtectedSceneHandles = nil; // handle 或 NSNull
static NSMutableArray *sSLProtectedSceneIdents = nil;  // identifier 或 NSNull
static NSMutableArray *sSLProtectedVetoCounts = nil;   // NSNumber（每槽命中计数）
// v0.1.108：每槽的方向契约（NSNumber UIInterfaceOrientation）；默认竖屏 1
static NSMutableArray *sSLProtectedSceneOrientations = nil;
// v0.1.109：每槽是否已上膛（会话 Live 后才允许 FBScene 强制钩子改写 settings）
static NSMutableArray *sSLProtectedSceneLives = nil;
static volatile int sSLHostedForceBypass = 0;
static int sSLProtectedVetoLogs = 0;
static int sSLDeactivationHookLogs = 0;
static pthread_mutex_t sSLProtectLock = PTHREAD_MUTEX_INITIALIZER;

/// 只在方法返回类型确实是对象（编码以 '@' 开头）时才调用，避免把私有方法返回值误当对象持有。
static id SLObjectReturningValue(id obj, SEL sel) {
    if (!obj || !sel || ![obj respondsToSelector:sel]) return nil;
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m) return nil;
    const char *types = method_getTypeEncoding(m);
    if (!types || types[0] != '@') return nil;
    @try {
        id v = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
        return [v isKindOfClass:[NSObject class]] ? v : nil;
    } @catch (NSException *e) {
        return nil;
    }
}

static NSString *SLSceneBrief(id scene) {
    if (!scene) return @"nil";
    id v = SLObjectReturningValue(scene, NSSelectorFromString(@"identifier"));
    if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return (NSString *)v;
    return NSStringFromClass([scene class]);
}

/// 调用方必须已持锁。
static void SLEnsureProtectSlots(void) {
    if (sSLProtectedScenes) return;
    sSLProtectedScenes = [NSMutableArray array];
    sSLProtectedSceneHandles = [NSMutableArray array];
    sSLProtectedSceneIdents = [NSMutableArray array];
    sSLProtectedVetoCounts = [NSMutableArray array];
    sSLProtectedSceneOrientations = [NSMutableArray array];
    sSLProtectedSceneLives = [NSMutableArray array];
}

/// 调用方必须已持锁：看 object 是否命中第 idx 条槽位（指针 / handle / identifier 三级匹配）。
static BOOL SLProtectedSlotMatches(NSUInteger idx, id object) {
    if (!object || idx >= sSLProtectedScenes.count) return NO;
    id scene = sSLProtectedScenes[idx];
    if (object == scene) return YES;
    id handle = sSLProtectedSceneHandles[idx];
    if (handle == (id)[NSNull null]) handle = nil;
    if (handle && object == handle) return YES;
    @try {
        for (NSString *nm in @[ @"sceneIfExists", @"scene" ]) {
            SEL sel = NSSelectorFromString(nm);
            if (![object respondsToSelector:sel]) continue;
            id cand = SLObjectReturningValue(object, sel);
            if (cand && cand == scene) return YES;
        }
        id ident = sSLProtectedSceneIdents[idx];
        if (ident != (id)[NSNull null] && [(NSString *)ident length] > 0) {
            for (NSString *nm in @[ @"identifier", @"sceneIdentifier" ]) {
                SEL sel = NSSelectorFromString(nm);
                if (![object respondsToSelector:sel]) continue;
                id v = SLObjectReturningValue(object, sel);
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v isEqualToString:(NSString *)ident]) return YES;
            }
        }
    } @catch (NSException *e) {}
    return NO;
}

void SLProtectScene(id scene) {
    if (!scene) return;
    id handle = nil;
    id ident = nil;
    NSUInteger slot = 0;
    id evicted = nil;
    pthread_mutex_lock(&sSLProtectLock);
    SLEnsureProtectSlots();
    // 同一场景重复保护（看门狗兜底）时保留已记录值，不覆盖成 nil。
    NSUInteger idx = [sSLProtectedScenes indexOfObjectIdenticalTo:scene];
    if (idx != NSNotFound) {
        id h = sSLProtectedSceneHandles[idx];
        handle = (h == (id)[NSNull null]) ? nil : h;
    } else {
        for (NSString *nm in @[ @"sceneHandle", @"handle", @"_handle" ]) {
            handle = SLObjectReturningValue(scene, NSSelectorFromString(nm));
            if (handle) break;
        }
    }
    ident = SLObjectReturningValue(scene, NSSelectorFromString(@"identifier"));
    if (![ident isKindOfClass:[NSString class]]) ident = nil;
    if (idx != NSNotFound) {
        sSLProtectedSceneHandles[idx] = handle ?: (id)[NSNull null];
        sSLProtectedSceneIdents[idx] = ident ?: (id)[NSNull null];
        sSLProtectedVetoCounts[idx] = @0;
        if (idx < sSLProtectedSceneOrientations.count) {
            sSLProtectedSceneOrientations[idx] = sSLProtectedSceneOrientations[idx] ?: @(UIInterfaceOrientationPortrait);
        } else {
            [sSLProtectedSceneOrientations addObject:@(UIInterfaceOrientationPortrait)];
        }
        while (sSLProtectedSceneLives.count <= idx) [sSLProtectedSceneLives addObject:@NO];
        slot = idx;
    } else {
        if (sSLProtectedScenes.count >= SL_MAX_PROTECTED) {
            // v0.1.36（P0-8）：挤槽留痕，避免静默丢保护
            id oldScene = sSLProtectedScenes[0];
            [sSLProtectedScenes removeObjectAtIndex:0];
            [sSLProtectedSceneHandles removeObjectAtIndex:0];
            [sSLProtectedSceneIdents removeObjectAtIndex:0];
            [sSLProtectedVetoCounts removeObjectAtIndex:0];
            if (sSLProtectedSceneOrientations.count > 0) [sSLProtectedSceneOrientations removeObjectAtIndex:0];
            if (sSLProtectedSceneLives.count > 0) [sSLProtectedSceneLives removeObjectAtIndex:0];
            evicted = oldScene;
        }
        [sSLProtectedScenes addObject:scene];
        [sSLProtectedSceneHandles addObject:handle ?: (id)[NSNull null]];
        [sSLProtectedSceneIdents addObject:ident ?: (id)[NSNull null]];
        [sSLProtectedVetoCounts addObject:@0];
        // v0.1.108：新保护场景方向契约默认竖屏，会话切横屏时再改
        [sSLProtectedSceneOrientations addObject:@(UIInterfaceOrientationPortrait)];
        // v0.1.109：新保护场景先不上膛，等首次发布（Live）才允许强制钩子改写
        [sSLProtectedSceneLives addObject:@NO];
        slot = sSLProtectedScenes.count - 1;
    }
    pthread_mutex_unlock(&sSLProtectLock);
    if (evicted) SLLog(@"[keeper] 保护槽位已满（上限 %d）⇒ 挤出最老场景 %@", SL_MAX_PROTECTED, SLSceneBrief(evicted));
    SLLog(@"[keeper] 保护 scene=%@ handle=%@ 槽=%lu/%d", SLSceneBrief(scene),
          handle ? NSStringFromClass([handle class]) : @"无", (unsigned long)slot + 1, SL_MAX_PROTECTED);
}

void SLClearProtectedScene(id sceneOrNil) {
    NSMutableArray *cleared = nil;
    pthread_mutex_lock(&sSLProtectLock);
    SLEnsureProtectSlots();
    if (!sceneOrNil) {
        cleared = [sSLProtectedScenes mutableCopy];
        [sSLProtectedScenes removeAllObjects];
        [sSLProtectedSceneHandles removeAllObjects];
        [sSLProtectedSceneIdents removeAllObjects];
        [sSLProtectedVetoCounts removeAllObjects];
        [sSLProtectedSceneOrientations removeAllObjects];
        [sSLProtectedSceneLives removeAllObjects];
    } else {
        for (NSInteger i = (NSInteger)sSLProtectedScenes.count - 1; i >= 0; i--) {
            if (!SLProtectedSlotMatches((NSUInteger)i, sceneOrNil)) continue;
            if (!cleared) cleared = [NSMutableArray array];
            [cleared addObject:sSLProtectedScenes[i]];
            [sSLProtectedScenes removeObjectAtIndex:(NSUInteger)i];
            [sSLProtectedSceneHandles removeObjectAtIndex:(NSUInteger)i];
            [sSLProtectedSceneIdents removeObjectAtIndex:(NSUInteger)i];
            [sSLProtectedVetoCounts removeObjectAtIndex:(NSUInteger)i];
            if ((NSUInteger)i < sSLProtectedSceneOrientations.count) {
                [sSLProtectedSceneOrientations removeObjectAtIndex:(NSUInteger)i];
            }
            if ((NSUInteger)i < sSLProtectedSceneLives.count) {
                [sSLProtectedSceneLives removeObjectAtIndex:(NSUInteger)i];
            }
        }
    }
    pthread_mutex_unlock(&sSLProtectLock);
    for (id sc in cleared) SLLog(@"[keeper] 解除保护 scene=%@（剩 %lu）", SLSceneBrief(sc),
                               (unsigned long)sSLProtectedScenes.count);
}

/// v0.1.7：除了指针相等，也认「handle → 场景」与场景 identifier。
/// v0.1.35 D4：遍历全部槽位（双窗口两条 scene 都受保护）。
BOOL SLIsProtectedScene(id object) {
    if (!object) return NO;
    pthread_mutex_lock(&sSLProtectLock);
    SLEnsureProtectSlots();
    BOOL hit = NO;
    for (NSUInteger i = 0; i < sSLProtectedScenes.count; i++) {
        if (SLProtectedSlotMatches(i, object)) { hit = YES; break; }
    }
    pthread_mutex_unlock(&sSLProtectLock);
    return hit;
}

id SLProtectedScene(void) {
    pthread_mutex_lock(&sSLProtectLock);
    id scene = sSLProtectedScenes.count ? sSLProtectedScenes[0] : nil;
    pthread_mutex_unlock(&sSLProtectLock);
    return scene;
}

void SLPatchProtectedSceneSettings(id settings) {
    if (!settings) return;
    @try {
        SEL reasonsSel = NSSelectorFromString(@"setDeactivationReasons:");
        if ([settings respondsToSelector:reasonsSel]) {
            ((void (*)(id, SEL, unsigned long long))objc_msgSend)(settings, reasonsSel, 0);
        }
        if ([settings respondsToSelector:@selector(setForeground:)]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(settings, @selector(setForeground:), YES);
        }
        if ([settings respondsToSelector:@selector(setBackgrounded:)]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(settings, @selector(setBackgrounded:), NO);
        }
    } @catch (NSException *e) {}
}

#pragma mark - v0.1.108 托管 scene 方向契约与持续强制（对齐 FloatSplit 的 FBScene 钩子思路）

static BOOL SLContractOrientationValid(UIInterfaceOrientation o) {
    return o == UIInterfaceOrientationPortrait || o == UIInterfaceOrientationPortraitUpsideDown ||
           o == UIInterfaceOrientationLandscapeLeft || o == UIInterfaceOrientationLandscapeRight;
}

static NSInteger SLHostedDeviceOrientationForInterface(UIInterfaceOrientation o) {
    switch (o) {
        case UIInterfaceOrientationPortrait:            return 1;   // UIDeviceOrientationPortrait
        case UIInterfaceOrientationPortraitUpsideDown:  return 2;   // UIDeviceOrientationPortraitUpsideDown
        case UIInterfaceOrientationLandscapeLeft:       return 4;   // UIDeviceOrientationLandscapeRight
        case UIInterfaceOrientationLandscapeRight:      return 3;   // UIDeviceOrientationLandscapeLeft
        default:                                        return 1;
    }
}

/// 读取槽位里的方向契约（调用方不得持锁）。
BOOL SLProtectedSceneOrientationFor(id scene, UIInterfaceOrientation *outOrientation) {
    if (!scene) return NO;
    BOOL found = NO;
    NSInteger value = UIInterfaceOrientationPortrait;
    pthread_mutex_lock(&sSLProtectLock);
    SLEnsureProtectSlots();
    for (NSUInteger i = 0; i < sSLProtectedScenes.count; i++) {
        if (!SLProtectedSlotMatches(i, scene)) continue;
        found = YES;
        if (i < sSLProtectedSceneOrientations.count) value = [sSLProtectedSceneOrientations[i] integerValue];
        break;
    }
    pthread_mutex_unlock(&sSLProtectLock);
    if (!found) return NO;
    if (!SLContractOrientationValid((UIInterfaceOrientation)value)) value = UIInterfaceOrientationPortrait;
    if (outOrientation) *outOrientation = (UIInterfaceOrientation)value;
    return YES;
}

void SLSetProtectedSceneOrientation(id scene, UIInterfaceOrientation orientation) {
    if (!scene) return;
    if (!SLContractOrientationValid(orientation)) orientation = UIInterfaceOrientationPortrait;
    BOOL changed = NO;
    NSInteger old = orientation;
    pthread_mutex_lock(&sSLProtectLock);
    SLEnsureProtectSlots();
    for (NSUInteger i = 0; i < sSLProtectedScenes.count; i++) {
        if (!SLProtectedSlotMatches(i, scene)) continue;
        if (i >= sSLProtectedSceneOrientations.count) {
            while (sSLProtectedSceneOrientations.count <= i) [sSLProtectedSceneOrientations addObject:@(UIInterfaceOrientationPortrait)];
        }
        NSInteger prev = [sSLProtectedSceneOrientations[i] integerValue];
        if (prev != (NSInteger)orientation) {
            sSLProtectedSceneOrientations[i] = @(orientation);
            old = prev;
            changed = YES;
        }
        break;
    }
    pthread_mutex_unlock(&sSLProtectLock);
    if (changed) {
        SLLog(@"[keeper] 方向契约 %ld ⇒ %ld", (long)old, (long)orientation);
    }
}

/// v0.1.109：会话首次发布画面（Live）后给方向契约「上膛」；关窗/场景销毁随保护槽位一起清掉。
void SLSetProtectedSceneLive(id scene, BOOL live) {
    if (!scene) return;
    BOOL changed = NO;
    pthread_mutex_lock(&sSLProtectLock);
    SLEnsureProtectSlots();
    for (NSUInteger i = 0; i < sSLProtectedScenes.count; i++) {
        if (!SLProtectedSlotMatches(i, scene)) continue;
        while (sSLProtectedSceneLives.count <= i) [sSLProtectedSceneLives addObject:@NO];
        BOOL prev = [sSLProtectedSceneLives[i] boolValue];
        if (prev != live) {
            sSLProtectedSceneLives[i] = @(live);
            changed = YES;
        }
        break;
    }
    pthread_mutex_unlock(&sSLProtectLock);
    if (changed) SLLog(@"[keeper] 方向契约 %@ scene=%@", live ? @"上膛（Live，允许强制 settings）" : @"退膛", SLSceneBrief(scene));
}

BOOL SLProtectedSceneIsLive(id scene) {
    if (!scene) return NO;
    BOOL live = NO;
    pthread_mutex_lock(&sSLProtectLock);
    SLEnsureProtectSlots();
    for (NSUInteger i = 0; i < sSLProtectedScenes.count; i++) {
        if (!SLProtectedSlotMatches(i, scene)) continue;
        if (i < sSLProtectedSceneLives.count) live = [sSLProtectedSceneLives[i] boolValue];
        break;
    }
    pthread_mutex_unlock(&sSLProtectLock);
    return live;
}

/// v0.1.108：仿 FloatSplit 的 BypassEnter/Exit —— Slip 自己写 settings 时绕开强制钩子，避免自触发。
void SLHostedForceBypassPush(void) {
    __atomic_add_fetch(&sSLHostedForceBypass, 1, __ATOMIC_SEQ_CST);
}

void SLHostedForceBypassPop(void) {
    __atomic_sub_fetch(&sSLHostedForceBypass, 1, __ATOMIC_SEQ_CST);
}

BOOL SLHostedForceBypassed(void) {
    return __atomic_load_n(&sSLHostedForceBypass, __ATOMIC_SEQ_CST) > 0;
}

/// 竖屏规范画布（线程安全缓存）；hook 可能在非主线程被调到，避免在后台线程碰 UIScreen。
static CGSize sSLHostedCanvasCache = {0, 0};
static CGSize SLHostedCanonicalCanvasSize(void) {
    if ([NSThread isMainThread]) {
        CGSize c = SLSceneCanvasSize();
        if (c.width > 1.0 && c.height > 1.0) sSLHostedCanvasCache = c;
    }
    if (sSLHostedCanvasCache.width < 1.0 || sSLHostedCanvasCache.height < 1.0) return CGSizeMake(390.0, 844.0);
    return sSLHostedCanvasCache;
}

/// 系统界面方向（Slip 不转系统，正常恒为竖屏）；只缓存最近一次主线程读到的值供后台线程使用。
static volatile NSInteger sSLHostedSystemOrientationCache = UIInterfaceOrientationPortrait;
static UIInterfaceOrientation SLHostedSystemInterfaceOrientation(void) {
    if (![NSThread isMainThread]) return (UIInterfaceOrientation)sSLHostedSystemOrientationCache;
    UIInterfaceOrientation o = UIInterfaceOrientationPortrait;
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        UIWindow *key = nil;
        for (UIWindow *w in [app windows]) {
            if (w.isKeyWindow) { key = w; break; }
        }
        UIWindowScene *ws = key.windowScene;
        if (ws && [ws respondsToSelector:@selector(interfaceOrientation)]) {
            UIInterfaceOrientation wo = (UIInterfaceOrientation)ws.interfaceOrientation;
            if (SLContractOrientationValid(wo)) o = wo;
        }
    } @catch (NSException *e) {}
    sSLHostedSystemOrientationCache = (NSInteger)o;
    return o;
}

static BOOL SLHostedOrientationCategoriesMatch(UIInterfaceOrientation a, UIInterfaceOrientation b) {
    if (!SLContractOrientationValid(a) || !SLContractOrientationValid(b)) return YES;
    return UIInterfaceOrientationIsPortrait(a) == UIInterfaceOrientationIsPortrait(b);
}

/// v0.1.106 起的跨方向映射（PullOver-X POApplyCrossOrientationMapToSettings）：
/// 系统竖屏、托管 scene 横屏时必须带 interfaceOrientationMode=1 + BSCanonicalOrientationMapResolver，
/// 否则几何坐标空间和 interfaceOrientation 契约打架，App 退出全屏时旋转状态机卡住（一直「加载中」）。
static void SLApplyHostedOrientationMap(id settings, UIInterfaceOrientation hosted) {
    SEL setModeSel = NSSelectorFromString(@"setInterfaceOrientationMode:");
    SEL setResolverSel = NSSelectorFromString(@"setInterfaceOrientationMapResolver:");
    if (![settings respondsToSelector:setModeSel] || ![settings respondsToSelector:setResolverSel]) return;

    UIInterfaceOrientation system = SLHostedSystemInterfaceOrientation();
    BOOL cross = SLContractOrientationValid(system) && SLContractOrientationValid(hosted) &&
                 !SLHostedOrientationCategoriesMatch(system, hosted);
    static int slMapLogCount = 0;
    BOOL shouldLog = __atomic_load_n(&slMapLogCount, __ATOMIC_SEQ_CST) < 6;
    if (!cross) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(settings, setModeSel, 0);
        ((void (*)(id, SEL, id))objc_msgSend)(settings, setResolverSel, nil);
        if (shouldLog && __atomic_add_fetch(&slMapLogCount, 1, __ATOMIC_SEQ_CST) < 6) {
            SLLog(@"[keeper] 方向映射 同向 系统=%ld 托管=%ld ⇒ mode=0 resolver=nil", (long)system, (long)hosted);
        }
        return;
    }
    Class resolverClass = NSClassFromString(@"BSCanonicalOrientationMapResolver");
    SEL initSel = NSSelectorFromString(@"initWithTargetOrientation:currentOrientation:");
    if (!resolverClass || ![resolverClass instancesRespondToSelector:initSel]) {
        if (shouldLog && __atomic_add_fetch(&slMapLogCount, 1, __ATOMIC_SEQ_CST) < 6) {
            SLLog(@"[keeper] 方向映射 拿不到 BSCanonicalOrientationMapResolver（跨方向无法建立映射）");
        }
        return;
    }
    id resolver = ((id (*)(id, SEL, NSInteger, NSInteger))objc_msgSend)(
        [resolverClass alloc], initSel, (NSInteger)system, (NSInteger)hosted);
    if (!resolver) return;
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(settings, setModeSel, 1);
    ((void (*)(id, SEL, id))objc_msgSend)(settings, setResolverSel, resolver);
    if (shouldLog && __atomic_add_fetch(&slMapLogCount, 1, __ATOMIC_SEQ_CST) < 6) {
        SLLog(@"[keeper] 方向映射 跨方向 系统=%ld 托管=%ld ⇒ mode=1 resolver=%@",
              (long)system, (long)hosted, NSStringFromClass([resolver class]));
    }
}

void SLApplyHostedSettingsContract(id settings, UIInterfaceOrientation orientation) {
    if (!settings) return;
    @try {
        UIInterfaceOrientation want = SLContractOrientationValid(orientation) ? orientation : UIInterfaceOrientationPortrait;
        CGSize canvas = SLHostedCanonicalCanvasSize();
        SEL frameSel = NSSelectorFromString(@"setFrame:");
        if ([settings respondsToSelector:frameSel]) {
            ((void (*)(id, SEL, CGRect))objc_msgSend)(settings, frameSel,
                                                      CGRectMake(0, 0, canvas.width, canvas.height));
        }
        SEL devEventsSel = NSSelectorFromString(@"setDeviceOrientationEventsEnabled:");
        if ([settings respondsToSelector:devEventsSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(settings, devEventsSel, YES);
        }
        SEL ioSel = NSSelectorFromString(@"setInterfaceOrientation:");
        if ([settings respondsToSelector:ioSel]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(settings, ioSel, (NSInteger)want);
        }
        SEL devSel = NSSelectorFromString(@"setDeviceOrientation:");
        if ([settings respondsToSelector:devSel]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(settings, devSel, SLHostedDeviceOrientationForInterface(want));
        }
        if ([NSThread isMainThread]) {
            SEL dcSel = NSSelectorFromString(@"displayConfiguration");
            SEL setDcSel = NSSelectorFromString(@"setDisplayConfiguration:");
            if ([UIScreen.mainScreen respondsToSelector:dcSel] && [settings respondsToSelector:setDcSel]) {
                id dc = ((id (*)(id, SEL))objc_msgSend)(UIScreen.mainScreen, dcSel);
                if (dc) ((void (*)(id, SEL, id))objc_msgSend)(settings, setDcSel, dc);
            }
        }
        SLApplyHostedOrientationMap(settings, want);
        SLPatchProtectedSceneSettings(settings);
        static int slApplyLogCount = 0;
        if (__atomic_load_n(&slApplyLogCount, __ATOMIC_SEQ_CST) < 8) {
            int n = __atomic_add_fetch(&slApplyLogCount, 1, __ATOMIC_SEQ_CST);
            if (n <= 8) {
                SLLog(@"[keeper] 方向契约 强制 settings 方向=%ld frame=%.0fx%.0f 第%d次",
                      (long)want, canvas.width, canvas.height, n);
            }
        }
    } @catch (NSException *e) {}
}

void SLPatchHostedSceneSettings(id scene, id settings) {
    if (!settings) return;
    UIInterfaceOrientation want = UIInterfaceOrientationPortrait;
    if (scene && SLProtectedSceneOrientationFor(scene, &want)) {
        SLApplyHostedSettingsContract(settings, want);
        return;
    }
    SLPatchProtectedSceneSettings(settings);
}

id SLPatchHostedSceneSettingsCopy(id scene, id settings) {
    if (!scene || !settings || SLHostedForceBypassed()) return settings;
    // v0.1.109：冷启动/打开浮窗阶段（尚未 Live）完全不碰 scene settings，
    // 避免强制 rewrite 干扰 SpringBoard 建 scene / 激活（v0.1.108 打开浮窗秒关的根因）。
    if (!SLProtectedSceneIsLive(scene)) return settings;
    UIInterfaceOrientation want = UIInterfaceOrientationPortrait;
    if (!SLProtectedSceneOrientationFor(scene, &want)) return settings;
    id mutable = settings;
    if ([settings respondsToSelector:@selector(mutableCopy)]) {
        id copy = [settings mutableCopy];
        if (copy) mutable = copy;
    }
    SLApplyHostedSettingsContract(mutable, want);
    return mutable;
}

void SLLogProtectedHit(unsigned long long reasons) {
    pthread_mutex_lock(&sSLProtectLock);
    int n = sSLProtectedVetoLogs++;
    pthread_mutex_unlock(&sSLProtectLock);
    if (n < 3) {
        if (reasons != 0) SLLog(@"[keeper] 拦截降级 reasons=%llu ⇒ 0", reasons);
        else SLLog(@"[keeper] 命中受保护 reasons=0 ⇒ 0");
    }
}

void SLLogDeactivationHookEntry(id scene, BOOL isProtected, unsigned long long reasons) {
    pthread_mutex_lock(&sSLProtectLock);
    int n = sSLDeactivationHookLogs++;
    pthread_mutex_unlock(&sSLProtectLock);
    if (n >= 2) return;
    SLLog(@"[keeper] 降级钩子进入 scene=%@ 受保护=%d reasons=%llu",
          scene ? NSStringFromClass([scene class]) : @"nil", isProtected ? 1 : 0, reasons);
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

/// v0.1.70：当前前台 App bundleID（与 flyme FLMFrontmostApplicationIdentifier 同路）。
NSString *SLFrontmostAppBundleId(void) {
    Class wsCls = NSClassFromString(@"SBMainWorkspace");
    id ws = (wsCls && [wsCls respondsToSelector:@selector(sharedInstance)])
        ? ((id (*)(id, SEL))objc_msgSend)(wsCls, @selector(sharedInstance)) : nil;
    SEL fmSel = NSSelectorFromString(@"frontmostApplication");
    if (ws && [ws respondsToSelector:fmSel]) {
        NSString *bid = SLFrontBundleId(((id (*)(id, SEL))objc_msgSend)(ws, fmSel));
        if (bid.length > 0) return bid;
    }
    UIApplication *sb = [UIApplication sharedApplication];
    SEL accSel = NSSelectorFromString(@"_accessibilityFrontMostApplication");
    if ([sb respondsToSelector:accSel]) {
        NSString *bid = SLFrontBundleId(((id (*)(id, SEL))objc_msgSend)(sb, accSel));
        if (bid.length > 0) return bid;
    }
    return nil;
}

/// v0.1.72：SpringBoard 当前显示布局状态。
/// 🔴 v0.1.71 真机日志 布局 恒为 <nil>：SBMainWorkspace 没有 currentLayoutState，
///    SBSceneManager.mainDisplaySceneManager 也不是正确入口（gracesplit 的 gsSceneManager() 解码后
///    是 [SBSceneManagerCoordinator mainDisplaySceneManager]）⇒ 改为 coordinator 优先，其余兜底。
static int sSLDisplayLayoutSource = 0;   // 1=coord 2=sceneManager 3=workspace

static id SLDisplayLayoutState(void) {
    sSLDisplayLayoutSource = 0;
    SEL clsSel = @selector(mainDisplaySceneManager);
    // 1) 与 gracesplit gsForegroundWebClipId 同路：SBSceneManagerCoordinator.mainDisplaySceneManager
    Class coord = NSClassFromString(@"SBSceneManagerCoordinator");
    if (coord && [coord respondsToSelector:clsSel]) {
        id sm = ((id (*)(id, SEL))objc_msgSend)(coord, clsSel);
        for (NSString *nm in @[ @"currentLayoutState", @"_currentLayoutState" ]) {
            SEL sel = NSSelectorFromString(nm);
            if (sm && [sm respondsToSelector:sel]) {
                id st = ((id (*)(id, SEL))objc_msgSend)(sm, sel);
                if (st) { sSLDisplayLayoutSource = 1; return st; }
            }
        }
    }
    // 2) 兜底 SBSceneManager.mainDisplaySceneManager
    Class smCls = NSClassFromString(@"SBSceneManager");
    if (smCls && [smCls respondsToSelector:clsSel]) {
        id sm = ((id (*)(id, SEL))objc_msgSend)(smCls, clsSel);
        for (NSString *nm in @[ @"currentLayoutState", @"_currentLayoutState" ]) {
            SEL sel = NSSelectorFromString(nm);
            if (sm && [sm respondsToSelector:sel]) {
                id st = ((id (*)(id, SEL))objc_msgSend)(sm, sel);
                if (st) { sSLDisplayLayoutSource = 2; return st; }
            }
        }
    }
    // 3) 兜底 SBMainWorkspace.currentLayoutState
    Class wsCls = NSClassFromString(@"SBMainWorkspace");
    id ws = (wsCls && [wsCls respondsToSelector:@selector(sharedInstance)])
        ? ((id (*)(id, SEL))objc_msgSend)(wsCls, @selector(sharedInstance)) : nil;
    for (NSString *nm in @[ @"currentLayoutState", @"_currentLayoutState" ]) {
        SEL sel = NSSelectorFromString(nm);
        if (ws && [ws respondsToSelector:sel]) {
            id st = ((id (*)(id, SEL))objc_msgSend)(ws, sel);
            if (st) { sSLDisplayLayoutSource = 3; return st; }
        }
    }
    return nil;
}

static NSArray<NSString *> *SLDisplayLayoutElementIdentifiers(void) {
    id st = SLDisplayLayoutState();
    if (!st) return nil;
    id elements = nil;
    SEL es = NSSelectorFromString(@"elements");
    if ([st respondsToSelector:es]) elements = ((id (*)(id, SEL))objc_msgSend)(st, es);
    else if ([st respondsToSelector:@selector(valueForKey:)]) {
        @try { elements = [st valueForKey:@"elements"]; } @catch (NSException *e) { elements = nil; }
    }
    if ([elements isKindOfClass:[NSSet class]]) elements = [(NSSet *)elements allObjects];
    SEL allSel = @selector(allObjects);
    if (![elements isKindOfClass:[NSArray class]] && elements && [elements respondsToSelector:allSel]) {
        elements = ((id (*)(id, SEL))objc_msgSend)(elements, allSel);
    }
    if (![elements isKindOfClass:[NSArray class]]) {
        // 兜底：某些版本 elements 不是集合，直接拿布局对象 description 做文本匹配
        NSString *desc = nil;
        @try { desc = [st description]; } @catch (NSException *e) { desc = nil; }
        return desc.length > 0 ? @[ desc ] : @[];
    }
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (id el in (NSArray *)elements) {
        id uid = nil;
        SEL uSel = NSSelectorFromString(@"uniqueIdentifier");
        if ([el respondsToSelector:uSel]) uid = ((id (*)(id, SEL))objc_msgSend)(el, uSel);
        if (![uid isKindOfClass:[NSString class]]) {
            @try { uid = [el valueForKey:@"uniqueIdentifier"]; } @catch (NSException *e) { uid = nil; }
        }
        if (!([uid isKindOfClass:[NSString class]] && [(NSString *)uid length] > 0)) {
            // v0.1.72：缺 uniqueIdentifier 时退回元素 description（gracesplit 同款文本匹配）
            @try { uid = [el description]; } @catch (NSException *e) { uid = nil; }
        }
        if ([uid isKindOfClass:[NSString class]] && [(NSString *)uid length] > 0) [out addObject:(NSString *)uid];
    }
    return out;
}

BOOL SLFrontLayoutHasBundleId(NSString *bundleId) {
    if (bundleId.length == 0) return NO;
    NSArray<NSString *> *ids = SLDisplayLayoutElementIdentifiers();
    if (!ids) return NO;
    NSString *prefix = [NSString stringWithFormat:@"sceneID:%@-", bundleId];
    NSString *exact = [NSString stringWithFormat:@"sceneID:%@", bundleId];
    for (NSString *ident in ids) {
        if ([ident isEqualToString:exact] || [ident hasPrefix:prefix] ||
            [ident isEqualToString:bundleId] || [ident containsString:bundleId]) return YES;
    }
    return NO;
}

/// v0.1.73：日志摘要只留单行可读文本（布局对象 description 常带多行 ivar dump，直接截 48 字会把换行带进日志）。
static NSString *SLDisplayLayoutShortText(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return @"";
    NSRange nl = [s rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]];
    NSString *t = (nl.location != NSNotFound) ? [s substringToIndex:nl.location] : s;
    t = [t stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
    NSRange dbl = [t rangeOfString:@"  "];
    NSInteger guard = 0;
    while (dbl.location != NSNotFound && guard++ < 16) {
        t = [t stringByReplacingOccurrencesOfString:@"  " withString:@" "];
        dbl = [t rangeOfString:@"  "];
    }
    t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    // description 形如 "<SBDisplayLayoutState: 0x…; elements: …> { … }" ⇒ 去掉类名与地址前的噪声
    if ([t hasPrefix:@"<"]) {
        NSRange c = [t rangeOfString:@": "];
        if (c.location != NSNotFound && c.location + 2 < t.length) t = [t substringFromIndex:c.location + 2];
    }
    NSRange brace = [t rangeOfString:@"{"];
    if (brace.location != NSNotFound && brace.location > 0) t = [t substringToIndex:brace.location];
    if ([t hasSuffix:@">"]) t = [t substringToIndex:t.length - 1];
    t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length > 48) t = [t substringToIndex:48];
    return t;
}

NSString *SLFrontLayoutSummary(void) {
    NSArray<NSString *> *ids = SLDisplayLayoutElementIdentifiers();
    if (!ids) return nil;
    NSString *src = sSLDisplayLayoutSource == 1 ? @"coord" : (sSLDisplayLayoutSource == 2 ? @"sm"
                  : (sSLDisplayLayoutSource == 3 ? @"ws" : @"?"));
    if (ids.count == 0) return [src stringByAppendingString:@":<空>"];
    NSMutableArray<NSString *> *brief = [NSMutableArray array];
    for (NSString *ident in ids) {
        BOOL descLike = ([ident rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].location != NSNotFound ||
                         [ident hasPrefix:@"<"] || ident.length > 80);
        NSString *s = descLike ? SLDisplayLayoutShortText(ident) : ident;
        if (!descLike) {
            NSRange colon = [s rangeOfString:@":"];
            if (colon.location != NSNotFound && colon.location + 1 < s.length) s = [s substringFromIndex:colon.location + 1];
            s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        }
        if (s.length > 48) s = [s substringToIndex:48];
        [brief addObject:s];
    }
    return [src stringByAppendingFormat:@":%@", [brief componentsJoinedByString:@"|"]];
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
                if (!SLIsHostedBundleId(fb)) return YES;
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
