#import "SLConfig.h"
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdarg.h>
#import <stdio.h>
#import <unistd.h>
#import <sys/time.h>
#import <time.h>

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

    // v0.1.186：时间戳用 gettimeofday 手拼 HH:mm:ss.SSS —— 之前 NSDateFormatter 在锁外懒初始化，
    // 多线程并发首次调用会各建一个（NSDateFormatter 非线程安全），偶发崩溃/时间戳乱。这里无共享可变状态。
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tmv;
    localtime_r(&tv.tv_sec, &tmv);
    char tsbuf[16];
    snprintf(tsbuf, sizeof(tsbuf), "%02d:%02d:%02d.%03d",
             tmv.tm_hour, tmv.tm_min, tmv.tm_sec, (int)(tv.tv_usec / 1000));
    NSString *line = [NSString stringWithFormat:@"[%s] %@\n", tsbuf, msg];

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

/// v0.1.126：上次悬挂位置（纯文本 com.yxh41.slip.lastDock：dockedRight/dockedLeft/dockedTopRight/dockedTopLeft）
void SLRememberDockState(NSString *stateKey) {
    if (stateKey.length == 0) return;
    NSError *err = nil;
    [stateKey writeToFile:SLPrefsFile("com.yxh41.slip.lastDock")
               atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (err) SLLog(@"[config] 记住悬挂位置失败 %@: %@", stateKey, err.localizedDescription);
}

NSString *SLLastDockState(void) {
    NSString *raw = [NSString stringWithContentsOfFile:SLPrefsFile("com.yxh41.slip.lastDock")
                                              encoding:NSUTF8StringEncoding error:nil];
    return [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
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
    NSUInteger noIcon = 0;
    for (id proxy in apps) {
        @try {
            SEL bidSel = @selector(bundleIdentifier);
            if (![proxy respondsToSelector:bidSel]) continue;
            NSString *bid = ((id (*)(id, SEL))objc_msgSend)(proxy, bidSel);
            if (![bid isKindOfClass:[NSString class]] || !SLValidBundleId(bid) || [seen containsObject:bid]) continue;
            BOOL isSystem = NO;
            SEL typeSel = @selector(applicationType);
            if ([proxy respondsToSelector:typeSel]) {
                NSString *type = ((id (*)(id, SEL))objc_msgSend)(proxy, typeSel);
                // v0.1.197：含 User（用户 App）+ System（设置/天气/相机等系统桌面 App）——
                // 「更多」选择器此前只列 User ⇒ 系统 App 全缺；仍排除 Hidden/Internal/Placeholder 等隐形组件
                if ([type isKindOfClass:[NSString class]]) {
                    if ([type isEqualToString:@"System"]) isSystem = YES;
                    else if (![type isEqualToString:@"User"]) continue;
                }
            }
            [seen addObject:bid];
            // v0.1.198：系统 App 里没有图标的（隐形系统组件/占位项）不显示
            if (isSystem && !SLAppIconForBundleId(bid)) {
                noIcon++;
                continue;
            }
            SEL nameSel = @selector(localizedName);
            NSString *name = ([proxy respondsToSelector:nameSel])
                ? ((id (*)(id, SEL))objc_msgSend)(proxy, nameSel) : nil;
            if (![name isKindOfClass:[NSString class]] || name.length == 0) name = bid;
            [out addObject:@{ @"bid": bid, @"name": name }];
        } @catch (NSException *e) {}
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    SLLog(@"[config] 已安装 App 列表 count=%lu（含 User+System，滤掉无图标 %lu）",
          (unsigned long)out.count, (unsigned long)noIcon);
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

/// v0.1.130：最近打开（最多 8 条，最新的在前）；弹窗「最近」分段用。
void SLRememberRecentApp(NSString *bundleId) {
    if (!SLValidBundleId(bundleId)) return;
    NSMutableArray *list = [SLRecentApps() mutableCopy];
    [list removeObject:bundleId];
    [list insertObject:bundleId atIndex:0];
    while (list.count > 8) [list removeLastObject];
    NSError *err = nil;
    [[list componentsJoinedByString:@"\n"] writeToFile:SLPrefsFile("com.yxh41.slip.recent")
                                          atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (err) SLLog(@"[config] 最近列表写入失败: %@", err.localizedDescription);
}

NSArray<NSString *> *SLRecentApps(void) {
    NSString *raw = [NSString stringWithContentsOfFile:SLPrefsFile("com.yxh41.slip.recent")
                                             encoding:NSUTF8StringEncoding error:nil];
    if (raw.length == 0) return @[];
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

/// v0.1.130：真实 App 图标（原在 SLFanMenu.m 的静态函数，提到公共层给弹窗网格复用）。
/// 私有 API 两参数重载兜底，按 bundleID 缓存；取不到返回 nil（调用方画占位方块）。
UIImage *SLAppIconForBundleId(NSString *bundleId) {
    if (bundleId.length == 0) return nil;
    static NSMutableDictionary<NSString *, UIImage *> *sIconCache;
    static NSMutableSet<NSString *> *sIconMiss;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sIconCache = [NSMutableDictionary dictionary];
        sIconMiss = [NSMutableSet set];
    });
    UIImage *cached = sIconCache[bundleId];
    if (cached) return cached;
    if ([sIconMiss containsObject:bundleId]) return nil;   // v0.1.198：无图标负缓存（不再重复打图标服务）
    UIImage *img = nil;
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:sel]) {
        img = ((id (*)(id, SEL, id, int, CGFloat))objc_msgSend)([UIImage class], sel, bundleId, 3, 0.0);
    }
    if (![img isKindOfClass:[UIImage class]]) {
        SEL sel2 = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:");
        if ([UIImage respondsToSelector:sel2]) {
            img = ((id (*)(id, SEL, id, int))objc_msgSend)([UIImage class], sel2, bundleId, 3);
        }
    }
    if (![img isKindOfClass:[UIImage class]]) img = nil;
    if (img) sIconCache[bundleId] = img;
    else [sIconMiss addObject:bundleId];
    return img;
}

/// v0.1.133：设置页行图标（28×28 圆角方块浅底 + 居中 SF Symbol）。
/// 不用缓存：每次 reload 至多十几张 28pt 小图，微秒级；换来的是深浅色切换后颜色立刻正确。
UIImage *SLSettingsGlyph(NSString *symbolName, UIColor *tint) {
    const CGFloat side = 28.0;
    UIColor *t = tint ?: [UIColor systemGrayColor];
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold];
    UIImage *sym = (symbolName.length > 0) ? [UIImage systemImageNamed:symbolName withConfiguration:cfg] : nil;
    if (sym) sym = [sym imageWithTintColor:t renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *ren = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt];
    return [ren imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        (void)ctx;
        UIBezierPath *box = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0, 0.0, side, side) cornerRadius:8.0];
        [[t colorWithAlphaComponent:0.16] setFill];
        [box fill];
        if (sym) {
            CGSize s = sym.size;
            [sym drawInRect:CGRectMake((side - s.width) / 2.0, (side - s.height) / 2.0, s.width, s.height)];
        } else {
            UIBezierPath *dot = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(side * 0.34, side * 0.34,
                                                                                 side * 0.32, side * 0.32)];
            [t setFill];
            [dot fill];
        }
    }];
}

