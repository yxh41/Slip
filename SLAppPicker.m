#import "SLAppPicker.h"
#import "SLConfig.h"
#import "SLWindow.h"
#import "SLAppSettings.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - 网格单元（v0.1.130）

/// 启动台式图标格：56pt 圆角 App 图标 + 下方 11pt 名称；v0.1.131 起已收藏的用「玻璃光环」标
/// （图标外 1.5pt 细描边、与图标留 2.5pt 间隙，不占图标本体、不挡视线；取消靠长按）。
/// 取不到图标时退回「首字占位块」，不画空白格。
@interface SLAppGridCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *glyphLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIView *ringView;      // v0.1.131：收藏光环（图标外细描边）
@property (nonatomic, assign) CGFloat iconSide;
- (void)configureName:(NSString *)name icon:(UIImage *)icon favorite:(BOOL)favorite;
@end

@implementation SLAppGridCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.clipsToBounds = NO;

    _ringView = [[UIView alloc] initWithFrame:CGRectZero];
    _ringView.backgroundColor = [UIColor clearColor];
    _ringView.userInteractionEnabled = NO;
    _ringView.layer.borderWidth = 1.5;
    _ringView.layer.cornerCurve = kCACornerCurveContinuous;
    _ringView.hidden = YES;
    [self.contentView addSubview:_ringView];

    _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.layer.cornerCurve = kCACornerCurveContinuous;
    _iconView.layer.masksToBounds = YES;
    [self.contentView addSubview:_iconView];

    _glyphLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _glyphLabel.textAlignment = NSTextAlignmentCenter;
    _glyphLabel.textColor = [UIColor labelColor];
    _glyphLabel.hidden = YES;
    [self.contentView addSubview:_glyphLabel];

    _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _nameLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
    _nameLabel.textAlignment = NSTextAlignmentCenter;
    _nameLabel.textColor = [UIColor labelColor];
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_nameLabel];

    return self;
}

- (void)configureName:(NSString *)name icon:(UIImage *)icon favorite:(BOOL)favorite {
    self.nameLabel.text = name;
    if (icon) {
        self.iconView.image = icon;
        self.iconView.backgroundColor = [UIColor clearColor];
        self.glyphLabel.hidden = YES;
    } else {
        self.iconView.image = nil;
        self.iconView.backgroundColor = [UIColor tertiarySystemFillColor];
        self.glyphLabel.hidden = NO;
        self.glyphLabel.text = (name.length > 0) ? [name substringToIndex:1] : @"?";
    }
    self.ringView.hidden = !favorite;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat side = (self.iconSide > 0.0) ? self.iconSide : MIN(MAX(w - 8.0, 32.0), 58.0);
    CGRect iconFrame = CGRectMake(round((w - side) / 2.0), 2.0, side, side);
    self.iconView.frame = iconFrame;
    self.iconView.layer.cornerRadius = round(side * 0.225);
    self.glyphLabel.frame = iconFrame;
    self.glyphLabel.layer.cornerRadius = round(side * 0.225);
    self.glyphLabel.layer.masksToBounds = YES;
    self.glyphLabel.layer.cornerCurve = kCACornerCurveContinuous;
    self.glyphLabel.font = [UIFont systemFontOfSize:round(side * 0.40) weight:UIFontWeightMedium];
    self.nameLabel.frame = CGRectMake(0.0, CGRectGetMaxY(iconFrame) + 4.0, w, 14.0);
    // v0.1.131：收藏光环 —— 图标外扩 2.5pt 的 1.5pt 描边，圆角跟着放大同一数值
    self.ringView.frame = CGRectInset(iconFrame, -2.5, -2.5);
    self.ringView.layer.cornerRadius = self.iconView.layer.cornerRadius + 2.5;
    self.ringView.layer.borderColor = [UIColor labelColor].CGColor;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.10 delay:0.0
                        options:(UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
        self.contentView.transform = highlighted ? CGAffineTransformMakeScale(0.90, 0.90) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

#pragma mark - 网格内容控制器（v0.1.130）

/// 弹窗内容：标题行 + 胶囊搜索 + 分段（收藏 / 最近 / 全部）+ 4 列（真横屏按宽度自动 6~7 列）图标网格。
/// 全手写 frame 布局（不用 autolayout：SpringBoard 里更稳），几何全部走逻辑画布坐标。
@interface SLAppGridController : UIViewController <UICollectionViewDataSource, UICollectionViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *allApps;
@property (nonatomic, strong) NSArray<NSString *> *favorites;
@property (nonatomic, strong) NSArray<NSString *> *recent;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *nameCache;
@property (nonatomic, strong) NSArray<NSDictionary *> *items;
@property (nonatomic, assign) NSInteger segment;          // 0 收藏 / 1 最近 / 2 全部
@property (nonatomic, copy) NSString *keyword;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, strong) UIView *searchBox;
@property (nonatomic, strong) UIImageView *searchIcon;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UISegmentedControl *segmented;
@property (nonatomic, strong) UICollectionView *grid;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, assign) NSInteger columns;
@property (nonatomic, assign) CGFloat iconSide;
@property (nonatomic, copy) NSString *titleText;   // v0.1.168：替换上分屏等场景覆写标题
@property (nonatomic, assign) BOOL halfChooser;       // v0.1.196：替换分屏 App 时显示「上半/下半」分段
@property (nonatomic, assign) NSInteger halfInitial;  // v0.1.196：分段初始选中（0 上 / 1 下）
@property (nonatomic, strong) UISegmentedControl *halfSegmented;
@property (nonatomic, copy) void (^onClose)(void);
@property (nonatomic, copy) void (^onSettings)(void);
@property (nonatomic, copy) void (^onOpenApp)(NSString *bid, NSString *name, CGPoint centerInGrid, CGFloat iconSide);
@end

