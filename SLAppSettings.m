#import "SLAppSettings.h"
#import "SLConfig.h"
#import "SLWindow.h"
#import "SLRadial.h"
#import "SLRadialSettings.h"
#import "SLRadialCornerOverlay.h"

#pragma mark - 公共

static NSString *SLSettingOpenModeTitle(NSString *mode) {
    if ([mode isEqualToString:@"dockedRight"]) return @"右下挂靠";
    if ([mode isEqualToString:@"dockedLeft"]) return @"左下挂靠";
    if ([mode isEqualToString:@"dockedTopRight"]) return @"右上挂靠";
    if ([mode isEqualToString:@"dockedTopLeft"]) return @"左上挂靠";
    return @"居中浮卡";
}

/// v0.1.31（D3）：卡片大小档位文案
static NSString *SLSettingScaleTitle(CGFloat scale) {
    NSString *tag = @"标准";
    if (scale <= 0.80) tag = @"紧凑";
    else if (scale >= 1.25) tag = @"特大";
    else if (scale >= 1.08) tag = @"大";
    return [NSString stringWithFormat:@"%@ %.0f%%", tag, scale * 100.0];
}

static NSDictionary<NSString *, NSString *> *SLNameMapFromApps(NSArray<NSDictionary *> *apps) {
    NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
    for (NSDictionary *a in apps) {
        NSString *bid = a[@"bid"];
        NSString *name = a[@"name"];
        if (bid.length > 0 && name.length > 0) map[bid] = name;
    }
    return map;
}

/// v0.1.133：设置页统一行样式 —— 主标题 16pt / 副标题 12pt 灰色
static void SLStyleSettingsRow(UITableViewCell *cell) {
    cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.numberOfLines = 1;
}

/// v0.1.133：给行左侧放符号图标（无图标传 nil 清空，避免复用残留）
static void SLSetRowGlyph(UITableViewCell *cell, NSString *symbol, UIColor *tint) {
    cell.imageView.image = symbol.length > 0 ? SLSettingsGlyph(symbol, tint) : nil;
}

/// v0.1.133：收藏按钮 —— 换成 SF Symbol 星，未收藏是空心灰、已收藏是实心橙
static void SLStyleStarButton(UIButton *button, BOOL on) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:19.0
                                                                                      weight:UIImageSymbolWeightRegular];
    UIImage *img = [UIImage systemImageNamed:(on ? @"star.fill" : @"star") withConfiguration:cfg];
    [button setImage:img forState:UIControlStateNormal];
    button.tintColor = on ? [UIColor systemOrangeColor] : [UIColor tertiaryLabelColor];
}

#pragma mark - 默认目标选择

@interface SLTargetPickController : UITableViewController <UISearchBarDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *allApps;
@property (nonatomic, strong) NSArray<NSDictionary *> *shownApps;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *names;
@property (nonatomic, strong) UISearchBar *searchBar;
@end

@implementation SLTargetPickController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"默认目标";
    self.tableView.rowHeight = 56.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44.0)];
    self.searchBar.placeholder = @"搜索应用名或 Bundle ID";
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchBar.delegate = self;
    self.tableView.tableHeaderView = self.searchBar;

    self.shownApps = self.allApps;
    [self.tableView reloadData];
}

- (void)filterApps {
    NSString *q = [self.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if (q.length == 0) {
        self.shownApps = self.allApps;
    } else {
        NSMutableArray *hit = [NSMutableArray array];
        for (NSDictionary *app in self.allApps) {
            if ([app[@"name"] localizedCaseInsensitiveContainsString:q] ||
                [app[@"bid"] localizedCaseInsensitiveContainsString:q]) {
                [hit addObject:app];
            }
        }
        self.shownApps = hit;
    }
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self filterApps];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.shownApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellId = @"SLTargetPickCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellId];
    }
    NSDictionary *app = self.shownApps[indexPath.row];
    NSString *bid = app[@"bid"] ?: @"";
    SLStyleSettingsRow(cell);
    cell.imageView.image = SLAppRowIcon(bid, @"app", [UIColor systemPurpleColor]);
    cell.textLabel.text = app[@"name"] ?: bid;
    cell.detailTextLabel.text = bid;
    cell.accessoryType = [bid isEqualToString:SLTargetBundleId()] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.shownApps.count) return;
    NSDictionary *app = self.shownApps[indexPath.row];
    NSString *bid = app[@"bid"];
    if (bid.length == 0) return;
    SLSetDefaultTarget(bid);
    SLLog(@"[settings] 默认目标 ⇒ %@ (%@)", app[@"name"] ?: bid, bid);
    [self.navigationController popViewControllerAnimated:YES];
}