/// v0.1.133：设置页「应用行」图标（App 原图 ⭢ 28×28；取不到回退符号方块）
UIImage *SLAppRowIcon(NSString *bundleId, NSString *fallbackSymbol, UIColor *tint) {
    UIImage *icon = SLAppIconForBundleId(bundleId);
    if (!icon) return SLSettingsGlyph(fallbackSymbol, tint);
    const CGFloat side = 28.0;
    UIGraphicsImageRenderer *ren = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
    return [ren imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        (void)ctx;
        [icon drawInRect:CGRectMake(0.0, 0.0, side, side)];
    }];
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

// v0.1.186：设置读缓存 —— 之前每次 SLReadSettings() 都 fopen 读整文件再逐行拆，
// 扇形菜单 drawRect 每帧 25~30 次、60fps 每秒 1500+ 次读盘。现在首次读入后驻留内存，
// 写盘/重置时失效（所有写入都走 SLSetSettingString / SLResetSettings，进程内没有外部写者）。
static pthread_mutex_t sSettingsLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary<NSString *, NSString *> *sSettingsCache = nil;

/// 设置文件：纯文本 key=value，每行一项；缺省由各读取点的 fallback 决定。
/// v0.1.195（N3）：返回类型收窄为 NSDictionary —— 只读契约。缓存字典本身**绝不原地改**
///（写入方 mutableCopy 出副本改完再整体换入 + 失效），读者持旧指针看到的是一致快照；
/// 编译器层面堵住未来调用方直接改返回字典引入竞态。不返回逐次 copy：读路径（drawRect
/// 每帧 25~30 次）保持 v0.1.186 的零分配收益。
static NSDictionary<NSString *, NSString *> *SLReadSettings(void) {
    pthread_mutex_lock(&sSettingsLock);
    if (sSettingsCache) {
        NSDictionary<NSString *, NSString *> *cached = sSettingsCache;
        pthread_mutex_unlock(&sSettingsLock);
        return cached;   // 缓存命中：零文件 IO
    }
    NSMutableDictionary<NSString *, NSString *> *out = [NSMutableDictionary dictionary];
    NSError *err = nil;
    NSString *raw = [NSString stringWithContentsOfFile:SLPrefsFile("com.yxh41.slip.settings")
                                             encoding:NSUTF8StringEncoding error:&err];
    if (!err && raw.length > 0) {
        NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
        for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
            NSRange eq = [line rangeOfString:@"="];
            if (eq.location == NSNotFound) continue;
            NSString *k = [[line substringToIndex:eq.location] stringByTrimmingCharactersInSet:ws];
            NSString *v = [[line substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:ws];
            if (k.length > 0 && v.length > 0) out[k] = v;
        }
    }
    sSettingsCache = out;
    pthread_mutex_unlock(&sSettingsLock);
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
    // v0.1.186：写盘后失效缓存，下次读按新内容重载
    pthread_mutex_lock(&sSettingsLock);
    sSettingsCache = nil;
    pthread_mutex_unlock(&sSettingsLock);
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
    // v0.1.186：mutableCopy，避免直接在共享缓存字典上原地改（多线程读到脏值）
    NSMutableDictionary *dict = [SLReadSettings() mutableCopy];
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
    // v0.1.186：重置后失效缓存
    pthread_mutex_lock(&sSettingsLock);
    sSettingsCache = nil;
    pthread_mutex_unlock(&sSettingsLock);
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

#pragma mark - v0.1.179：系统「自动启动画中画」临时抑制（移植回 v0.1.103）

BOOL SLSuppressAutoPiPEnabled(void) {
    return SLSettingBool(@"suppressAutoPiP", YES);
}

void SLSetSuppressAutoPiPEnabled(BOOL enabled) {
    SLSetSettingBool(@"suppressAutoPiP", enabled);
}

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
        SLLog(@"[config] 临时抑制系统自动画中画 SBAllowAutoPIP=0 原值=%d 同步=%d 键存在=%d",
              sSlAutoPIPOriginal, (int)ok, sSlAutoPIPKeyExisted);
    } else if (sSlAutoPIPSuppressed) {
        sSlAutoPIPSuppressed = NO;
        if (sSlAutoPIPKeyExisted) {
            CFPreferencesSetAppValue(key, sSlAutoPIPOriginal ? kCFBooleanTrue : kCFBooleanFalse, domain);
        } else {
            CFPreferencesSetAppValue(key, NULL, domain);
        }
        Boolean ok = CFPreferencesAppSynchronize(domain);
        SLLog(@"[config] 恢复系统自动画中画 SBAllowAutoPIP=%d 同步=%d",
              sSlAutoPIPOriginal, (int)ok);
    }
}