@implementation SLAppGridController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.view.clipsToBounds = YES;

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = (self.titleText.length > 0) ? self.titleText : @"打开到轻窗";
    _titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    _titleLabel.textColor = [UIColor labelColor];
    [self.view addSubview:_titleLabel];

    _closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_closeButton setTitle:@"✕" forState:UIControlStateNormal];
    [_closeButton setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
    _closeButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    _closeButton.backgroundColor = [UIColor tertiarySystemFillColor];
    _closeButton.layer.cornerRadius = 14.0;
    _closeButton.layer.cornerCurve = kCACornerCurveContinuous;
    [_closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_closeButton];

    _settingsButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_settingsButton setTitle:@"设置" forState:UIControlStateNormal];
    [_settingsButton setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
    _settingsButton.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    _settingsButton.backgroundColor = [UIColor tertiarySystemFillColor];
    _settingsButton.layer.cornerRadius = 14.0;
    _settingsButton.layer.cornerCurve = kCACornerCurveContinuous;
    [_settingsButton addTarget:self action:@selector(settingsTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_settingsButton];

    _searchBox = [[UIView alloc] initWithFrame:CGRectZero];
    _searchBox.backgroundColor = [UIColor secondarySystemFillColor];
    _searchBox.layer.cornerRadius = 17.0;
    _searchBox.layer.cornerCurve = kCACornerCurveContinuous;
    [self.view addSubview:_searchBox];

    _searchIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
    UIImage *mag = nil;
    if ([UIImage respondsToSelector:@selector(systemImageNamed:)]) {
        mag = [UIImage systemImageNamed:@"magnifyingglass"];
    }
    _searchIcon.image = mag;
    _searchIcon.tintColor = [UIColor tertiaryLabelColor];
    _searchIcon.contentMode = UIViewContentModeScaleAspectFit;
    [_searchBox addSubview:_searchIcon];

    _searchField = [[UITextField alloc] initWithFrame:CGRectZero];
    _searchField.borderStyle = UITextBorderStyleNone;
    _searchField.backgroundColor = [UIColor clearColor];
    _searchField.font = [UIFont systemFontOfSize:13.0];
    _searchField.textColor = [UIColor labelColor];
    _searchField.attributedPlaceholder =
        [[NSAttributedString alloc] initWithString:@"搜索 App"
                                        attributes:@{ NSForegroundColorAttributeName: [UIColor tertiaryLabelColor] }];
    _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
    _searchField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _searchField.spellCheckingType = UITextSpellCheckingTypeNo;
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.delegate = self;
    [_searchField addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
    [_searchBox addSubview:_searchField];

    _segmented = [[UISegmentedControl alloc] initWithItems:@[ @"收藏", @"最近", @"全部" ]];
    _segmented.selectedSegmentIndex = 2;
    self.segment = 2;   // v0.1.132：数据源分段必须跟控件一致（原 ivar 默认 0 ⇒ 刚打开显示成收藏列表）
    _segmented.apportionsSegmentWidthsByContent = NO;
    if (@available(iOS 13.0, *)) {
        _segmented.selectedSegmentTintColor = [UIColor labelColor];
        [_segmented setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor secondaryLabelColor],
                                              NSFontAttributeName: [UIFont systemFontOfSize:12.0] }
                                  forState:UIControlStateNormal];
        [_segmented setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor systemBackgroundColor],
                                              NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium] }
                                  forState:UIControlStateSelected];
    }
    [_segmented addTarget:self action:@selector(segmentChanged) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_segmented];

    if (self.halfChooser) {
        _halfSegmented = [[UISegmentedControl alloc] initWithItems:@[ @"上半", @"下半" ]];
        _halfSegmented.selectedSegmentIndex = (self.halfInitial == 1) ? 1 : 0;
        _halfSegmented.apportionsSegmentWidthsByContent = NO;
        if (@available(iOS 13.0, *)) {
            _halfSegmented.selectedSegmentTintColor = [UIColor labelColor];
            [_halfSegmented setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor secondaryLabelColor],
                                                      NSFontAttributeName: [UIFont systemFontOfSize:12.0] }
                                          forState:UIControlStateNormal];
            [_halfSegmented setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor systemBackgroundColor],
                                                      NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium] }
                                          forState:UIControlStateSelected];
        }
        [_halfSegmented addTarget:self action:@selector(halfChanged) forControlEvents:UIControlEventValueChanged];
        [self.view addSubview:_halfSegmented];
    }

    UICollectionViewFlowLayout *fl = [[UICollectionViewFlowLayout alloc] init];
    fl.minimumInteritemSpacing = 6.0;
    fl.minimumLineSpacing = 8.0;
    fl.sectionInset = UIEdgeInsetsMake(4.0, 2.0, 12.0, 2.0);
    fl.scrollDirection = UICollectionViewScrollDirectionVertical;
    _grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:fl];
    _grid.backgroundColor = [UIColor clearColor];
    _grid.alwaysBounceVertical = YES;
    _grid.showsVerticalScrollIndicator = YES;
    _grid.indicatorStyle = UIScrollViewIndicatorStyleDefault;
    _grid.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _grid.dataSource = self;
    _grid.delegate = self;
    [_grid registerClass:[SLAppGridCell class] forCellWithReuseIdentifier:@"SLAppGridCell"];
    [self.view addSubview:_grid];

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(gridLongPress:)];
    lp.minimumPressDuration = 0.35;
    [_grid addGestureRecognizer:lp];

    _emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptyLabel.numberOfLines = 0;
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.font = [UIFont systemFontOfSize:12.5];
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    _emptyLabel.hidden = YES;
    [self.view addSubview:_emptyLabel];

    _hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _hintLabel.text = @"长按图标收藏，再长按取消";
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    _hintLabel.font = [UIFont systemFontOfSize:11.0];
    _hintLabel.textColor = [UIColor tertiaryLabelColor];
    [self.view addSubview:_hintLabel];

    [self refreshLists];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutContent];
}