@end

#pragma mark - 收藏管理（v0.1.83：扇形菜单取代长按选择器后，可在此添加收藏）

@interface SLFavAddController : UITableViewController <UISearchBarDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *allApps;
@property (nonatomic, strong) NSArray<NSDictionary *> *shownApps;
@property (nonatomic, strong) NSSet<NSString *> *favorites;
@property (nonatomic, strong) UISearchBar *searchBar;
@end

@implementation SLFavAddController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"添加收藏";
    self.tableView.rowHeight = 56.0;   // v0.1.133：容纳 28pt 图标
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 0, 44.0)];
    self.searchBar.placeholder = @"搜索应用（前 5 个收藏进入扇形菜单）";
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchBar.delegate = self;
    self.tableView.tableHeaderView = self.searchBar;
    self.allApps = SLAllApps();   // v0.1.84：含系统 App（设置/相机/Safari 等也能收藏进扇形）
    [self filterApps];
}

- (void)filterApps {
    NSString *q = [self.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    self.favorites = [NSSet setWithArray:SLFavorites()];
    if (q.length == 0) {
        self.shownApps = self.allApps;
    } else {
        NSMutableArray *hit = [NSMutableArray array];
        for (NSDictionary *app in self.allApps) {
            if ([app[@"name"] localizedCaseInsensitiveContainsString:q] ||
                [app[@"bid"] localizedCaseInsensitiveContainsString:q]) [hit addObject:app];
        }
        self.shownApps = hit;
    }
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self filterApps];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.shownApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellId = @"SLFavAddCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellId];
        UIButton *star = [UIButton buttonWithType:UIButtonTypeCustom];
        star.frame = CGRectMake(0, 0, 44.0, 44.0);
        star.titleLabel.font = [UIFont systemFontOfSize:20.0];
        [star addTarget:self action:@selector(toggleStar:) forControlEvents:UIControlEventTouchUpInside];
        cell.accessoryView = star;
    }
    NSDictionary *app = self.shownApps[indexPath.row];
    NSString *bid = app[@"bid"] ?: @"";
    SLStyleSettingsRow(cell);
    cell.imageView.image = SLAppRowIcon(bid, @"app", [UIColor systemBlueColor]);
    cell.textLabel.text = app[@"name"] ?: bid;
    cell.detailTextLabel.text = bid;
    BOOL fav = [self.favorites containsObject:bid];
    UIButton *star = (UIButton *)cell.accessoryView;
    star.tag = indexPath.row;
    SLStyleStarButton(star, fav);   // v0.1.133：SF Symbol 星（实心橙 / 空心灰）
    return cell;
}

- (void)toggleStar:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.shownApps.count) return;
    NSString *bid = self.shownApps[sender.tag][@"bid"];
    SLToggleFavorite(bid);
    [self filterApps];
}

@end

@interface SLFavController : UITableViewController
@property (nonatomic, strong) NSArray<NSString *> *favorites;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *names;
@end

@implementation SLFavController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"收藏管理";
    self.tableView.rowHeight = 56.0;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                             target:self action:@selector(addFavorite)];
}