static void SLSlScheduleAutoPIPRestoreAfter(NSTimeInterval delay) {
    if (!sSlAutoPIPSuppressed) return;
    NSUInteger seq = ++sSlAutoPIPRestoreSeq;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (seq == sSlAutoPIPRestoreSeq) SLSlSetAutoPIPSuppressed(NO);
    });
}

void SLSlScheduleAutoPIPRestore(void) {
    SLSlScheduleAutoPIPRestoreAfter(1.5);
}

void SLSlSuppressAutoPiPForDismiss(void) {
    SLSlSetAutoPIPSuppressed(YES);
    SLSlScheduleAutoPIPRestoreAfter(2.5);
}

/// v0.1.137：每 App 记住手动画面旋转（每行 `bundleID=值`，值 1 / -1；0 = 不记，删掉该行）
static NSString *SLCanvasRotationPath(void) {
    return SLPrefsFile("com.yxh41.slip.canvasRotation");
}

NSInteger SLRememberedCanvasRotation(NSString *bundleId) {
    if (!SLValidBundleId(bundleId)) return 0;
    NSString *raw = [NSString stringWithContentsOfFile:SLCanvasRotationPath()
                                              encoding:NSUTF8StringEncoding error:nil];
    if (raw.length == 0) return 0;
    for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        if (![[line substringToIndex:eq.location] isEqualToString:bundleId]) continue;
        NSInteger v = [[line substringFromIndex:eq.location + 1] integerValue];
        return (v > 0) ? 1 : ((v < 0) ? -1 : 0);
    }
    return 0;
}

