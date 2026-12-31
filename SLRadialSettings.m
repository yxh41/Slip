#import "SLRadialSettings.h"
#import "SLRadial.h"
#import "SLRadialPreview.h"
#import "SLRadialCornerOverlay.h"
#import "SLConfig.h"
#import <UIKit/UIKit.h>

#pragma mark - 通用行模型

/// v0.1.133：行图标（符号名 + 色系），nil 表示该行不带图标
@interface SLSliderRow : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, strong) UIColor *iconTint;
@property (nonatomic, assign) double minValue;
@property (nonatomic, assign) double maxValue;
@property (nonatomic, copy) double (^getter)(void);
@property (nonatomic, copy) void (^setter)(double v);
@property (nonatomic, copy) NSString *(^formatter)(double v);
@end

@implementation SLSliderRow
@end

@interface SLSwitchRow : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, strong) UIColor *iconTint;
@property (nonatomic, copy) BOOL (^getter)(void);
@property (nonatomic, copy) void (^setter)(BOOL on);
@end

@implementation SLSwitchRow
@end

#pragma mark - 滑条单元格

@interface SLSliderCell : UITableViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UIImageView *glyphView;   // v0.1.133：行图标
@end

@implementation SLSliderCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _glyphView = [[UIImageView alloc] init];
        [self.contentView addSubview:_glyphView];
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:15.0];
        _titleLabel.textColor = [UIColor labelColor];
        [self.contentView addSubview:_titleLabel];
        _valueLabel = [[UILabel alloc] init];
        _valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:14.0 weight:UIFontWeightMedium];
        _valueLabel.textColor = [UIColor secondaryLabelColor];
        _valueLabel.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_valueLabel];
        _subtitleLabel = [[UILabel alloc] init];
        _subtitleLabel.font = [UIFont systemFontOfSize:11.0];
        _subtitleLabel.textColor = [UIColor secondaryLabelColor];
        _subtitleLabel.numberOfLines = 2;
        [self.contentView addSubview:_subtitleLabel];
        _slider = [[UISlider alloc] init];
        [self.contentView addSubview:_slider];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    BOOL hasIcon = (self.glyphView.image != nil);   // v0.1.133：有图标时文字整体右移 40pt
    CGFloat x0 = hasIcon ? 56.0 : 16.0;
    self.glyphView.hidden = !hasIcon;
    self.glyphView.frame = CGRectMake(16.0, 12.0, 28.0, 28.0);
    self.titleLabel.frame = CGRectMake(x0, 8.0, w - x0 - 104.0, 20.0);
    self.valueLabel.frame = CGRectMake(w - 112.0, 9.0, 96.0, 18.0);
    self.subtitleLabel.frame = CGRectMake(x0, 27.0, w - x0 - 16.0, 16.0);
    self.subtitleLabel.hidden = (self.subtitleLabel.text.length == 0);
    self.slider.frame = CGRectMake(x0, 46.0, w - x0 - 16.0, 30.0);
}

@end

#pragma mark - 通用滑条列表

@interface SLSliderListController : UITableViewController
@property (nonatomic, copy) NSString *pageTitle;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, strong) NSArray<SLSliderRow *> *rows;
/// v0.1.89：自定义表头（「识别范围」页放实时示意图）
@property (nonatomic, strong) UIView *headerView;
/// v0.1.89：任一滑条改动后回调（参数是行号），给表头示意图实时重画用
@property (nonatomic, copy) void (^onChange)(NSInteger row);
/// v0.1.90：「识别范围」页在真实屏幕角落上叠一层 1:1 范围显示（进页显示、退页撤掉）
@property (nonatomic, assign) BOOL showCornerOverlay;
@end

@implementation SLSliderListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.pageTitle;
    self.tableView.rowHeight = 84.0;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    if (self.headerView) self.tableView.tableHeaderView = self.headerView;
}

/// v0.1.90：进「识别范围」页 ⇒ 真实屏幕角落叠出 1:1 范围（设置页照常可操作，叠加层不吃触摸）
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.showCornerOverlay) [[SLRadialCornerOverlay shared] show];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.showCornerOverlay) [[SLRadialCornerOverlay shared] hide];
}