- (void)addFavorite {
    SLFavAddController *vc = [[SLFavAddController alloc] initWithStyle:UITableViewStylePlain];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.favorites = SLFavorites();
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.favorites.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.favorites.count == 0 ? @"暂无收藏：点右上角 + 添加；前 5 个收藏会进入角落扇形菜单" : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellId = @"SLFavCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellId];
        UIButton *star = [UIButton buttonWithType:UIButtonTypeCustom];
        star.frame = CGRectMake(0, 0, 44.0, 44.0);
        star.titleLabel.font = [UIFont systemFontOfSize:20.0];
        [star addTarget:self action:@selector(removeFavorite:) forControlEvents:UIControlEventTouchUpInside];
        cell.accessoryView = star;
    }
    NSString *bid = self.favorites[indexPath.row];
    SLStyleSettingsRow(cell);
    cell.imageView.image = SLAppRowIcon(bid, @"star.fill", [UIColor systemOrangeColor]);
    cell.textLabel.text = SLAppNameForBundleId(bid) ?: self.names[bid] ?: bid;
    cell.detailTextLabel.text = bid;
    UIButton *star = (UIButton *)cell.accessoryView;
    star.tag = indexPath.row;
    SLStyleStarButton(star, YES);
    return cell;
}

- (void)removeFavorite:(UIButton *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.favorites.count) return;
    NSString *bid = self.favorites[row];
    SLToggleFavorite(bid);
    SLLog(@"[settings] 取消收藏 %@", bid);
    self.favorites = SLFavorites();
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}

@end

#pragma mark - 设置主页

typedef NS_ENUM(NSInteger, SLSettingsSection) {
    SLSettingsSectionTarget = 0,
    SLSettingsSectionOpenMode,
    SLSettingsSectionScale,     // v0.1.32（D3）：卡片大小 + 角落拉伸手柄
    SLSettingsSectionCardGestures,  // v0.1.87：卡片自身的 3 个开关
    SLSettingsSectionRadial,        // v0.1.87：底角手势（照抄 Free 的整套设置项）
    SLSettingsSectionReset,
    SLSettingsSectionCount
};

@interface SLAppSettingsController : UITableViewController
@property (nonatomic, strong) NSArray<NSDictionary *> *apps;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *names;
@property (nonatomic, strong) NSArray<NSString *> *favorites;
@end

@implementation SLAppSettingsController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"轻窗 · 设置";
    self.tableView.rowHeight = 56.0;   // v0.1.133：行高 52→56，容纳 28pt 图标方块
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self action:@selector(doneTapped)];
    self.apps = SLInstalledApps();
    self.names = SLNameMapFromApps(self.apps);
    self.favorites = SLFavorites();
    SLLog(@"[settings] 设置页图标已启用 主表行高=%.0f", self.tableView.rowHeight);   // v0.1.133
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.favorites = SLFavorites();
    [self.tableView reloadData];
}