void SLRememberCanvasRotation(NSString *bundleId, NSInteger mode) {
    if (!SLValidBundleId(bundleId)) return;
    NSString *path = SLCanvasRotationPath();
    NSString *raw = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if (line.length == 0) continue;
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location != NSNotFound && [[line substringToIndex:eq.location] isEqualToString:bundleId]) continue;
        [lines addObject:line];
    }
    NSInteger v = (mode > 0) ? 1 : ((mode < 0) ? -1 : 0);
    if (v != 0) [lines addObject:[NSString stringWithFormat:@"%@=%ld", bundleId, (long)v]];
    NSString *content = lines.count ? [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] : @"";
    NSError *err = nil;
    [content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err];
    SLLog(@"[config] 记住画面旋转 %@ ⇒ %ld%@", bundleId, (long)v,
          err ? [@" 写失败: " stringByAppendingString:err.localizedDescription] : @"");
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
static int sSLProtectedVetoLogs = 0;
static int sSLDeactivationHookLogs = 0;
static pthread_mutex_t sSLProtectLock;
/// v0.1.186：保护锁改成递归锁 —— 锁内会调用 scene 的 respondsToSelector:/sceneIfExists/scene/identifier
/// 等外部方法，任何一条路若回调进 SLIsProtectedScene / SLProtectScene（同线程），非递归锁直接死锁
/// （SpringBoard 卡死）。构造函数在 dylib 加载时先于一切业务代码跑，把锁初始化为递归型。
__attribute__((constructor))
static void SLProtectLockCtor(void) {
    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&sSLProtectLock, &attr);
    pthread_mutexattr_destroy(&attr);
}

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
        slot = idx;
    } else {
        if (sSLProtectedScenes.count >= SL_MAX_PROTECTED) {
            // v0.1.36（P0-8）：挤槽留痕，避免静默丢保护
            id oldScene = sSLProtectedScenes[0];
            [sSLProtectedScenes removeObjectAtIndex:0];
            [sSLProtectedSceneHandles removeObjectAtIndex:0];
            [sSLProtectedSceneIdents removeObjectAtIndex:0];
            [sSLProtectedVetoCounts removeObjectAtIndex:0];
            evicted = oldScene;
        }
        [sSLProtectedScenes addObject:scene];
        [sSLProtectedSceneHandles addObject:handle ?: (id)[NSNull null]];
        [sSLProtectedSceneIdents addObject:ident ?: (id)[NSNull null]];
        [sSLProtectedVetoCounts addObject:@0];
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
    } else {
        for (NSInteger i = (NSInteger)sSLProtectedScenes.count - 1; i >= 0; i--) {
            if (!SLProtectedSlotMatches((NSUInteger)i, sceneOrNil)) continue;
            if (!cleared) cleared = [NSMutableArray array];
            [cleared addObject:sSLProtectedScenes[i]];
            [sSLProtectedScenes removeObjectAtIndex:(NSUInteger)i];
            [sSLProtectedSceneHandles removeObjectAtIndex:(NSUInteger)i];
            [sSLProtectedSceneIdents removeObjectAtIndex:(NSUInteger)i];
            [sSLProtectedVetoCounts removeObjectAtIndex:(NSUInteger)i];
        }
    }
    NSUInteger remaining = sSLProtectedScenes.count;   // v0.1.186：先取值再解锁，解锁后不再读共享数组
    pthread_mutex_unlock(&sSLProtectLock);
    for (id sc in cleared) SLLog(@"[keeper] 解除保护 scene=%@（剩 %lu）", SLSceneBrief(sc),
                               (unsigned long)remaining);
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

/// v0.1.118~122：常驻触觉反馈器（参照 GraceSplit 05 gsHaptic / PullOver-X POQuickSwitchSelectionFeedback）
/// v0.1.122：底角手势达标触发的 Medium 震动已整块移除，只保留扇形滑选 App/更多的 Light 轻震。
static UIImpactFeedbackGenerator *sSLSelectionImpact = nil;

static void SLSlEnsureFeedbackGenerators(void) {
    if (!sSLSelectionImpact) {
        // v0.1.120：UISelectionFeedbackGenerator 在 SpringBoard 进程内 selectionChanged 会抛异常（日志 0 次证实），
        // 改用已验证可用的 UIImpactFeedbackGenerator（Light，手感更轻）。
        sSLSelectionImpact = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    }
}