- (void)refreshLists {
    self.allApps = SLInstalledApps();
    self.favorites = SLFavorites();
    self.recent = SLRecentApps();
    NSMutableDictionary *cache = [NSMutableDictionary dictionary];
    for (NSDictionary *app in self.allApps) {
        NSString *bid = app[@"bid"];
        NSString *name = app[@"name"];
        if (bid.length > 0 && name.length > 0) cache[bid] = name;
    }
    self.nameCache = cache;
    [self rebuildItems];
}

- (NSDictionary *)appDictForBid:(NSString *)bid {
    if (bid.length == 0) return @{ @"bid": @"", @"name": @"" };
    NSString *name = self.nameCache[bid];
    if (name.length == 0) {
        name = SLAppNameForBundleId(bid) ?: bid;
        self.nameCache[bid] = name;
    }
    return @{ @"bid": bid, @"name": name };
}

- (void)rebuildItems {
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSString *kw = self.keyword;
    if (kw.length > 0) {
        // 搜索恒定扫「全部应用」，不局限当前分段
        for (NSDictionary *app in self.allApps) {
            NSString *name = app[@"name"] ?: @"";
            NSString *bid = app[@"bid"] ?: @"";
            if ([name localizedCaseInsensitiveContainsString:kw] ||
                [bid localizedCaseInsensitiveContainsString:kw]) {
                [out addObject:app];
            }
        }
    } else if (self.segment == 0) {
        for (NSString *bid in self.favorites) [out addObject:[self appDictForBid:bid]];
    } else if (self.segment == 1) {
        for (NSString *bid in self.recent) [out addObject:[self appDictForBid:bid]];
    } else {
        [out addObjectsFromArray:self.allApps];
    }
    self.items = out;
}

- (NSString *)segmentName {
    switch (self.segment) {
        case 0: return @"收藏";
        case 1: return @"最近";
        default: return @"全部";
    }
}

- (void)reloadGrid {
    // v0.1.132：以分段控件选中项为准（单一数据源），杜绝「选项卡在全部、内容是收藏」
    if (self.segmented) self.segment = self.segmented.selectedSegmentIndex;
    [self rebuildItems];
    [self.grid reloadData];
    [self updateEmptyState];
    [self layoutContent];
    SLLog(@"[picker] 网格 段=%ld 列=%ld 图标=%.0f 条目=%lu",
          (long)self.segment, (long)self.columns, self.iconSide, (unsigned long)self.items.count);
}

- (void)updateEmptyState {
    BOOL empty = (self.items.count == 0);
    self.grid.hidden = NO;
    self.emptyLabel.hidden = !empty;
    if (!empty) return;
    if (self.keyword.length > 0) {
        self.emptyLabel.text = [NSString stringWithFormat:@"没有找到“%@”\n换个关键词试试", self.keyword];
    } else if (self.segment == 0) {
        self.emptyLabel.text = @"还没有收藏的 App\n在「全部」里长按图标即可收藏";
    } else if (self.segment == 1) {
        self.emptyLabel.text = @"还没有打开记录\n打开过的 App 会排在这里";
    } else {
        self.emptyLabel.text = @"没有可用的 App";
    }
}