/// v0.1.89：屏幕宽度变化（横竖屏/分屏）时把表头拉回表格宽度
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *h = self.tableView.tableHeaderView;
    if (!h) return;
    CGFloat w = self.tableView.bounds.size.width;
    CGFloat dw = h.bounds.size.width - w;
    if (w > 1.0 && (dw > 0.5 || dw < -0.5)) {
        CGRect f = h.frame;
        f.size.width = w;
        h.frame = f;
        self.tableView.tableHeaderView = h;
        [h setNeedsDisplay];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.footer;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"SLSliderCell";
    SLSliderCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[SLSliderCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
    SLSliderRow *row = self.rows[indexPath.row];
    cell.glyphView.image = (row.iconName.length > 0) ? SLSettingsGlyph(row.iconName, row.iconTint) : nil;   // v0.1.133
    cell.titleLabel.text = row.title;
    cell.subtitleLabel.text = row.subtitle ?: @"";
    cell.slider.minimumValue = (float)row.minValue;
    cell.slider.maximumValue = (float)row.maxValue;
    double cur = row.getter ? row.getter() : row.minValue;
    cell.slider.value = (float)cur;
    cell.valueLabel.text = row.formatter ? row.formatter(cur) : [NSString stringWithFormat:@"%.0f", cur];
    cell.slider.tag = indexPath.row;
    [cell.slider removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
    [cell.slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self layoutSliderCell:cell];
    return cell;
}

- (void)layoutSliderCell:(SLSliderCell *)cell {
    [cell setNeedsLayout];
}

- (void)sliderChanged:(UISlider *)slider {
    NSInteger row = slider.tag;
    if (row < 0 || row >= (NSInteger)self.rows.count) return;
    SLSliderRow *r = self.rows[row];
    double v = round(slider.value);
    slider.value = (float)v;
    SLSliderCell *cell = (SLSliderCell *)[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    if (cell) cell.valueLabel.text = r.formatter ? r.formatter(v) : [NSString stringWithFormat:@"%.0f", v];
    if (r.setter) r.setter(v);
    if (self.onChange) self.onChange(row);
}

@end

#pragma mark - v0.1.89 全屏实际尺寸（1:1）范围预览

/// 「识别范围」页表头点一下弹这个：整屏按 1:1 画触发区四分之一圆 + 命中环带 + 图标落位，
/// 点任意处关闭。数值实时读设置，所以跟滑条改到的值永远一致。
@interface SLRadialFullPreviewController : UIViewController
/// 关闭后回调（v0.1.90：全屏预览盖住时先撤掉真实角落叠加层，关掉再放回来）
@property (nonatomic, copy) void (^onClosed)(void);
@end

@implementation SLRadialFullPreviewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    SLRadialRangePreviewView *pv = [[SLRadialRangePreviewView alloc] initWithFrame:self.view.bounds];
    pv.fullScreen = YES;
    pv.drawEnabledSides = YES;   // v0.1.90：左右两侧都开了就两角都画（1:1）
    pv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    __weak SLRadialFullPreviewController *weakSelf = self;
    pv.tapHandler = ^{
        [weakSelf dismissViewControllerAnimated:YES completion:nil];
    };
    [self.view addSubview:pv];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.onClosed) self.onClosed();
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

@end

#pragma mark - 通用开关列表

@interface SLSwitchListController : UITableViewController
@property (nonatomic, copy) NSString *pageTitle;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, strong) NSArray<SLSwitchRow *> *rows;
@end

@implementation SLSwitchListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.pageTitle;
    self.tableView.rowHeight = 68.0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.footer;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"SLSwitchListCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [[UISwitch alloc] init];
        [sw addTarget:self action:@selector(swChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    }
    SLSwitchRow *row = self.rows[indexPath.row];
    cell.imageView.image = (row.iconName.length > 0) ? SLSettingsGlyph(row.iconName, row.iconTint) : nil;   // v0.1.133
    cell.textLabel.text = row.title;
    cell.detailTextLabel.text = row.subtitle;
    cell.detailTextLabel.numberOfLines = 2;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    UISwitch *sw = (UISwitch *)cell.accessoryView;
    sw.tag = indexPath.row;
    sw.on = row.getter ? row.getter() : NO;
    return cell;
}

- (void)swChanged:(UISwitch *)sw {
    NSInteger row = sw.tag;
    if (row < 0 || row >= (NSInteger)self.rows.count) return;
    SLSwitchRow *r = self.rows[row];
    if (r.setter) r.setter(sw.isOn);
    SLLog(@"[radial] %@ ⇒ %@", r.title, sw.isOn ? @"开" : @"关");
}

@end

#pragma mark - 底角应用（应用选择）

@interface SLRadialAppPickController : UITableViewController <UISearchBarDelegate>
@property (nonatomic, assign) NSInteger group;
@property (nonatomic, strong) NSArray<NSDictionary *> *allApps;
@property (nonatomic, strong) NSArray<NSDictionary *> *shownApps;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) NSArray<NSString *> *pins;
@end

@implementation SLRadialAppPickController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.group == 2 ? @"添加应用（第二组）" : @"添加应用";
    self.tableView.rowHeight = 56.0;   // v0.1.133：容纳 28pt 图标
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44.0)];
    self.searchBar.placeholder = @"搜索应用名或 Bundle ID";
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchBar.delegate = self;
    self.tableView.tableHeaderView = self.searchBar;
    self.pins = SLRadialPins(self.group);
    if (!self.allApps) self.allApps = SLAllApps();
    self.shownApps = self.allApps;
    [self.tableView reloadData];
}