/// v0.1.126：点按把手触发悬挂的触觉反馈 —— 常驻 UIImpactFeedbackGenerator
/// v0.1.128：Medium ⇒ Light + 0.55 力度（轻、柔和，不抢戏）
static UIImpactFeedbackGenerator *sSLDockTapImpact = nil;

void SLSlDockTapFeedback(void) {
    static NSUInteger sCount = 0;
    @try {
        if (!sSLDockTapImpact) {
            sSLDockTapImpact = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        }
        [sSLDockTapImpact prepare];
        SEL intSel = NSSelectorFromString(@"impactOccurredWithIntensity:");
        if ([sSLDockTapImpact respondsToSelector:intSel]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(sSLDockTapImpact, intSel, 0.55);
        } else {
            [sSLDockTapImpact impactOccurred];
        }
        if (sCount < 12) {
            sCount++;
            SLLog(@"[dock] 点按悬挂震动");
        }
    } @catch (NSException *e) {
        if (sCount < 3) {
            sCount++;
            SLLog(@"[dock] 点按悬挂震动异常: %@", e.reason);
        }
    }
}

/// 扇形菜单手指滑选到某个 App 槽位时震动
void SLSlSelectionFeedback(void) {
    static NSUInteger sCount = 0;
    @try {
        SLSlEnsureFeedbackGenerators();
        [sSLSelectionImpact impactOccurred];
        [sSLSelectionImpact prepare];
        if (sCount < 12) {
            sCount++;
            SLLog(@"[arc] 滑选震动");
        }
    } @catch (NSException *e) {
        if (sCount < 3) {
            sCount++;
            SLLog(@"[arc] 滑选震动异常: %@", e.reason);
        }
    }
}


#pragma mark - v0.1.122 真横屏逻辑画布

/// 真横屏探测（FBInterfaceOrientationService.interfaceOrientation），30ms 缓存。
NSInteger SLDisplayRotationMode(void) {
    static CFAbsoluteTime sCachedAt = 0.0;
    static NSInteger sCachedMode = 0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (sCachedAt != 0.0 && now - sCachedAt < 0.03) return sCachedMode;
    NSInteger mode = 0;
    @try {
        Class cls = NSClassFromString(@"FBInterfaceOrientationService");
        id svc = nil;
        if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
            svc = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        }
        SEL sel = NSSelectorFromString(@"interfaceOrientation");
        if (svc && [svc respondsToSelector:sel]) {
            long o = ((long (*)(id, SEL))objc_msgSend)(svc, sel);
            if (o == 3 || o == 4) mode = o;
        }
    } @catch (NSException *e) {
        mode = 0;
    }
    if (mode == 0) {
        // 兜底：前台 UIWindowScene 的界面方向
        @try {
            for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                if (![sc isKindOfClass:[UIWindowScene class]]) continue;
                UIInterfaceOrientation o = ((UIWindowScene *)sc).interfaceOrientation;
                if (UIInterfaceOrientationIsLandscape(o)) {
                    mode = (o == UIInterfaceOrientationLandscapeLeft) ? 3 : 4;
                    break;
                }
            }
        } @catch (NSException *e2) {}
    }
    // 若本进程场景本身已经按横屏尺寸布局（例如桌面允许旋转的机型），窗口坐标系已是横屏，
    // 不需要也不应该再旋转画布 ⇒ 退回 0（此时 SLDisplayLogicalSize 直接返回当前宽屏尺寸）。
    if (mode != 0) {
        @try {
            for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                if (![sc isKindOfClass:[UIWindowScene class]]) continue;
                CGSize cs = ((UIWindowScene *)sc).coordinateSpace.bounds.size;
                if (cs.width > cs.height + 1.0 && cs.height > 10.0) { mode = 0; break; }
            }
        } @catch (NSException *e3) {}
    }
    sCachedAt = now;
    sCachedMode = mode;
    return mode;
}

CGSize SLDisplayPortraitSize(void) {
    CGSize sz = CGSizeZero;
    @try {
        UIWindowScene *fallback = nil;
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if (![sc isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)sc;
            if (!fallback) fallback = ws;
            if (ws.activationState == UISceneActivationStateForegroundActive) { fallback = ws; break; }
        }
        if (fallback) sz = fallback.coordinateSpace.bounds.size;
    } @catch (NSException *e) {}
    if (sz.width < 10.0 || sz.height < 10.0) {
        CGRect sb = [UIScreen mainScreen].bounds;
        sz = sb.size;
    }
    // 恒返回「竖屏（高>宽）」尺寸，不随系统旋转变化
    return CGSizeMake(MIN(sz.width, sz.height), MAX(sz.width, sz.height));
}