- (void)layoutContent {
    CGRect b = self.view.bounds;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    if (w < 1.0 || h < 1.0) return;
    CGFloat pad = 14.0;

    self.titleLabel.frame = CGRectMake(pad, 12.0, w - pad * 2.0 - 70.0, 28.0);
    CGFloat closeSide = 28.0;
    CGFloat setW = 44.0;
    self.closeButton.frame = CGRectMake(w - pad - closeSide, 12.0, closeSide, closeSide);
    self.settingsButton.frame = CGRectMake(CGRectGetMinX(self.closeButton.frame) - 6.0 - setW, 12.0, setW, closeSide);

    // v0.1.130：真横屏（面板很宽）把搜索框与分段并排一行，省出一整行给网格（多 1 行 = 7 个 App）
    BOOL wide = (w > h * 1.35);
    CGFloat y = 12.0 + 28.0 + 10.0;
    if (self.halfSegmented) {
        // v0.1.196：替换分屏 App —— 标题下加一行「上半 / 下半」选择器
        self.halfSegmented.frame = CGRectMake(pad, 12.0 + 28.0 + 4.0, MIN(180.0, w - pad * 2.0), 30.0);
        y += 34.0;
    }
    if (wide) {
        CGFloat segW = MIN(216.0, round(w * 0.40));
        self.segmented.frame = CGRectMake(w - pad - segW, y + 2.0, segW, 30.0);
        self.searchBox.frame = CGRectMake(pad, y, w - pad * 2.0 - segW - 10.0, 34.0);
        self.searchIcon.frame = CGRectMake(11.0, 9.0, 16.0, 16.0);
        self.searchField.frame = CGRectMake(32.0, 0.0, self.searchBox.bounds.size.width - 42.0, 34.0);
        y += 34.0 + 8.0;
    } else {
        self.searchBox.frame = CGRectMake(pad, y, w - pad * 2.0, 34.0);
        self.searchIcon.frame = CGRectMake(11.0, 9.0, 16.0, 16.0);
        self.searchField.frame = CGRectMake(32.0, 0.0, self.searchBox.bounds.size.width - 42.0, 34.0);
        y += 34.0 + 8.0;
        self.segmented.frame = CGRectMake(pad, y, w - pad * 2.0, 30.0);
        y += 30.0 + 6.0;
    }
    CGFloat hintH = 16.0;
    CGFloat gridTop = y;
    CGFloat gridBottom = h - 8.0 - hintH;
    CGFloat gridH = MAX(gridBottom - gridTop, 40.0);
    self.grid.frame = CGRectMake(pad - 2.0, gridTop, w - (pad - 2.0) * 2.0, gridH);
    self.hintLabel.frame = CGRectMake(pad, h - 8.0 - hintH, w - pad * 2.0, hintH);
    self.emptyLabel.frame = CGRectMake(pad, gridTop + MAX((gridH - 48.0) / 2.0, 0.0), w - pad * 2.0, 48.0);

    // 网格度量：按可用宽度决定列数（竖屏 4 列，真横屏 6~7 列），图标 58pt 上限
    CGFloat innerW = w - (pad - 2.0) * 2.0 - 4.0;
    CGFloat spacing = 6.0;
    NSInteger cols = (NSInteger)floor((innerW + spacing) / (76.0 + spacing));
    cols = MAX(4, MIN(7, cols));
    CGFloat itemW = floor((innerW - (cols - 1) * spacing) / cols);
    CGFloat side = MIN(58.0, itemW - 8.0);
    if (side < 30.0) side = 30.0;
    CGFloat itemH = side + 4.0 + 14.0 + 6.0;
    if (cols != self.columns || fabs(side - self.iconSide) > 0.5) {
        self.columns = cols;
        self.iconSide = side;
        UICollectionViewFlowLayout *fl = (UICollectionViewFlowLayout *)self.grid.collectionViewLayout;
        if ([fl isKindOfClass:[UICollectionViewFlowLayout class]]) {
            fl.itemSize = CGSizeMake(itemW, itemH);
            fl.minimumInteritemSpacing = spacing;
            fl.minimumLineSpacing = 8.0;
            [fl invalidateLayout];
            [self.grid reloadData];
        }
    }
}

#pragma mark 动作

- (void)closeTapped {
    if (self.onClose) self.onClose();
}

- (void)settingsTapped {
    SLLog(@"[picker] 设置入口");
    if (self.onSettings) self.onSettings();
}

- (void)segmentChanged {
    self.segment = self.segmented.selectedSegmentIndex;
    SLSlSelectionFeedback();
    [self reloadGrid];
    SLLog(@"[picker] 段切换 ⇒ %@ 条目=%lu", [self segmentName], (unsigned long)self.items.count);
}

/// v0.1.196：替换分屏 App 的「上半 / 下半」切换（只换目标半区，不重排网格）
- (void)halfChanged {
    SLSlSelectionFeedback();
    SLLog(@"[picker] 替换目标切到%@", (self.halfSegmented.selectedSegmentIndex == 1) ? @"下半" : @"上半");
}

- (void)searchChanged {
    NSString *kw = [self.searchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    self.keyword = kw ?: @"";
    if (kw.length > 0 && self.segment != 2) {
        self.segment = 2;
        self.segmented.selectedSegmentIndex = 2;
    }
    [self reloadGrid];
    if (kw.length > 0) SLLog(@"[picker] 搜索 “%@” 命中=%lu", kw, (unsigned long)self.items.count);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)toggleFavoriteForBid:(NSString *)bid {
    if (bid.length == 0) return;
    BOOL added = SLToggleFavorite(bid);
    SLSlSelectionFeedback();
    self.favorites = SLFavorites();
    SLLog(@"[picker] 收藏切换 %@ ⇒ %@", bid, added ? @"已收藏" : @"已取消");
    [self reloadGrid];
}

- (void)gridLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint p = [g locationInView:self.grid];
    NSIndexPath *ip = [self.grid indexPathForItemAtPoint:p];
    if (!ip || ip.item >= (NSInteger)self.items.count) return;
    NSString *bid = self.items[ip.item][@"bid"];
    SLLog(@"[picker] 长按收藏 %@", bid);
    [self toggleFavoriteForBid:bid];
}

#pragma mark UICollectionView

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.items.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    SLAppGridCell *cell = [cv dequeueReusableCellWithReuseIdentifier:@"SLAppGridCell" forIndexPath:indexPath];
    NSDictionary *app = (indexPath.item < (NSInteger)self.items.count) ? self.items[indexPath.item] : nil;
    NSString *bid = app[@"bid"] ?: @"";
    NSString *name = app[@"name"] ?: bid;
    cell.iconSide = self.iconSide;
    [cell configureName:name icon:SLAppIconForBundleId(bid) favorite:[self.favorites containsObject:bid]];
    return cell;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    [cv deselectItemAtIndexPath:indexPath animated:NO];
    if (indexPath.item >= (NSInteger)self.items.count) return;
    NSDictionary *app = self.items[indexPath.item];
    NSString *bid = app[@"bid"] ?: @"";
    NSString *name = app[@"name"] ?: bid;
    if (bid.length == 0) return;
    SLAppGridCell *cell = (SLAppGridCell *)[cv cellForItemAtIndexPath:indexPath];
    CGPoint center = CGPointZero;
    CGFloat side = self.iconSide;
    if ([cell isKindOfClass:[SLAppGridCell class]]) {
        center = [cell.iconView convertPoint:CGPointMake(CGRectGetMidX(cell.iconView.bounds),
                                                        CGRectGetMidY(cell.iconView.bounds))
                                       toView:self.view];
        side = cell.iconView.bounds.size.width;
    }
    if (self.onOpenApp) self.onOpenApp(bid, name, center, side);
}