- (void)doneTapped {
    [[SLAppSettings shared] hide];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return SLSettingsSectionCount;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case SLSettingsSectionTarget: return @"打开目标";
        case SLSettingsSectionOpenMode: return @"打开形态";
        case SLSettingsSectionScale: return @"窗口大小";
        case SLSettingsSectionCardGestures: return @"卡片手势";
        case SLSettingsSectionRadial: return @"底角手势";
        case SLSettingsSectionReset: return nil;
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == SLSettingsSectionTarget) {
        return @"左右下角沿屏幕圆角划弧 ⇒ 扇形菜单选应用；此目标用于外部通知直接打开。";
    }
    if (section == SLSettingsSectionOpenMode) {
        return @"默认形态为居中浮卡时，首帧就绪 0.45s 后自动吸右下角（自动吸附关闭则停留浮卡）。";
    }
    if (section == SLSettingsSectionScale) {
        return @"卡片圆角 0°~60°（默认 24°，最大 60°）、浮窗柔和阴影 0%~100%（默认 30%），改动立即作用到已打开的小窗；卡片大小也可拖右下角圆弧等比缩放（60%~135%），松手记住。";
    }
    if (section == SLSettingsSectionCardGestures) {
        return @"卡片（小窗）自己的手势开关：与控制角落扇形菜单无关。";
    }
    if (section == SLSettingsSectionRadial) {
        return @"左右下角沿屏幕直角斜向拉出 ⇒ 扇形菜单（对齐 Free）：启用交互、保持挂起、底角应用、隐藏更多、触发位置、识别范围、场景屏蔽、外观细节。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case SLSettingsSectionTarget: return 1;
        case SLSettingsSectionOpenMode: return 1;
        case SLSettingsSectionScale: return 4;
        case SLSettingsSectionCardGestures: return 5;
        case SLSettingsSectionRadial: return 1;
        case SLSettingsSectionReset: return 1;
        default: return 0;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == SLSettingsSectionScale && indexPath.row == 1) {
        static NSString *radiusId = @"SLRadiusCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:radiusId];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:radiusId];
        }
        SLStyleSettingsRow(cell);
        SLSetRowGlyph(cell, @"app", [UIColor systemTealColor]);
        cell.textLabel.text = @"卡片圆角";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f°（0°~60°，最大 60°）", SLCardCornerRadius()];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (indexPath.section == SLSettingsSectionScale && indexPath.row == 3) {
        static NSString *shadowId = @"SLShadowCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:shadowId];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:shadowId];
        }
        SLStyleSettingsRow(cell);
        SLSetRowGlyph(cell, @"rectangle.on.rectangle", [UIColor systemIndigoColor]);
        CGFloat lv = SLCardShadowLevel();
        cell.textLabel.text = @"浮窗阴影";
        cell.detailTextLabel.text = (lv <= 0.0) ? @"关闭" :
            [NSString stringWithFormat:@"%.0f%%%@", lv, (fabs(lv - 30.0) < 0.5) ? @"（默认·柔和）" : @""];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (indexPath.section == SLSettingsSectionScale && indexPath.row == 2) {
        static NSString *cornerId = @"SLCornerResizeCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cornerId];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cornerId];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISwitch *sw = [[UISwitch alloc] init];
            [sw addTarget:self action:@selector(cornerSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
        }
        SLStyleSettingsRow(cell);
        SLSetRowGlyph(cell, @"square.dashed", [UIColor systemGreenColor]);
        cell.textLabel.text = @"角落拉伸手柄";
        ((UISwitch *)cell.accessoryView).on = SLSettingBool(@"cornerResize", YES);
        return cell;
    }

    if (indexPath.section == SLSettingsSectionCardGestures) {
        static NSString *gestureId = @"SLGestureCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:gestureId];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:gestureId];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISwitch *sw = [[UISwitch alloc] init];
            [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
        }
        NSArray<NSString *> *titles = @[ @"自动吸附", @"把手上/下滑快滑", @"点按把手切形态", @"全屏视频自动横屏浮窗", @"上滑停顿分屏" ];
        NSArray<NSString *> *keys = @[ @"autoDock", @"stowSwipe", @"tapToggle", @"videoLandscape", @"splitLayout" ];
        // v0.1.133：手势开关行的图标（吸附 / 上下 / 点按 / 视频）
        // v0.1.150：加「双窗上下分屏」（v0.1.152 改成上滑停顿触发 ⇒ 标题改「上滑停顿分屏」）
        NSArray<NSString *> *symbols = @[ @"arrow.down.to.line", @"arrow.up.arrow.down", @"hand.tap", @"play.rectangle", @"rectangle.split.1x2" ];
        NSArray<UIColor *> *tints = @[ [UIColor systemBlueColor], [UIColor systemTealColor],
                                       [UIColor systemGreenColor], [UIColor systemOrangeColor],
                                       [UIColor systemIndigoColor] ];
        NSInteger row = indexPath.row;
        SLStyleSettingsRow(cell);
        SLSetRowGlyph(cell, (row < (NSInteger)symbols.count) ? symbols[row] : nil,
                      (row < (NSInteger)tints.count) ? tints[row] : nil);
        cell.textLabel.text = (row < (NSInteger)titles.count) ? titles[row] : @"";
        UISwitch *sw = (UISwitch *)cell.accessoryView;
        sw.tag = 200 + row;
        if (row < (NSInteger)keys.count) {
            // v0.1.150：分屏默认关（其余开关默认开）
            BOOL def = ![keys[row] isEqualToString:@"splitLayout"];
            sw.on = SLSettingBool(keys[row], def);
        }
        return cell;
    }

    static NSString *cellId = @"SLSettingsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellId];
    }
    SLStyleSettingsRow(cell);
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.imageView.image = nil;               // v0.1.133：复用前清掉上一行图标（恢复默认设置行不带图标）
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.textAlignment = NSTextAlignmentNatural;
    cell.detailTextLabel.text = nil;

    switch (indexPath.section) {
        case SLSettingsSectionTarget: {
            cell.textLabel.text = @"默认目标";
            NSString *bid = SLTargetBundleId();
            NSString *name = self.names[bid] ?: bid;
            cell.imageView.image = SLAppRowIcon(bid, @"target", [UIColor systemPurpleColor]);
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@", name, bid];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case SLSettingsSectionOpenMode: {
            cell.textLabel.text = @"默认打开形态";
            SLSetRowGlyph(cell, @"macwindow", [UIColor systemBlueColor]);
            cell.detailTextLabel.text = SLSettingOpenModeTitle(SLSettingString(@"openMode", @"float"));
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case SLSettingsSectionScale: {
            cell.textLabel.text = @"卡片大小";
            SLSetRowGlyph(cell, @"arrow.up.left.and.arrow.down.right", [UIColor systemOrangeColor]);
            cell.detailTextLabel.text = SLSettingScaleTitle(SLCardScale());
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case SLSettingsSectionRadial: {
            cell.textLabel.text = @"底角手势";
            SLSetRowGlyph(cell, @"dot.radiowaves.left.and.right", [UIColor systemPinkColor]);
            cell.detailTextLabel.text = [NSString stringWithFormat:@"启用交互 %@ · 触发范围 %.0fpt · 总时长 %.0f/%.0fms · 默认组 %lu 项",
                                         SLRadialEnabled() ? @"开" : @"关",
                                         SLCornerTriggerRange(), SLRadialExpandMs(), SLRadialRetractMs(),
                                         (unsigned long)SLRadialPins(1).count];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case SLSettingsSectionReset: {
            cell.textLabel.text = @"恢复默认设置";
            cell.textLabel.textColor = [UIColor systemRedColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            break;
        }
        default:
            break;
    }
    return cell;
}

- (void)switchChanged:(UISwitch *)sw {
    NSArray<NSString *> *keys = @[ @"autoDock", @"stowSwipe", @"tapToggle", @"videoLandscape", @"splitLayout" ];
    NSInteger row = sw.tag - 200;
    if (row < 0 || row >= (NSInteger)keys.count) return;
    if ([keys[row] isEqualToString:@"videoLandscape"]) SLSetVideoLandscapeEnabled(sw.isOn);
    else SLSetSettingBool(keys[row], sw.isOn);
    SLLog(@"[settings] %@ ⇒ %@", keys[row], sw.isOn ? @"开" : @"关");
    // v0.1.150：双窗上下分屏开关立刻生效（两窗开着 ⇒ 马上上下对半；关掉 ⇒ 还原原几何）
    if ([keys[row] isEqualToString:@"splitLayout"]) [SLWindow sl_refreshSplitLayout:YES];
}

- (void)cornerSwitchChanged:(UISwitch *)sw {
    SLSetSettingBool(@"cornerResize", sw.isOn);
    SLLog(@"[settings] cornerResize ⇒ %@", sw.isOn ? @"开" : @"关");
}

- (void)pickCardScale {
    CGFloat cur = SLCardScale();
    NSArray<NSArray *> *opts = @[
        @[ @0.75, @"紧凑 75%" ],
        @[ @1.00, @"标准 100%" ],
        @[ @1.15, @"大 115%" ],
        @[ @1.30, @"特大 130%" ],
    ];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"卡片大小"
                                                               message:@"也可拖卡片右下角拉伸手柄直接缩放"
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *o in opts) {
        CGFloat v = [o[0] doubleValue];
        NSString *title = (fabs(v - cur) < 0.03) ? [@"✓ " stringByAppendingString:o[1]] : o[1];
        UIAlertAction *act = [UIAlertAction actionWithTitle:title
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *a) {
            SLSetCardScale(v);
            SLLog(@"[settings] 卡片大小 ⇒ %.0f%%", v * 100.0);
            [self.tableView reloadData];
        }];
        [ac addAction:act];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (ac.popoverPresentationController) {
        ac.popoverPresentationController.sourceView = self.view;
        ac.popoverPresentationController.sourceRect = self.view.bounds;
    }
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickCardCornerRadius {
    CGFloat cur = SLCardCornerRadius();
    NSArray<NSArray *> *opts = @[
        @[ @0, @"0°（直角）" ],
        @[ @8, @"8°" ],
        @[ @16, @"16°" ],
        @[ @24, @"24°（默认）" ],
        @[ @32, @"32°" ],
        @[ @40, @"40°" ],
        @[ @50, @"50°" ],
        @[ @60, @"60°（最大）" ],
    ];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"卡片圆角"
                                                               message:@"0°~60°（最大 60°），立即作用到已打开的小窗"
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *o in opts) {
        CGFloat v = [o[0] doubleValue];
        NSString *title = (fabs(v - cur) < 0.5) ? [@"✓ " stringByAppendingString:o[1]] : o[1];
        UIAlertAction *act = [UIAlertAction actionWithTitle:title
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *a) {
            SLSetCardCornerRadius(v);
            [SLWindow refreshCardCornerRadius];
            SLLog(@"[settings] 卡片圆角 ⇒ %.0f°", v);
            [self.tableView reloadData];
        }];
        [ac addAction:act];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (ac.popoverPresentationController) {
        ac.popoverPresentationController.sourceView = self.view;
        ac.popoverPresentationController.sourceRect = self.view.bounds;
    }
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickCardShadow {
    CGFloat cur = SLCardShadowLevel();
    NSArray<NSArray *> *opts = @[
        @[ @0, @"关闭（无阴影）" ],
        @[ @15, @"15%（极淡）" ],
        @[ @30, @"30%（默认·柔和）" ],
        @[ @50, @"50%（适中）" ],
        @[ @75, @"75%（较明显）" ],
        @[ @100, @"100%（最明显）" ],
    ];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"浮窗阴影"
                                                               message:@"卡片外围一圈柔和阴影，改动立即作用到已打开的小窗"
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *o in opts) {
        CGFloat v = [o[0] doubleValue];
        NSString *title = (fabs(v - cur) < 0.5) ? [@"✓ " stringByAppendingString:o[1]] : o[1];
        UIAlertAction *act = [UIAlertAction actionWithTitle:title
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *a) {
            SLSetCardShadowLevel(v);
            [SLWindow refreshCardShadow];
            SLLog(@"[settings] 浮窗阴影 ⇒ %.0f%%", v);
            [self.tableView reloadData];
        }];
        [ac addAction:act];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (ac.popoverPresentationController) {
        ac.popoverPresentationController.sourceView = self.view;
        ac.popoverPresentationController.sourceRect = self.view.bounds;
    }
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickOpenMode {
    NSString *cur = SLSettingString(@"openMode", @"float");
    NSArray<NSArray<NSString *> *> *opts = @[
        @[ @"float", @"居中浮卡" ],
        @[ @"dockedRight", @"右下挂靠" ],
        @[ @"dockedLeft", @"左下挂靠" ],
        @[ @"dockedTopRight", @"右上挂靠" ],
        @[ @"dockedTopLeft", @"左上挂靠" ],
    ];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"默认打开形态"
                                                               message:nil
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray<NSString *> *o in opts) {
        NSString *mode = o[0];
        NSString *title = [mode isEqualToString:cur] ? [@"✓ " stringByAppendingString:o[1]] : o[1];
        UIAlertAction *act = [UIAlertAction actionWithTitle:title
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *a) {
            SLSetSettingString(@"openMode", mode);
            SLLog(@"[settings] 默认打开形态 ⇒ %@", o[1]);
            [self.tableView reloadData];
        }];
        [ac addAction:act];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (ac.popoverPresentationController) {
        ac.popoverPresentationController.sourceView = self.view;
        ac.popoverPresentationController.sourceRect = self.view.bounds;
    }
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)confirmReset {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"恢复默认设置？"
                                                               message:@"将重置默认形态、卡片大小、卡片圆角、浮窗阴影与手势开关；收藏与默认目标保留。"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"恢复" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        SLResetSettings();
        [SLWindow refreshCardCornerRadius];
        [SLWindow refreshCardShadow];
        [self.tableView reloadData];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    switch (indexPath.section) {
        case SLSettingsSectionTarget: {
            SLTargetPickController *vc = [[SLTargetPickController alloc] initWithStyle:UITableViewStylePlain];
            vc.allApps = self.apps;
            vc.names = self.names;
            [self.navigationController pushViewController:vc animated:YES];
            break;
        }
        case SLSettingsSectionOpenMode:
            [self pickOpenMode];
            break;
        case SLSettingsSectionScale:
            if (indexPath.row == 0) [self pickCardScale];
            else if (indexPath.row == 1) [self pickCardCornerRadius];
            else if (indexPath.row == 3) [self pickCardShadow];
            break;
        case SLSettingsSectionCardGestures:
            break;
        case SLSettingsSectionRadial: {
            [self.navigationController pushViewController:[SLRadialSettings rootController] animated:YES];
            break;
        }
        case SLSettingsSectionReset:
            [self confirmReset];
            break;
        default:
            break;
    }
}

@end

#pragma mark - 设置窗口

@implementation SLAppSettings {
    UIWindow *_window;
    SLAppSettingsController *_controller;
    UIWindow *_previousKeyWindow;
}

+ (instancetype)shared {
    static SLAppSettings *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLAppSettings alloc] init]; });
    return s;
}