CGSize SLDisplayLogicalSize(void) {
    CGSize p = SLDisplayPortraitSize();
    if (SLDisplayRotationMode() != 0) return CGSizeMake(p.height, p.width);
    // 真横屏但场景本身已按横屏布局时：逻辑屏 = 当前场景宽屏尺寸
    @try {
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if (![sc isKindOfClass:[UIWindowScene class]]) continue;
            CGSize cs = ((UIWindowScene *)sc).coordinateSpace.bounds.size;
            if (cs.width > cs.height + 1.0 && cs.height > 10.0) return cs;
        }
    } @catch (NSException *e) {}
    return p;
}

CGPoint SLDisplayLogicalPointFromWindowPoint(CGPoint p) {
    NSInteger mode = SLDisplayRotationMode();
    if (mode == 0) return p;
    CGSize w = SLDisplayPortraitSize();
    if (mode == 3) return CGPointMake(p.y, w.width - p.x);
    if (mode == 4) return CGPointMake(w.height - p.y, p.x);
    return p;
}

void SLApplyDisplayLogicalOrientation(UIView *rootView, CGSize windowSize) {
    if (!rootView) return;
    if (windowSize.width < 1.0 || windowSize.height < 1.0) return;
    NSInteger mode = SLDisplayRotationMode();
    CGSize want = (mode == 0) ? windowSize : CGSizeMake(windowSize.height, windowSize.width);
    CGAffineTransform wantT = CGAffineTransformIdentity;
    if (mode == 3) wantT = CGAffineTransformMakeRotation((CGFloat)M_PI_2);
    else if (mode == 4) wantT = CGAffineTransformMakeRotation((CGFloat)-M_PI_2);
    // 幂等：几何/旋转已正确就什么都不做（可安全地从 layout 回调里反复调用，不会形成布局死循环）
    if (fabs(rootView.bounds.size.width - want.width) < 0.5 &&
        fabs(rootView.bounds.size.height - want.height) < 0.5 &&
        fabs(rootView.center.x - windowSize.width / 2.0) < 0.5 &&
        fabs(rootView.center.y - windowSize.height / 2.0) < 0.5 &&
        fabs(rootView.transform.a - wantT.a) < 0.0001 &&
        fabs(rootView.transform.b - wantT.b) < 0.0001 &&
        fabs(rootView.transform.c - wantT.c) < 0.0001 &&
        fabs(rootView.transform.d - wantT.d) < 0.0001) {
        return;
    }
    // 先撤 transform 再设 bounds/center，避免 UIKit 在非单位变换下处理 frame/bounds 的歧义
    rootView.transform = CGAffineTransformIdentity;
    rootView.bounds = (CGRect){ CGPointZero, want };
    rootView.center = CGPointMake(windowSize.width / 2.0, windowSize.height / 2.0);
    rootView.transform = wantT;
}

/// v0.1.122：逻辑画布控制器。UIKit 每次按「竖屏窗口尺寸」重排根视图后（首次显示、窗口尺寸变化等），
/// 在 viewDidLayoutSubviews 里把根视图重新校正为逻辑画布（真横屏 = 转置尺寸 + ±90°），
/// 竖屏时等同普通 UIViewController。
@interface SLStageViewController : UIViewController
@end
@implementation SLStageViewController
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *win = self.view.window;
    CGSize ws = win ? win.bounds.size : SLDisplayPortraitSize();
    SLApplyDisplayLogicalOrientation(self.view, ws);
}
@end

/// 同上，供导航控制器（应用选择器 / 设置页）作为窗口根控制器使用。
@interface SLStageNavigationController : UINavigationController
@end
@implementation SLStageNavigationController
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *win = self.view.window;
    CGSize ws = win ? win.bounds.size : SLDisplayPortraitSize();
    SLApplyDisplayLogicalOrientation(self.view, ws);
}
@end

UIViewController *SLCreateStageViewController(void) {
    return [[SLStageViewController alloc] initWithNibName:nil bundle:nil];
}

UINavigationController *SLCreateStageNavigationController(UIViewController *root) {
    return [[SLStageNavigationController alloc] initWithRootViewController:root];
}