- (void)filterApps {
    NSString *q = [[self.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if (q.length == 0) {
        self.shownApps = self.allApps;
    } else {
        NSMutableArray *hit = [NSMutableArray array];
        for (NSDictionary *app in self.allApps) {
            NSString *name = app[@"name"] ?: @"";
            NSString *bid = app[@"bid"] ?: @"";
            if ([name.lowercaseString containsString:q] || [bid.lowercaseString containsString:q]) [hit addObject:app];
        }
        self.shownApps = hit;
    }
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text { [self filterApps]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.shownApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"SLRadialAppPickCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        UIButton *star = [UIButton buttonWithType:UIButtonTypeCustom];
        star.frame = CGRectMake(0, 0, 44.0, 44.0);
        star.titleLabel.font = [UIFont systemFontOfSize:20.0];
        [star addTarget:self action:@selector(toggleStar:) forControlEvents:UIControlEventTouchUpInside];
        cell.accessoryView = star;
    }
    NSDictionary *app = self.shownApps[indexPath.row];
    NSString *bid = app[@"bid"] ?: @"";
    cell.imageView.image = SLAppRowIcon(bid, @"app", [UIColor systemOrangeColor]);   // v0.1.133：App 原图
    cell.textLabel.text = app[@"name"] ?: bid;
    cell.detailTextLabel.text = bid;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    UIButton *star = (UIButton *)cell.accessoryView;
    star.tag = indexPath.row;
    BOOL pinned = [self.pins containsObject:bid];
    // v0.1.133：星形按钮换成 SF Symbol（实心橙 / 空心蓝）
    UIImageSymbolConfiguration *starCfg = [UIImageSymbolConfiguration configurationWithPointSize:19.0
                                                                                           weight:UIImageSymbolWeightRegular];
    [star setImage:[UIImage systemImageNamed:(pinned ? @"star.fill" : @"star") withConfiguration:starCfg]
          forState:UIControlStateNormal];
    star.tintColor = pinned ? [UIColor systemOrangeColor] : [UIColor systemBlueColor];
    return cell;
}

- (void)toggleStar:(UIButton *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.shownApps.count) return;
    NSString *bid = self.shownApps[row][@"bid"];
    if (bid.length == 0) return;
    BOOL wasPinned = [self.pins containsObject:bid];
    if (!wasPinned && (NSInteger)self.pins.count >= SLRadialMaxPins) {
        // 上限 7 项（Free: MAX_PINNED_APPS）
        SLLog(@"[radial] 底角应用已满 %ld 项 ⇒ 需先移除", (long)SLRadialMaxPins);
        [self.tableView reloadData];
        return;
    }
    SLRadialPinToggle(bid, self.group);
    self.pins = SLRadialPins(self.group);
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}

@end

#pragma mark - 底角应用（列表 / 分组 / 生效位置 / 排序）

@interface SLRadialAppsController : UITableViewController
@property (nonatomic, assign) NSInteger group;     // 1 默认组 / 2 第二组
@property (nonatomic, strong) NSArray<NSString *> *pins;
@end

@implementation SLRadialAppsController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"底角应用";
    self.tableView.rowHeight = 56.0;   // v0.1.133：容纳 28pt 图标
    self.group = 1;
    self.pins = SLRadialPins(self.group);
    self.navigationItem.rightBarButtonItem = self.editButtonItem;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.pins = SLRadialPins(self.group);
    [self.tableView reloadData];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    [self.tableView setEditing:editing animated:animated];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;   // 编辑分组 / 生效位置 / 列表 + 添加
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"编辑分组";
    if (section == 1) return @"生效位置（第二组）";
    return self.group == 2 ? @"第二组（最多 7 项）" : @"默认组（最多 7 项）";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"最多添加七项，点右上角「编辑」后可拖动排序、左滑删除；第二组只在「生效位置」所选的底角出现，同一项不能同时在两组。";
    if (section == 1) return @"选择第二组在哪个底角生效；选「禁用」时两侧都用默认组。";
    if (section == 2) return self.pins.count == 0 ? @"未固定快捷项，菜单中仅显示“更多”。" : nil;
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    if (section == 1) return 1;
    return (NSInteger)self.pins.count + 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"SLRadialAppsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.imageView.image = nil;   // v0.1.133：复用前清掉上一行图标
    cell.textLabel.textColor = [UIColor labelColor];

    if (indexPath.section == 0) {
        NSInteger g = indexPath.row + 1;
        cell.textLabel.text = g == 2 ? @"第二组" : @"默认组";
        cell.imageView.image = SLSettingsGlyph(g == 2 ? @"square.grid.2x2" : @"square.grid.2x2.fill",
                                               g == 2 ? [UIColor systemPurpleColor] : [UIColor systemBlueColor]);
        cell.detailTextLabel.text = g == 2 ? @"可单独指定生效底角" : @"两侧底角都使用（除第二组生效的那一侧）";
        cell.accessoryType = (self.group == g) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return cell;
    }
    if (indexPath.section == 1) {
        cell.textLabel.text = @"生效位置";
        cell.imageView.image = SLSettingsGlyph(@"mappin.and.ellipse", [UIColor systemOrangeColor]);
        cell.detailTextLabel.text = SLRadialGroup2SideTitle();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.row == (NSInteger)self.pins.count) {
        cell.textLabel.text = @"添加应用";
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.imageView.image = SLSettingsGlyph(@"plus.circle.fill", [UIColor systemBlueColor]);
        cell.detailTextLabel.text = nil;
        return cell;
    }
    NSString *bid = self.pins[indexPath.row];
    cell.imageView.image = SLAppRowIcon(bid, @"app", [UIColor systemBlueColor]);
    cell.textLabel.text = SLAppNameForBundleId(bid) ?: bid;
    cell.detailTextLabel.text = bid;
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 2 && indexPath.row < (NSInteger)self.pins.count;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)source toIndexPath:(NSIndexPath *)destination {
    NSMutableArray<NSString *> *pins = [self.pins mutableCopy];
    if (source.row >= (NSInteger)pins.count) return;
    NSString *bid = pins[source.row];
    [pins removeObjectAtIndex:source.row];
    NSInteger dst = MIN(destination.row, (NSInteger)pins.count);
    [pins insertObject:bid atIndex:dst];
    self.pins = pins;
    SLRadialPinSet(pins, self.group);
    SLLog(@"[radial] 底角应用(组%ld) 排序 ⇒ %@", (long)self.group, [pins componentsJoinedByString:@","]);
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 2 && indexPath.row < (NSInteger)self.pins.count;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 2 && indexPath.row < (NSInteger)self.pins.count) {
        return UITableViewCellEditingStyleDelete;
    }
    return UITableViewCellEditingStyleNone;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style != UITableViewCellEditingStyleDelete) return;
    if (indexPath.section != 2 || indexPath.row >= (NSInteger)self.pins.count) return;
    NSMutableArray<NSString *> *pins = [self.pins mutableCopy];
    NSString *bid = pins[indexPath.row];
    [pins removeObjectAtIndex:indexPath.row];
    self.pins = pins;
    SLRadialPinSet(pins, self.group);
    SLLog(@"[radial] 底角应用(组%ld) 移除 %@", (long)self.group, bid);
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        self.group = indexPath.row + 1;
        self.pins = SLRadialPins(self.group);
        [self.tableView reloadData];
        return;
    }
    if (indexPath.section == 1) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"第二组生效位置"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSString *> *opts = @[ @"禁用", @"左侧", @"右侧" ];
        for (NSInteger i = 0; i < (NSInteger)opts.count; i++) {
            NSString *t = (SLRadialGroup2Side() == i) ? [@"✓ " stringByAppendingString:opts[i]] : opts[i];
            NSInteger side = i;
            [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                SLSetRadialGroup2Side(side);
                SLLog(@"[radial] 第二组生效位置 ⇒ %@", SLRadialGroup2SideTitle());
                [self.tableView reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if (indexPath.row == (NSInteger)self.pins.count) {
        SLRadialAppPickController *pick = [[SLRadialAppPickController alloc] initWithStyle:UITableViewStylePlain];
        pick.group = self.group;
        [self.navigationController pushViewController:pick animated:YES];
        return;
    }
}

@end

#pragma mark - 底角手势主页（8 项，与 Free 的 RadialSettingsScreen 一致）

@interface SLRadialSettingsController : UITableViewController
@property (nonatomic, strong) NSArray<NSString *> *titles;
@property (nonatomic, strong) NSArray<NSString *> *keys;
@end

@implementation SLRadialSettingsController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"底角手势";
    self.tableView.rowHeight = 60.0;
    self.titles = @[ @"启用交互", @"保持挂起", @"底角应用", @"隐藏更多",
                     @"触发位置", @"识别范围", @"场景屏蔽", @"外观细节" ];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.titles.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"左右下角沿屏幕直角斜向拉出 ⇒ 扇形菜单；关掉「启用交互」后底角手势全部停用，配置保留。";
}

- (NSString *)sideTitle {
    switch (SLCornerSideMode()) {
        case 1: return @"仅左下角";
        case 2: return @"仅右下角";
        default: return @"左右下角";
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger row = indexPath.row;
    NSString *title = self.titles[row];
    // v0.1.133：8 行各配一个符号图标（颜色按功能分组）
    NSArray<NSString *> *symbols = @[ @"power", @"pause.circle", @"square.grid.2x2", @"ellipsis.circle",
                                      @"mappin.and.ellipse", @"scope", @"moon", @"paintbrush" ];
    NSArray<UIColor *> *tints = @[ [UIColor systemGreenColor], [UIColor systemTealColor], [UIColor systemBlueColor],
                                   [UIColor systemGrayColor], [UIColor systemOrangeColor], [UIColor systemPurpleColor],
                                   [UIColor systemIndigoColor], [UIColor systemPinkColor] ];
    UIImage *glyph = (row < (NSInteger)symbols.count) ? SLSettingsGlyph(symbols[row], tints[row]) : nil;
    BOOL isSwitch = (row == 0 || row == 1 || row == 3);
    if (isSwitch) {
        static NSString *sid = @"SLRadialSwitchCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:sid];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:sid];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISwitch *sw = [[UISwitch alloc] init];
            [sw addTarget:self action:@selector(swChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
        }
        cell.imageView.image = glyph;
        cell.textLabel.text = title;
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        UISwitch *sw = (UISwitch *)cell.accessoryView;
        sw.tag = row;
        if (row == 0) {
            sw.on = SLRadialEnabled();
            cell.detailTextLabel.text = @"关闭后底角手势全部停用";
        } else if (row == 1) {
            sw.on = SLRadialKeepOpen();
            cell.detailTextLabel.text = @"松手保持菜单，可以继续滑动点选应用";
        } else {
            sw.on = SLRadialHideMore();
            cell.detailTextLabel.text = @"圆盘里不再显示「更多」入口，最多只保留 7 个应用格";
        }
        return cell;
    }
    static NSString *aid = @"SLRadialEntryCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:aid];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:aid];
    cell.imageView.image = glyph;
    cell.textLabel.text = title;
    cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (row == 2) {
        NSInteger n = (NSInteger)SLRadialPins(1).count;
        cell.detailTextLabel.text = n == 0 ? @"未固定快捷项，菜单中仅显示“更多”"
                                           : [NSString stringWithFormat:@"默认组已固定 %ld 项 · 第二组：%@", (long)n, SLRadialGroup2SideTitle()];
    } else if (row == 4) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"当前：%@", [self sideTitle]];
    } else if (row == 5) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"触发范围 %.0fpt · 命中范围 %.0fpt", SLCornerTriggerRange(), SLRadialHitRange()];
    } else if (row == 6) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"横屏%@ · 游戏模式%@ · 拉起键盘%@",
                                     SLPauseInLandscape() ? @"屏蔽" : @"不屏蔽",
                                     SLPauseInGameMode() ? @"屏蔽" : @"不屏蔽",
                                     SLPauseInKeyboard() ? @"屏蔽" : @"不屏蔽"];
    } else {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"图标 %.0f · 菜单 %.0f%% · 遮罩 %ld · 时长 %.0f/%.0fms",
                                     SLRadialIconSize(), SLRadialRadiusPercent(), (long)SLRadialBackdropLevel(),
                                     SLRadialExpandMs(), SLRadialRetractMs()];
    }
    return cell;
}