@end

#pragma mark - 弹窗容器（v0.1.125 / v0.1.130）

/// 居中弹窗容器：根视图套逻辑画布（真横屏 844×390 自动旋转），
/// 毛玻璃遮罩 + 毛玻璃圆角面板；点遮罩 / ✕ / 下滑关闭；弹键盘时面板上移避让。
@interface SLAppPickerPopupController : UIViewController <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UIView *panelMaterial;   // 面板材质（毛玻璃视图或纯色兜底）
@property (nonatomic, strong) UIView *content;         // 网格内容视图（跟着面板 bounds 走）
@property (nonatomic, weak) UICollectionView *grid;    // 下滑关闭判定用（滚到顶才接管）
@property (nonatomic, strong) UIView *dim;             // 遮罩压暗层（v0.1.152：分屏占位时隐藏）
@property (nonatomic, strong) UIView *blur;            // 遮罩毛玻璃（同上）
@property (nonatomic, assign) CGRect panelRectOverride;   // v0.1.152：非零 ⇒ 面板铺在这个矩形里
@property (nonatomic, copy) void (^onBackdropTap)(void);
- (void)layoutPopup;
@end

@implementation SLAppPickerPopupController {
    CGFloat _dragOffset;
    CGFloat _kbShift;
    CGFloat _kbHeightLimit;   // v0.1.157：键盘弹出时面板高度上限（0 = 不限），压缩高度取代整体上移
    CGPoint _baseCenter;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.clipsToBounds = YES;

    // 遮罩：毛玻璃 + 轻微压暗（不是死黑）
    if (NSClassFromString(@"UIVisualEffectView")) {
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
        blur.frame = self.view.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        blur.userInteractionEnabled = NO;
        [self.view addSubview:blur];
        self.blur = blur;
    }
    UIView *dim = [[UIView alloc] initWithFrame:self.view.bounds];
    dim.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.22];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.userInteractionEnabled = NO;
    [self.view addSubview:dim];
    self.dim = dim;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped:)];
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panelPanned:)];
    pan.delegate = self;
    [self.view addGestureRecognizer:pan];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
                                                 name:UIKeyboardWillChangeFrameNotification object:nil];

    [self layoutPopup];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)isLandscapeCanvas {
    return self.view.bounds.size.width > self.view.bounds.size.height;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *win = self.view.window;
    CGSize ws = win ? win.bounds.size : SLDisplayPortraitSize();
    SLApplyDisplayLogicalOrientation(self.view, ws);
    [self layoutPopup];
}

- (void)layoutPopup {
    if (!self.panel) return;
    CGSize cs = self.view.bounds.size;
    if (cs.width < 1.0 || cs.height < 1.0) return;
    // v0.1.152：分屏占位 —— 面板就铺在指定矩形里（下方槽位），不居中、不留满屏遮罩
    CGRect ov = self.panelRectOverride;
    if (!CGRectIsEmpty(ov) && !CGRectIsNull(ov)) {
        CGFloat w = round(MAX(ov.size.width, 200.0));
        CGFloat h = round(MAX(ov.size.height, 180.0));
        // v0.1.167c：分屏占位模式下弹键盘同样避让 —— 面板整体上移到键盘上方（顶边贴安全区、高度压缩到键盘可用区），
        // 否则铺在下半屏槽位里的搜索框会被键盘盖住（早先这里直接 return，跳过了下面的 _kbHeightLimit 键盘适配）
        if (_kbHeightLimit > 0.0) h = MIN(h, MAX(_kbHeightLimit, 220.0));
        CGSize bs = CGSizeMake(w, h);
        if (!CGSizeEqualToSize(self.panel.bounds.size, bs)) self.panel.bounds = (CGRect){ CGPointZero, bs };
        if (self.panelMaterial && !CGRectEqualToRect(self.panelMaterial.frame, self.panel.bounds)) {
            self.panelMaterial.frame = self.panel.bounds;
        }
        if (self.content && !CGRectEqualToRect(self.content.frame, self.panel.bounds)) {
            self.content.frame = self.panel.bounds;
        }
        if (_kbHeightLimit > 0.0) {
            UIView *win = self.view.window;
            CGFloat topPad = MAX((win ? win.safeAreaInsets.top : 54.0) + 4.0, 54.0);
            self.panel.center = CGPointMake(round(CGRectGetMidX(ov)), round(topPad + h / 2.0));
        } else {
            self.panel.center = CGPointMake(round(CGRectGetMidX(ov)), round(CGRectGetMidY(ov)));
        }
        return;
    }
    BOOL landscape = cs.width > cs.height;
    CGFloat w, h;
    if (landscape) {
        w = MIN(cs.width - 32.0, 660.0);
        h = MIN(cs.height - 28.0, 366.0);
    } else {
        w = MIN(cs.width - 28.0, 372.0);
        h = MIN(cs.height - 110.0, 620.0);
    }
    w = MAX(w, 240.0);
    h = MAX(h, 220.0);
    // v0.1.157：键盘弹出时压缩面板高度适配（面板整体收进「安全区顶 ~ 键盘上沿」之间），
    // 不再整体上移 —— 上移会把标题行/胶囊搜索框顶出屏幕外（用户看不到搜索框）。
    if (_kbHeightLimit > 0.0) h = MIN(h, MAX(_kbHeightLimit, 220.0));
    CGSize bs = CGSizeMake(round(w), round(h));
    if (!CGSizeEqualToSize(self.panel.bounds.size, bs)) self.panel.bounds = (CGRect){ CGPointZero, bs };
    if (self.panelMaterial && !CGRectEqualToRect(self.panelMaterial.frame, self.panel.bounds)) {
        self.panelMaterial.frame = self.panel.bounds;
    }
    if (self.content && !CGRectEqualToRect(self.content.frame, self.panel.bounds)) {
        self.content.frame = self.panel.bounds;
    }
    _baseCenter = CGPointMake(round(cs.width / 2.0), round(cs.height / 2.0) - _kbShift);
    CGPoint ctr = CGPointMake(_baseCenter.x, _baseCenter.y + _dragOffset);
    if (_kbHeightLimit > 0.0) {
        // v0.1.157：键盘适配 —— 面板顶边贴在安全区下方一行，底边收进键盘上沿
        UIView *win = self.view.window;
        CGFloat topPad = MAX((win ? win.safeAreaInsets.top : 54.0) + 4.0, 54.0);
        ctr = CGPointMake(_baseCenter.x, round(topPad + h / 2.0));
    }
    if (!CGPointEqualToPoint(self.panel.center, ctr)) self.panel.center = ctr;
}

