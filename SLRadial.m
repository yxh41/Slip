#import "SLRadial.h"
#import "SLConfig.h"
#import "SLWindow.h"   // v0.1.194：分屏期间暂停底角手势（SLWindow.h 不反向依赖 SLRadial.h，无循环）
#import <UIKit/UIKit.h>
#import <math.h>
#import <unistd.h>

const NSInteger SLRadialMaxPins = 7;
const NSInteger SLRadialMaxSlots = 8;

#pragma mark - 小工具

static double SLRadialReadDouble(NSString *key, double fallback, double lo, double hi) {
    NSString *raw = SLSettingString(key, nil);
    double v = raw.length > 0 ? raw.doubleValue : fallback;
    if (isnan(v) || v < lo) v = lo;
    if (v > hi) v = hi;
    return v;
}

static NSInteger SLRadialReadInt(NSString *key, NSInteger fallback, NSInteger lo, NSInteger hi) {
    NSString *raw = SLSettingString(key, nil);
    NSInteger v = raw.length > 0 ? (NSInteger)raw.integerValue : fallback;
    if (v < lo) v = lo;
    if (v > hi) v = hi;
    return v;
}

static BOOL SLRadialReadBool(NSString *key, BOOL fallback) {
    NSString *raw = SLSettingString(key, nil);
    if (raw.length == 0) return fallback;
    return ![raw isEqualToString:@"0"] && ![raw.lowercaseString isEqualToString:@"false"];
}

#pragma mark - 开关

BOOL SLRadialEnabled(void) {
    // 兼容旧键 arcGesture：用户关过就关，没写过就默认开（Free: DEFAULT_RADIAL_INTERACTION_ENABLED = true）
    return SLRadialReadBool(@"arcGesture", YES);
}

BOOL SLRadialKeepOpen(void) {
    return SLRadialReadBool(@"keepOpen", NO);
}

BOOL SLRadialHideMore(void) {
    return SLRadialReadBool(@"hideMore", NO);
}

#pragma mark - 触发位置

BOOL SLCornerLeftEnabled(void) { return SLRadialReadBool(@"cornerLeft", YES); }
BOOL SLCornerRightEnabled(void) { return SLRadialReadBool(@"cornerRight", YES); }

NSInteger SLCornerSideMode(void) {
    if (SLCornerLeftEnabled() && !SLCornerRightEnabled()) return 1;
    if (!SLCornerLeftEnabled() && SLCornerRightEnabled()) return 2;
    return 0;
}

void SLSetCornerSideMode(NSInteger mode) {
    switch (mode) {
        case 1:
            SLSetSettingBool(@"cornerLeft", YES);
            SLSetSettingBool(@"cornerRight", NO);
            break;
        case 2:
            SLSetSettingBool(@"cornerLeft", NO);
            SLSetSettingBool(@"cornerRight", YES);
            break;
        default:
            SLSetSettingBool(@"cornerLeft", YES);
            SLSetSettingBool(@"cornerRight", YES);
            break;
    }
}

#pragma mark - 识别范围 / 外观细节

CGFloat SLCornerTriggerRange(void) {
    return (CGFloat)SLRadialReadDouble(@"cornerRange", 84.0, 24.0, 160.0);
}

CGFloat SLRadialHitRange(void) {
    return (CGFloat)SLRadialReadDouble(@"hitRange", 100.0, 40.0, 220.0);
}

CGFloat SLRadialIconSize(void) {
    return (CGFloat)SLRadialReadDouble(@"iconSize", 44.0, 32.0, 56.0);
}

CGFloat SLRadialRadiusPercent(void) {
    return (CGFloat)SLRadialReadDouble(@"radiusPercent", 100.0, 70.0, 140.0);
}

NSInteger SLRadialBackdropLevel(void) {
    return SLRadialReadInt(@"backdrop", 0, -100, 100);
}

CGFloat SLRadialExpandMs(void) {
    return (CGFloat)SLRadialReadDouble(@"expandMs", 380.0, 100.0, 1000.0);
}

CGFloat SLRadialRetractMs(void) {
    return (CGFloat)SLRadialReadDouble(@"retractMs", 500.0, 100.0, 1000.0);
}

#pragma mark - 选中特效（流光）

BOOL SLRadialShimmerEnabled(void) {
    return SLRadialReadBool(@"shimmer", NO);
}

static const NSInteger SLShimmerDefaults[SLShimmerFieldCount] = { 210, 55, 90, 55, 18, 85, 0, 5 };
static const NSInteger SLShimmerMins[SLShimmerFieldCount] = { 0, 0, 20, 0, 0, 40, 0, 0 };
static const NSInteger SLShimmerMaxs[SLShimmerFieldCount] = { 600, 100, 200, 200, 100, 160, 40, 40 };