- (void)swChanged:(UISwitch *)sw {
    NSInteger row = sw.tag;
    if (row == 0) {
        SLSetSettingBool(@"arcGesture", sw.isOn);
        SLLog(@"[radial] 启用交互 ⇒ %@", sw.isOn ? @"开" : @"关");
        [self.tableView reloadData];
    } else if (row == 1) {
        SLSetSettingBool(@"keepOpen", sw.isOn);
        SLLog(@"[radial] 保持挂起 ⇒ %@", sw.isOn ? @"开" : @"关");
    } else if (row == 3) {
        SLSetSettingBool(@"hideMore", sw.isOn);
        SLLog(@"[radial] 隐藏更多 ⇒ %@", sw.isOn ? @"开" : @"关");
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger row = indexPath.row;
    if (row == 0 || row == 1 || row == 3) return;
    if (row == 2) {
        [self.navigationController pushViewController:[[SLRadialAppsController alloc] initWithStyle:UITableViewStyleGrouped]
                                            animated:YES];
        return;
    }
    if (row == 4) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"触发位置"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSString *> *opts = @[ @"左右下角", @"仅左下角", @"仅右下角" ];
        for (NSInteger i = 0; i < (NSInteger)opts.count; i++) {
            NSString *t = (SLCornerSideMode() == i) ? [@"✓ " stringByAppendingString:opts[i]] : opts[i];
            NSInteger mode = i;
            [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                SLSetCornerSideMode(mode);
                SLLog(@"[radial] 触发位置 ⇒ %@", opts[mode]);
                [self.tableView reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if (row == 5) {
        SLSliderListController *vc = [[SLSliderListController alloc] initWithStyle:UITableViewStyleGrouped];
        vc.pageTitle = @"识别范围";
        vc.footer = @"触发范围：底部两角的手势识别区域（圆心在屏幕直角、半径即该值的四分之一圆）。命中范围：以菜单原点为圆心、菜单半径 ± 该值的环带内就算命中。";
        SLSliderRow *trigger = [[SLSliderRow alloc] init];
        trigger.title = @"触发范围";
        trigger.iconName = @"scope";                                  // v0.1.133
        trigger.iconTint = [UIColor systemPurpleColor];
        trigger.subtitle = @"调整底部两角的手势识别区域大小";
        trigger.minValue = 24.0;
        trigger.maxValue = 160.0;
        trigger.getter = ^double { return (double)SLCornerTriggerRange(); };
        trigger.setter = ^(double v) { SLSetSettingString(@"cornerRange", [NSString stringWithFormat:@"%.0f", v]); };
        trigger.formatter = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f pt", v]; };
        SLSliderRow *hit = [[SLSliderRow alloc] init];
        hit.title = @"命中范围";
        hit.iconName = @"target";                                     // v0.1.133
        hit.iconTint = [UIColor systemOrangeColor];
        hit.subtitle = @"调整菜单中手指与图标的命中半径";
        hit.minValue = 40.0;
        hit.maxValue = 220.0;
        hit.getter = ^double { return (double)SLRadialHitRange(); };
        hit.setter = ^(double v) { SLSetSettingString(@"hitRange", [NSString stringWithFormat:@"%.0f", v]); };
        hit.formatter = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f pt", v]; };
        vc.rows = @[ trigger, hit ];
        // v0.1.89：表头放实时示意图 —— 蓝＝触发区四分之一圆、橙＝命中环带、圆点＝菜单终态图标落位；
        // 滑条一动就 refresh 重画，点一下弹全屏 1:1 实际尺寸预览。
        // v0.1.90：进这个页面时把同一套范围**直接画在真实屏幕角落**（1:1、不挡触摸、随滑条实时重画）。
        SLRadialRangePreviewView *pv = [[SLRadialRangePreviewView alloc]
            initWithFrame:CGRectMake(0.0, 0.0, UIScreen.mainScreen.bounds.size.width, 168.0)];
        __weak SLSliderListController *weakVC = vc;
        __weak SLRadialRangePreviewView *weakPV = pv;
        pv.tapHandler = ^{
            SLSliderListController *svc = weakVC;
            if (!svc) return;
            SLLog(@"[settings] 打开识别范围全屏预览 触发=%.0f 命中=%.0f",
                  SLCornerTriggerRange(), SLRadialHitRange());
            // 全屏预览自己就是 1:1，先把真实角落叠加层收起来，免得两层叠着画
            [[SLRadialCornerOverlay shared] hide];
            SLRadialFullPreviewController *pc = [[SLRadialFullPreviewController alloc] init];
            pc.modalPresentationStyle = UIModalPresentationOverFullScreen;
            pc.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
            __weak SLSliderListController *weakPage = svc;
            pc.onClosed = ^{
                if (weakPage && weakPage.isViewLoaded && weakPage.navigationController.topViewController == weakPage) {
                    [[SLRadialCornerOverlay shared] show];
                }
            };
            [svc presentViewController:pc animated:YES completion:nil];
        };
        vc.onChange = ^(NSInteger changedRow) {
            (void)changedRow;
            [weakPV refresh];                              // 表头缩略示意图
            [[SLRadialCornerOverlay shared] refresh];      // 真实屏幕角落 1:1 叠加层
        };
        vc.headerView = pv;
        vc.showCornerOverlay = YES;
        [self.navigationController pushViewController:vc animated:YES];
        SLLog(@"[settings] 识别范围页 表头示意图已挂载（点表头弹全屏 1:1 预览）+ 真实角落叠加层随页显示");
        return;
    }
    if (row == 6) {
        SLSwitchListController *vc = [[SLSwitchListController alloc] initWithStyle:UITableViewStyleGrouped];
        vc.pageTitle = @"场景屏蔽";
        vc.footer = @"命中以下场景时暂停底角手势（其它时候照常）。iOS 没有系统级「游戏模式」开关，该项先保留，暂不生效。";
        SLSwitchRow *land = [[SLSwitchRow alloc] init];
        land.title = @"横屏模式";
        land.iconName = @"arrow.left.and.right";                      // v0.1.133
        land.iconTint = [UIColor systemOrangeColor];
        land.subtitle = @"横屏时暂停底角手势";
        land.getter = ^BOOL { return SLPauseInLandscape(); };
        land.setter = ^(BOOL on) { SLSetPauseInLandscape(on); };
        SLSwitchRow *game = [[SLSwitchRow alloc] init];
        game.title = @"游戏模式";
        game.iconName = @"gamecontroller";                            // v0.1.133
        game.iconTint = [UIColor systemGreenColor];
        game.subtitle = @"游戏模式下暂停（iOS 无系统游戏模式，暂不生效）";
        game.getter = ^BOOL { return SLPauseInGameMode(); };
        game.setter = ^(BOOL on) { SLSetPauseInGameMode(on); };
        SLSwitchRow *kb = [[SLSwitchRow alloc] init];
        kb.title = @"拉起键盘";
        kb.iconName = @"keyboard";                                    // v0.1.133
        kb.iconTint = [UIColor systemTealColor];
        kb.subtitle = @"键盘弹出时暂停底角手势";
        kb.getter = ^BOOL { return SLPauseInKeyboard(); };
        kb.setter = ^(BOOL on) { SLSetPauseInKeyboard(on); };
        vc.rows = @[ land, game, kb ];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    // 外观细节
    SLSliderListController *vc = [[SLSliderListController alloc] initWithStyle:UITableViewStyleGrouped];
    vc.pageTitle = @"外观细节";
    vc.footer = @"图标大小 / 菜单大小 / 背景遮罩 / 展开收回时长；「选中特效」在下一级页面。";
    SLSliderRow *icon = [[SLSliderRow alloc] init];
    icon.title = @"图标大小";
    icon.iconName = @"app";                                           // v0.1.133
    icon.iconTint = [UIColor systemBlueColor];
    icon.subtitle = @"菜单与面板内图标的基准直径";
    icon.minValue = 32.0;
    icon.maxValue = 56.0;
    icon.getter = ^double { return (double)SLRadialIconSize(); };
    icon.setter = ^(double v) { SLSetSettingString(@"iconSize", [NSString stringWithFormat:@"%.0f", v]); };
    icon.formatter = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f pt", v]; };
    SLSliderRow *radius = [[SLSliderRow alloc] init];
    radius.title = @"菜单大小";
    radius.iconName = @"arrow.up.left.and.arrow.down.right";          // v0.1.133
    radius.iconTint = [UIColor systemBlueColor];
    radius.subtitle = @"同时放大或缩小左右两侧菜单半径（100 为默认）";
    radius.minValue = 70.0;
    radius.maxValue = 140.0;
    radius.getter = ^double { return (double)SLRadialRadiusPercent(); };
    radius.setter = ^(double v) { SLSetSettingString(@"radiusPercent", [NSString stringWithFormat:@"%.0f", v]); };
    radius.formatter = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f%%", v]; };
    SLSliderRow *backdrop = [[SLSliderRow alloc] init];
    backdrop.title = @"背景遮罩";
    backdrop.iconName = @"circle.lefthalf.filled";                    // v0.1.133
    backdrop.iconTint = [UIColor systemIndigoColor];
    backdrop.subtitle = @"向左压暗，向右系统模糊，0 为不处理";
    backdrop.minValue = -100.0;
    backdrop.maxValue = 100.0;
    backdrop.getter = ^double { return (double)SLRadialBackdropLevel(); };
    backdrop.setter = ^(double v) { SLSetSettingString(@"backdrop", [NSString stringWithFormat:@"%.0f", v]); };
    backdrop.formatter = ^NSString *(double v) {
        if (v < -0.5) return [NSString stringWithFormat:@"压暗 %.0f", -v];
        if (v > 0.5) return [NSString stringWithFormat:@"模糊 %.0f", v];
        return @"关";
    };
    SLSliderRow *expand = [[SLSliderRow alloc] init];
    expand.title = @"展开时长";
    expand.iconName = @"arrow.up.right.circle";                       // v0.1.133
    expand.iconTint = [UIColor systemGreenColor];
    expand.subtitle = @"菜单铺开的动画时长，背景压暗与模糊也按它渐变";
    expand.minValue = 100.0;
    expand.maxValue = 1000.0;
    expand.getter = ^double { return (double)SLRadialExpandMs(); };
    expand.setter = ^(double v) { SLSetSettingString(@"expandMs", [NSString stringWithFormat:@"%.0f", v]); };
    expand.formatter = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f ms", v]; };
    SLSliderRow *retract = [[SLSliderRow alloc] init];
    retract.title = @"收回时长";
    retract.iconName = @"arrow.down.left.circle";                     // v0.1.133
    retract.iconTint = [UIColor systemRedColor];
    retract.subtitle = @"松手或选中目标后收起的动画时长";
    retract.minValue = 100.0;
    retract.maxValue = 1000.0;
    retract.getter = ^double { return (double)SLRadialRetractMs(); };
    retract.setter = ^(double v) { SLSetSettingString(@"retractMs", [NSString stringWithFormat:@"%.0f", v]); };
    retract.formatter = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f ms", v]; };
    vc.rows = @[ icon, radius, backdrop, expand, retract ];
    [self.navigationController pushViewController:vc animated:YES];
    // 「选中特效」入口挂在导航栏右侧
    UIButton *fx = [UIButton buttonWithType:UIButtonTypeSystem];
    [fx setTitle:@"选中特效 ›" forState:UIControlStateNormal];
    fx.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    fx.frame = CGRectMake(0, 0, 96.0, 32.0);
    [fx addTarget:self action:@selector(openShimmerPage) forControlEvents:UIControlEventTouchUpInside];
    vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:fx];
}

- (void)openShimmerPage {
    // 「选中特效」页：表头 = 启用特效开关，下面 8 条参数滑条（与 Free 的 RadialShimmerScreen 一致）
    SLSliderListController *sv = [[SLSliderListController alloc] initWithStyle:UITableViewStyleGrouped];
    sv.pageTitle = @"选中特效";
    sv.footer = @"流光：选中项外沿的常亮光圈 + 流星尾迹 + 星头；关掉「启用特效」只停动效，选中放大/外顶照旧。";
    NSMutableArray<SLSliderRow *> *srows = [NSMutableArray array];
    for (NSInteger f = 0; f < SLShimmerFieldCount; f++) {
        SLShimmerField field = (SLShimmerField)f;
        SLSliderRow *r = [[SLSliderRow alloc] init];
        r.title = SLShimmerTitle(field);
        r.iconName = @"sparkles";                                      // v0.1.133
        r.iconTint = [UIColor systemPinkColor];
        r.minValue = (double)SLShimmerMin(field);
        r.maxValue = (double)SLShimmerMax(field);
        switch (field) {
            case SLShimmerSpeed: r.subtitle = @"高光绕图标旋转的速度（度/秒），0 为不旋转"; break;
            case SLShimmerArcAlpha: r.subtitle = @"高光弧的峰值不透明度（百分比）"; break;
            case SLShimmerArcWidth: r.subtitle = @"高光弧的粗细，100 约等于一个图标内边距"; break;
            case SLShimmerArcGap: r.subtitle = @"高光弧离图标外沿的距离，越大越外扩"; break;
            case SLShimmerGlowAlpha: r.subtitle = @"图标四周柔光的峰值不透明度（百分比）"; break;
            case SLShimmerGlowRadius: r.subtitle = @"柔光的扩散范围（图标直径的百分比）"; break;
            case SLShimmerSelectScale: r.subtitle = @"选中时图标放大的比例，0 不放大"; break;
            default: r.subtitle = @"选中格沿半径向外顶出的比例（0 为不顶）"; break;
        }
        r.getter = ^double { return (double)SLShimmerValue(field); };
        r.setter = ^(double v) { SLSetShimmerValue(field, (NSInteger)v); };
        if (field == SLShimmerSpeed) {
            r.formatter = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f°/s", v]; };
        } else {
            r.formatter = ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f%%", v]; };
        }
        [srows addObject:r];
    }
    sv.rows = srows;
    [self.navigationController pushViewController:sv animated:YES];

    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = SLRadialShimmerEnabled();
    sw.tag = 9001;
    [sw addTarget:self action:@selector(shimmerSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 56.0)];
    // v0.1.133：表头也带图标，与下面的滑条行动齐
    UIImageView *glyph = [[UIImageView alloc] initWithFrame:CGRectMake(16.0, 14.0, 28.0, 28.0)];
    glyph.image = SLSettingsGlyph(@"sparkles", [UIColor systemPinkColor]);
    [header addSubview:glyph];
    UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(56.0, 0, MAX(120.0, header.bounds.size.width - 136.0), 56.0)];
    lab.text = @"启用特效";
    lab.font = [UIFont systemFontOfSize:16.0];
    [header addSubview:lab];
    sw.frame = CGRectMake(header.bounds.size.width - 16.0 - 51.0, 13.0, 51.0, 31.0);
    [header addSubview:sw];
    sv.tableView.tableHeaderView = header;
}

- (void)shimmerSwitchChanged:(UISwitch *)sw {
    SLSetSettingBool(@"shimmer", sw.isOn);
    SLLog(@"[radial] 启用特效 ⇒ %@", sw.isOn ? @"开" : @"关");
}

@end

#pragma mark - 对外入口

@implementation SLRadialSettings

+ (UIViewController *)rootController {
    return [[SLRadialSettingsController alloc] initWithStyle:UITableViewStyleGrouped];
}

@end