- (void)keyboardChanged:(NSNotification *)n {
    CGRect kf = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect kb = [self.view.window convertRect:kf fromWindow:nil];
    kb = [self.view convertRect:kb fromView:nil];
    CGFloat overlap = CGRectGetMaxY(self.panel.frame) + 12.0 - CGRectGetMinY(kb);
    if (overlap < 0.0 || CGRectGetMinY(kb) >= self.view.bounds.size.height - 1.0) overlap = 0.0;
    // v0.1.157：面板整体上移会把标题/胶囊搜索框顶出屏幕外（想搜索时反而看不到搜索框）——
    // 改为压缩面板高度 + 顶边贴安全区，面板整体收进「安全区顶 ~ 键盘上沿」之间；网格可滚动。
    UIView *win = self.view.window;
    CGFloat topPad = MAX((win ? win.safeAreaInsets.top : 54.0) + 4.0, 54.0);
    CGFloat limit = CGRectGetMinY(kb) - topPad - 10.0;
    CGFloat newLimit = (overlap > 0.5) ? MAX(limit, 220.0) : 0.0;
    _kbShift = 0.0;
    if (fabs(newLimit - _kbHeightLimit) < 0.5) return;
    _kbHeightLimit = newLimit;
    [UIView animateWithDuration:0.22 delay:0.0 options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState)
                     animations:^{ [self layoutPopup]; } completion:nil];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g.view == self.view && [g isKindOfClass:[UITapGestureRecognizer class]]) {
        if (!self.panel) return YES;
        CGPoint p = [touch locationInView:self.view];
        return !CGRectContainsPoint(self.panel.frame, p);
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if ([g isKindOfClass:[UIPanGestureRecognizer class]]) {
        UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)g;
        CGPoint v = [pan velocityInView:self.view];
        if (fabs(v.y) < fabs(v.x) || v.y <= 0.0) return NO;      // 只认向下滑
        UICollectionView *grid = self.grid;
        if (grid && grid.contentOffset.y > 0.5) return NO;       // 列表还在中间 ⇒ 让给滚动
        return YES;
    }
    return YES;
}

- (void)panelPanned:(UIPanGestureRecognizer *)g {
    if (!self.panel) return;
    if (g.state == UIGestureRecognizerStateChanged) {
        CGFloat ty = [g translationInView:self.view].y;
        _dragOffset = MAX(0.0, ty) * 0.62;
        self.panel.center = CGPointMake(_baseCenter.x, _baseCenter.y + _dragOffset);
        self.view.alpha = MAX(0.45, 1.0 - _dragOffset / 380.0);
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        CGFloat ty = [g translationInView:self.view].y;
        CGFloat vy = [g velocityInView:self.view].y;
        BOOL dismiss = (ty > 64.0 || vy > 780.0) && g.state == UIGestureRecognizerStateEnded;
        if (dismiss) {
            SLLog(@"[picker] 下滑关闭 位移=%.0f 速度=%.0f", ty, vy);
            if (self.onBackdropTap) self.onBackdropTap();
            return;
        }
        _dragOffset = 0.0;
        [UIView animateWithDuration:0.28 delay:0.0
                            options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState)
                         animations:^{
            self.panel.center = self->_baseCenter;
            self.view.alpha = 1.0;
        } completion:nil];
    }
}

- (void)backdropTapped:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (self.onBackdropTap) self.onBackdropTap();
}

@end

#pragma mark - 选择器窗口