- (void)show {
    if (_window && !_window.hidden) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
    }
    _window = [[UIWindow alloc] initWithWindowScene:scene];
    _window.frame = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    // 与选择器同层级（StatusBar+2），高于卡片窗口、低于控制中心
    _window.windowLevel = UIWindowLevelStatusBar + 2.0;
    _window.backgroundColor = [UIColor systemBackgroundColor];

    _controller = [[SLAppSettingsController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav = SLCreateStageNavigationController(_controller);   // v0.1.122：逻辑画布导航控制器
    _window.rootViewController = nav;
    // v0.1.122：真横屏时全屏页面按逻辑画布（844×390）旋转铺满
    SLApplyDisplayLogicalOrientation(nav.view, scene ? scene.coordinateSpace.bounds.size : SLDisplayPortraitSize());

    UIWindow *prev = _window.isKeyWindow ? nil : (scene.keyWindow ?: [UIApplication sharedApplication].keyWindow);
    _previousKeyWindow = (prev && prev != _window) ? prev : nil;
    // v0.1.176：入场淡入 —— 以前是 makeKeyAndVisible 直接「啪」一下出现，快捷面板「Slip 设置」
    // 按钮点完看不到任何过渡；淡入 0.22s 与选择器收起（0.16s）交叠，观感是个顺滑的交叉溶解。
    _window.alpha = 0.0;
    [_window makeKeyAndVisible];
    __weak SLAppSettings *weakSelf = self;
    [UIView animateWithDuration:0.22 delay:0.0
                        options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState)
                     animations:^{
        SLAppSettings *s = weakSelf;
        if (s && s->_window) s->_window.alpha = 1.0;
    } completion:nil];
    SLLog(@"[settings] 显示 目标=%@ openMode=%@ scale=%.0f%% corner=%d autoDock=%d stow=%d tap=%d videoLandscape=%d arcGesture=%d radius=%.0f° shadow=%.0f%% 收藏=%lu",
          SLTargetBundleId(), SLSettingString(@"openMode", @"float"), SLCardScale() * 100.0,
          SLSettingBool(@"cornerResize", YES), SLSettingBool(@"autoDock", YES),
          SLSettingBool(@"stowSwipe", YES), SLSettingBool(@"tapToggle", YES),
          SLVideoLandscapeEnabled(), SLSettingBool(@"arcGesture", YES),
          SLCardCornerRadius(), SLCardShadowLevel(), (unsigned long)SLFavorites().count);
}

- (void)hide {
    // v0.1.90：关设置窗时把「真实角落范围叠加层」一并撤掉（免得残留在屏幕上）
    [[SLRadialCornerOverlay shared] hide];
    if (!_window) return;
    _window.hidden = YES;
    UIWindow *prev = _previousKeyWindow;
    _previousKeyWindow = nil;
    if (prev) [prev makeKeyWindow];
    _window = nil;
    _controller = nil;
    SLLog(@"[settings] 关闭");
}

@end