static NSArray<NSNumber *> *SLShimmerValues(void) {
    // 存成一行逗号串：speed,arcAlpha,arcWidth,arcGap,glowAlpha,glowRadius,scale,push
    NSString *raw = SLSettingString(@"shimmerParams", nil);
    NSMutableArray<NSNumber *> *out = [NSMutableArray array];
    NSArray<NSString *> *parts = raw.length > 0 ? [raw componentsSeparatedByString:@","] : @[];
    for (NSInteger i = 0; i < SLShimmerFieldCount; i++) {
        NSInteger v = SLShimmerDefaults[i];
        if (i < (NSInteger)parts.count) {
            NSString *p = [parts[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (p.length > 0) v = p.integerValue;
        }
        if (v < SLShimmerMins[i]) v = SLShimmerMins[i];
        if (v > SLShimmerMaxs[i]) v = SLShimmerMaxs[i];
        [out addObject:@(v)];
    }
    return out;
}

static void SLShimmerWrite(NSArray<NSNumber *> *values) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSNumber *n in values) [parts addObject:[NSString stringWithFormat:@"%ld", (long)n.integerValue]];
    SLSetSettingString(@"shimmerParams", [parts componentsJoinedByString:@","]);
}

NSInteger SLShimmerValue(SLShimmerField field) {
    if (field < 0 || field >= SLShimmerFieldCount) return 0;
    return SLShimmerValues()[field].integerValue;
}

void SLSetShimmerValue(SLShimmerField field, NSInteger value) {
    if (field < 0 || field >= SLShimmerFieldCount) return;
    NSMutableArray<NSNumber *> *cur = [SLShimmerValues() mutableCopy];
    if (value < SLShimmerMins[field]) value = SLShimmerMins[field];
    if (value > SLShimmerMaxs[field]) value = SLShimmerMaxs[field];
    cur[field] = @(value);
    SLShimmerWrite(cur);
}

NSInteger SLShimmerMin(SLShimmerField field) {
    if (field < 0 || field >= SLShimmerFieldCount) return 0;
    return SLShimmerMins[field];
}

NSInteger SLShimmerMax(SLShimmerField field) {
    if (field < 0 || field >= SLShimmerFieldCount) return 0;
    return SLShimmerMaxs[field];
}

NSString *SLShimmerTitle(SLShimmerField field) {
    switch (field) {
        case SLShimmerSpeed: return @"扫掠速度";
        case SLShimmerArcAlpha: return @"弧亮度";
        case SLShimmerArcWidth: return @"弧宽";
        case SLShimmerArcGap: return @"弧间隙";
        case SLShimmerGlowAlpha: return @"外发光强度";
        case SLShimmerGlowRadius: return @"外发光半径";
        case SLShimmerSelectScale: return @"选中放大";
        case SLShimmerSelectPush: return @"选中外顶";
        default: return @"";
    }
}

#pragma mark - 场景屏蔽

BOOL SLPauseInLandscape(void) { return SLRadialReadBool(@"pauseLandscape", YES); }
BOOL SLPauseInGameMode(void) { return SLRadialReadBool(@"pauseGame", YES); }
BOOL SLPauseInKeyboard(void) { return SLRadialReadBool(@"pauseKeyboard", NO); }

void SLSetPauseInLandscape(BOOL on) { SLSetSettingBool(@"pauseLandscape", on); }
void SLSetPauseInGameMode(BOOL on) { SLSetSettingBool(@"pauseGame", on); }
void SLSetPauseInKeyboard(BOOL on) { SLSetSettingBool(@"pauseKeyboard", on); }

static BOOL sSLKeyboardUp = NO;

/// SpringBoard 自己弹键盘（搜索/浮窗输入）时也会发这两个通知；由 Tweak.xm 启动时挂上。
void SLRadialNoteKeyboard(BOOL up) {
    sSLKeyboardUp = up;
}

BOOL SLCornerGesturePaused(BOOL *outLandscape, BOOL *outKeyboard) {
    // v0.1.194：分屏接管期间暂停底角手势（下半屏是 App 画面，角区抢触摸会误触；选中还会挤掉分屏窗）
    if ([SLWindow splitGestureActiveForRadial]) {
        if (outLandscape) *outLandscape = NO;
        if (outKeyboard) *outKeyboard = NO;
        return YES;
    }
    BOOL landscape = NO;
    if (SLPauseInLandscape()) {
        UIWindowScene *scene = nil;
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)s;
            if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
            if (!scene) scene = ws;
        }
        UIInterfaceOrientation o = scene ? scene.interfaceOrientation
                                         : [UIApplication sharedApplication].statusBarOrientation;
        landscape = UIInterfaceOrientationIsLandscape(o);
    }
    BOOL keyboard = SLPauseInKeyboard() && sSLKeyboardUp;
    if (outLandscape) *outLandscape = landscape;
    if (outKeyboard) *outKeyboard = keyboard;
    return landscape || keyboard;
}