@implementation SLAppPicker {
    UIWindow *_window;
    SLAppGridController *_gridVC;
    SLAppPickerPopupController *_popup;
    UIWindow *_previousKeyWindow;
    BOOL _closing;
    NSUInteger _teardownSeq;
    CGRect _pendingFrame;     // v0.1.152：非零 ⇒ 分屏占位模式，面板只铺在这个矩形里
    BOOL _splitMode;
    BOOL _replacementMode;    // v0.1.168：替换上分屏 App（居中弹窗 + onPickApp）
    BOOL _splitReplaceMode;   // v0.1.196：替换分屏 App（标题 + 上半/下半分段 + onPickSplitApp）
    NSInteger _replacingHalf; // v0.1.196：替换分屏 App 初始选中的半区（0 上 / 1 下）
    BOOL _picked;             // 本次是「选中 App ⇒ 关闭」还是「取消 ⇒ 关闭」
}

+ (instancetype)shared {
    static SLAppPicker *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLAppPicker alloc] init]; });
    return s;
}

- (BOOL)isShowing {
    return _window != nil && !_window.hidden;
}

- (void)show {
    _pendingFrame = CGRectZero;
    _splitMode = NO;
    _replacementMode = NO;
    _splitReplaceMode = NO;
    [self showWithFrameOverride];
}

- (void)showInFrame:(CGRect)frame {
    _pendingFrame = frame;
    _splitMode = !CGRectIsEmpty(frame) && !CGRectIsNull(frame);
    _replacementMode = NO;
    _splitReplaceMode = NO;
    [self showWithFrameOverride];
}

- (void)showForReplacingTopSplit {
    _pendingFrame = CGRectZero;
    _splitMode = NO;
    _replacementMode = YES;
    _splitReplaceMode = NO;
    [self showWithFrameOverride];
}

- (void)showForReplacingSplitHalf:(NSInteger)half {
    _pendingFrame = CGRectZero;
    _splitMode = NO;
    _replacementMode = NO;
    _splitReplaceMode = YES;
    _replacingHalf = (half == 1) ? 1 : 0;
    [self showWithFrameOverride];
}

- (void)showWithFrameOverride {
    if (_window && !_window.hidden) return;
    _picked = NO;
    if (_closing) [self teardown];
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
    }
    _window = [[UIWindow alloc] initWithWindowScene:scene];
    _window.frame = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    // 高于 Slip 卡片窗口（StatusBar+1=1001），低于控制中心 1080
    _window.windowLevel = UIWindowLevelStatusBar + 2.0;
    _window.backgroundColor = [UIColor clearColor];

    SLAppGridController *grid = [[SLAppGridController alloc] initWithNibName:nil bundle:nil];
    grid.titleText = _splitReplaceMode ? @"替换分屏 App" : (_replacementMode ? @"替换上分屏 App" : nil);
    grid.halfChooser = _splitReplaceMode;
    grid.halfInitial = _replacingHalf;
    _gridVC = grid;
    (void)grid.view;   // 先把网格视图加载出来（popup 要拿它的 collectionView 判下滑关闭）

    SLAppPickerPopupController *popup = [[SLAppPickerPopupController alloc] initWithNibName:nil bundle:nil];
    popup.grid = grid.grid;
    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.backgroundColor = [UIColor clearColor];
    panel.layer.cornerRadius = 26.0;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.layer.masksToBounds = YES;
    panel.layer.shadowColor = [UIColor blackColor].CGColor;
    panel.layer.shadowOpacity = 0.30;
    panel.layer.shadowRadius = 26.0;
    panel.layer.shadowOffset = CGSizeMake(0.0, 12.0);
    panel.layer.masksToBounds = NO;

    UIView *material = nil;
    if (NSClassFromString(@"UIVisualEffectView")) {
        UIVisualEffectView *mv = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial]];
        mv.layer.cornerRadius = 26.0;
        mv.layer.cornerCurve = kCACornerCurveContinuous;
        mv.layer.masksToBounds = YES;
        mv.layer.borderWidth = 0.5;
        mv.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
        material = mv;
        [panel addSubview:mv];
    } else {
        UIView *solid = [[UIView alloc] initWithFrame:CGRectZero];
        solid.backgroundColor = [UIColor secondarySystemBackgroundColor];
        solid.layer.cornerRadius = 26.0;
        solid.layer.masksToBounds = YES;
        material = solid;
        [panel addSubview:solid];
    }
    popup.panel = panel;
    popup.panelMaterial = material;
    popup.panelRectOverride = _pendingFrame;
    // 面板圆角裁剪到 material 上，阴影留在 panel 外层（外阴影不被裁）
    UIView *root = popup.view;   // 触发 loadView/viewDidLoad（挂遮罩与手势）
    if (_splitMode) {
        // v0.1.152：分屏占位模式 —— 不要满屏遮罩，上半屏那个 App 照常可见
        popup.blur.hidden = YES;
        popup.dim.hidden = YES;
    }
    [root addSubview:panel];
    UIView *content = grid.view;
    content.backgroundColor = [UIColor clearColor];
    content.frame = panel.bounds;
    [panel addSubview:content];
    popup.content = content;

    __weak SLAppPicker *weakSelf = self;
    __weak SLAppGridController *weakGrid = grid;
    popup.onBackdropTap = ^{
        SLAppPicker *strongSelf = weakSelf;
        if (strongSelf) [strongSelf hide];
    };
    grid.onClose = ^{
        SLAppPicker *strongSelf = weakSelf;
        if (strongSelf) [strongSelf hide];
    };
    grid.onSettings = ^{
        SLAppPicker *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf hide];
        [[SLAppSettings shared] show];
    };
    grid.onOpenApp = ^(NSString *bid, NSString *name, CGPoint centerInGrid, CGFloat side) {
        SLAppPicker *strongSelf = weakSelf;
        SLAppGridController *strongGrid = weakGrid;
        if (!strongSelf || !strongGrid) return;
        CGPoint inRoot = [strongGrid.view convertPoint:centerInGrid toView:root];
        SLLog(@"[picker] 弹窗选中 %@ (%@) 图标=%.0f 圆心=(%.0f,%.0f)", name, bid, side, inRoot.x, inRoot.y);
        BOOL forSplit = strongSelf->_splitMode;
        void (^pickCb)(NSString *, NSString *) = strongSelf->_onPickApp;
        void (^pickSplitCb)(NSString *, NSString *, NSInteger) = strongSelf->_onPickSplitApp;
        NSInteger half = strongSelf->_replacingHalf;
        if (strongSelf->_splitReplaceMode && strongGrid.halfSegmented) {
            half = (strongGrid.halfSegmented.selectedSegmentIndex == 1) ? 1 : 0;
        }
        strongSelf->_picked = YES;
        SLRememberTarget(bid);
        [strongSelf hide];
        if (pickSplitCb) {
            // v0.1.196：长按接缝把手替换分屏 —— 带上当前选中的上半/下半
            pickSplitCb(bid, name, half);
        } else if (pickCb) {
            // v0.1.168：自定义选中回调（替换上分屏 App）—— 不由选择器决定开窗位置
            pickCb(bid, name);
        } else if (forSplit) {
            // v0.1.152：分屏占位里选第 2 个 App ⇒ 直接开在下半屏（上半屏那扇已在占位，凑齐两窗即进上下分屏）
            SLLog(@"[picker] 分屏占位 选中第 2 个 App %@ (%@) ⇒ 开到下半屏", name, bid);
            [SLWindow openOrFocusBundleId:bid];
        } else {
            [SLWindow setNextOpenOrigin:inRoot diameter:side hasOrigin:YES];
            // v0.1.125：从底角手势「更多」弹窗选中 ⇒ 按手势触发打开（真横屏贴左、不自动吸附）
            [SLWindow openOrFocusBundleId:bid fromCornerGesture:YES];
        }
    };
    _popup = popup;
    _window.rootViewController = popup;

    UIWindow *prev = _window.isKeyWindow ? nil : (scene.keyWindow ?: [UIApplication sharedApplication].keyWindow);
    _previousKeyWindow = (prev && prev != _window) ? prev : nil;
    [_window makeKeyAndVisible];
    [root setNeedsLayout];
    [root layoutIfNeeded];
    [popup layoutPopup];
    [content setNeedsLayout];
    [content layoutIfNeeded];
    [grid reloadGrid];

    panel.alpha = 0.0;
    panel.transform = CGAffineTransformMakeScale(0.94, 0.94);
    root.alpha = 0.0;
    [UIView animateWithDuration:0.26 delay:0.0
                        options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
        panel.alpha = 1.0;
        panel.transform = CGAffineTransformIdentity;
        root.alpha = 1.0;
    } completion:nil];

    CGSize cs = root.bounds.size;
    SLLog(@"[picker] 弹窗选择 显示 apps=%lu 收藏=%lu 逻辑屏=%.0fx%.0f 弹窗=%@",
          (unsigned long)grid.allApps.count, (unsigned long)grid.favorites.count,
          cs.width, cs.height, NSStringFromCGRect(panel.frame));
}