#pragma mark - 底角应用（两组）

NSInteger SLRadialGroup2Side(void) {
    return SLRadialReadInt(@"group2Side", 0, 0, 2);
}

void SLSetRadialGroup2Side(NSInteger side) {
    if (side < 0) side = 0;
    if (side > 2) side = 2;
    SLSetSettingString(@"group2Side", [NSString stringWithFormat:@"%ld", (long)side]);
}

NSString *SLRadialGroup2SideTitle(void) {
    switch (SLRadialGroup2Side()) {
        case 1: return @"左侧";
        case 2: return @"右侧";
        default: return @"禁用";
    }
}

static NSString *SLRadialPinsFile(NSInteger group) {
    // group 1 沿用原收藏文件（升级后老的收藏就是默认组）；第二组单独一份文件。
    return group == 2 ? @"com.yxh41.slip.favorites2" : @"com.yxh41.slip.favorites";
}

static BOOL SLRadialValidBundleId(NSString *bid) {
    if (bid.length < 4 || bid.length > 120) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"];
    return [bid rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound;
}

static NSString *SLRadialPrefsPath(NSString *name) {
    const char *dir = (access("/var/jb", F_OK) == 0) ? "/var/jb/var/mobile/Library/Preferences"
                                                     : "/var/mobile/Library/Preferences";
    return [NSString stringWithFormat:@"%s/%s", dir, name.UTF8String];
}

NSArray<NSString *> *SLRadialPins(NSInteger group) {
    if (group != 2) return SLFavorites();
    NSString *raw = [NSString stringWithContentsOfFile:SLRadialPrefsPath(SLRadialPinsFile(2))
                                             encoding:NSUTF8StringEncoding error:nil];
    if (raw.length == 0) return @[];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *bid = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (SLRadialValidBundleId(bid) && ![seen containsObject:bid]) {
            [seen addObject:bid];
            [out addObject:bid];
        }
    }
    return out;
}

void SLRadialPinSet(NSArray<NSString *> *list, NSInteger group) {
    if (group != 2) {
        // 默认组：沿用收藏文件，按顺序重写
        NSString *content = [(list ?: @[]) componentsJoinedByString:@"\n"];
        NSString *path = SLRadialPrefsPath(SLRadialPinsFile(1));
        NSError *err = nil;
        [content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err];
        if (err) SLLog(@"[radial] 默认组底部应用写入失败: %@", err.localizedDescription);
        return;
    }
    NSMutableArray<NSString *> *valid = [NSMutableArray array];
    for (NSString *bid in (list ?: @[])) {
        if (SLRadialValidBundleId(bid) && ![valid containsObject:bid]) [valid addObject:bid];
    }
    NSString *content = [valid componentsJoinedByString:@"\n"];
    NSError *err = nil;
    [content writeToFile:SLRadialPrefsPath(SLRadialPinsFile(2))
              atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (err) SLLog(@"[radial] 第二组底部应用写入失败: %@", err.localizedDescription);
}

BOOL SLRadialPinToggle(NSString *bundleId, NSInteger group) {
    if (!SLRadialValidBundleId(bundleId)) return NO;
    NSMutableArray<NSString *> *pins = [SLRadialPins(group) mutableCopy];
    BOOL added = ![pins containsObject:bundleId];
    if (added) {
        if ((NSInteger)pins.count >= SLRadialMaxPins) {
            SLLog(@"[radial] 底部应用已满 %ld 项，忽略新增 %@", (long)SLRadialMaxPins, bundleId);
            return NO;
        }
        [pins addObject:bundleId];
    } else {
        [pins removeObject:bundleId];
    }
    SLRadialPinSet(pins, group);
    SLLog(@"[radial] 底部应用(组%ld) %@ ⇒ %@", (long)group, bundleId, added ? @"已固定" : @"已取消");
    return added;
}

NSArray<NSString *> *SLRadialActivePins(BOOL left) {
    NSInteger side = SLRadialGroup2Side();
    if (side == 1 && left) return SLRadialPins(2);
    if (side == 2 && !left) return SLRadialPins(2);
    return SLRadialPins(1);
}