- (void)hide {
    if (!_window || _closing) return;
    _closing = YES;
    NSUInteger seq = ++_teardownSeq;
    [_gridVC.searchField resignFirstResponder];
    [_popup.view endEditing:YES];
    SLAppPickerPopupController *popup = _popup;
    UIView *panel = popup.panel;
    UIView *root = popup.view;
    [UIView animateWithDuration:0.16 delay:0.0
                        options:(UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState)
                     animations:^{
        panel.alpha = 0.0;
        panel.transform = CGAffineTransformMakeScale(0.96, 0.96);
        root.alpha = 0.0;
    } completion:^(BOOL finished) {
        if (seq == self->_teardownSeq) [self teardown];
    }];
}

- (void)teardown {
    _closing = NO;
    _teardownSeq++;
    if (!_window) {
        _splitMode = NO;
        _replacementMode = NO;
        _splitReplaceMode = NO;
        _replacingHalf = 0;
        _pendingFrame = CGRectZero;
        _picked = NO;
        _onCancel = nil;
        _onPickApp = nil;
        _onPickSplitApp = nil;
        return;
    }
    // v0.1.152：分屏占位里「没选中 App 就关掉」⇒ 通知外面收回上半屏那扇窗
    BOOL canceled = (_splitMode && !_picked);
    _splitMode = NO;
    _replacementMode = NO;
    _splitReplaceMode = NO;
    _replacingHalf = 0;
    _pendingFrame = CGRectZero;
    _picked = NO;
    void (^cancelCb)(void) = _onCancel;
    _onCancel = nil;
    _onPickApp = nil;
    _onPickSplitApp = nil;
    UIWindow *prev = _previousKeyWindow;
    _previousKeyWindow = nil;
    _popup.onBackdropTap = nil;
    _gridVC.onClose = nil;
    _gridVC.onSettings = nil;
    _gridVC.onOpenApp = nil;
    _window.hidden = YES;
    _window.rootViewController = nil;
    _window = nil;
    _popup = nil;
    _gridVC = nil;
    if (prev) [prev makeKeyWindow];
    SLLog(@"[picker] 弹窗关闭");
    if (canceled && cancelCb) cancelCb();
}

@end
