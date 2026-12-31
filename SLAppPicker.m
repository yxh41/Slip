#import "SLAppPicker.h"
#import "SLConfig.h"
#import "SLWindow.h"
#import "SLAppSettings.h"

#pragma mark - 列表页

@interface SLAppPickerController : UITableViewController <UISearchBarDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *allApps;
@property (nonatomic, strong) NSArray<NSDictionary *> *shownApps;
@property (nonatomic, strong) NSArray<NSString *> *favorites;
@property (nonatomic, strong) UISearchBar *searchBar;
- (void)reloadData;
@end

@implementation SLAppPickerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"选择应用";
    self.tableView.rowHeight = 56.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44.0)];
    self.searchBar.placeholder = @"搜索应用名或 Bundle ID";
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchBar.delegate = self;
    self.tableView.tableHeaderView = self.searchBar;

    // v0.1.30 D2：右上角加「设置」入口（应用选择器 → 设置页）
    UIBarButtonItem *cancel = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                            target:self action:@selector(cancelTapped)];
    UIBarButtonItem *settings = [[UIBarButtonItem alloc] initWithTitle:@"设置"
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self action:@selector(settingsTapped)];
    self.navigationItem.rightBarButtonItems = @[ settings, cancel ];
    [self reloadData];
}

- (void)settingsTapped {
    SLLog(@"[picker] 设置入口");
    [[SLAppPicker shared] hide];
    [[SLAppSettings shared] show];
}

- (void)reloadData {
    self.allApps = SLInstalledApps();
    self.favorites = SLFavorites();
    [self filterApps];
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

- (void)cancelTapped {
    [[SLAppPicker shared] hide];
}

- (NSInteger)favoriteSection {
    return self.favorites.count > 0 ? 0 : -1;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.favorites.count > 0 ? 2 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return (section == [self favoriteSection]) ? @"收藏" : @"全部应用";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == [self favoriteSection]) return self.favorites.count;
    return self.shownApps.count;
}

- (NSDictionary *)appForIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == [self favoriteSection]) {
        NSString *bid = self.favorites[indexPath.row];
        for (NSDictionary *app in self.allApps) {
            if ([app[@"bid"] isEqualToString:bid]) return app;
        }
        return @{ @"bid": bid, @"name": bid };
    }
    if (indexPath.row >= self.shownApps.count) return nil;
    return self.shownApps[indexPath.row];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellId = @"SLAppPickerCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellId];
        UIButton *star = [UIButton buttonWithType:UIButtonTypeCustom];
        star.frame = CGRectMake(0, 0, 44.0, 44.0);
        star.titleLabel.font = [UIFont systemFontOfSize:20.0];
        [star addTarget:self action:@selector(toggleFavorite:) forControlEvents:UIControlEventTouchUpInside];
        cell.accessoryView = star;
    }
    NSDictionary *app = [self appForIndexPath:indexPath];
    NSString *bid = app[@"bid"] ?: @"";
    cell.textLabel.text = app[@"name"] ?: bid;
    cell.detailTextLabel.text = bid;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    UIButton *star = (UIButton *)cell.accessoryView;
    BOOL isFav = [self.favorites containsObject:bid];
    [star setTitle:(isFav ? @"★" : @"☆") forState:UIControlStateNormal];
    [star setTitleColor:(isFav ? [UIColor systemBlueColor] : [UIColor tertiaryLabelColor]) forState:UIControlStateNormal];
    star.tag = indexPath.section * 1000 + indexPath.row;
    return cell;
}

- (void)toggleFavorite:(UIButton *)sender {
    NSInteger section = sender.tag / 1000;
    NSInteger row = sender.tag % 1000;
    NSDictionary *app = [self appForIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
    if (!app) return;
    SLToggleFavorite(app[@"bid"]);
    self.favorites = SLFavorites();
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    NSDictionary *app = [self appForIndexPath:indexPath];
    if (!app) return;
    NSString *bid = app[@"bid"];
    SLLog(@"[picker] 弹窗选中 %@ (%@)", app[@"name"], bid);
    // v0.1.127：记下选中行在逻辑画布上的中心，开窗时从这一行弹出
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    UIView *rootView = self.view.window.rootViewController.view;
    CGPoint origin = CGPointZero;
    BOOL hasOrigin = NO;
    if (cell && rootView) {
        origin = [tableView convertPoint:cell.center toView:rootView];
        hasOrigin = YES;
    }
    SLRememberTarget(bid);
    [[SLAppPicker shared] hide];
    if (hasOrigin) [SLWindow setNextOpenOrigin:origin diameter:0.0 hasOrigin:YES];
    // v0.1.125：从底角手势「更多」弹窗选中 ⇒ 按手势触发打开（真横屏贴左、不自动吸附）
    [SLWindow openOrFocusBundleId:bid fromCornerGesture:YES];
}

@end

#pragma mark - 弹窗容器（v0.1.125）

/// 居中弹窗容器：根视图套逻辑画布（真横屏 844×390 自动旋转），
/// 点弹窗外遮罩关闭；弹窗本身是圆角卡片，内含应用列表导航控制器。
@interface SLAppPickerPopupController : UIViewController <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UINavigationController *nav;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, copy) void (^onBackdropTap)(void);
- (void)layoutPopup;
@end

@implementation SLAppPickerPopupController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped:)];
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];
    [self layoutPopup];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *win = self.view.window;
    CGSize ws = win ? win.bounds.size : SLDisplayPortraitSize();
    SLApplyDisplayLogicalOrientation(self.view, ws);
    [self layoutPopup];
}

- (void)layoutPopup {
    if (!self.nav || !self.panel) return;
    CGSize cs = self.view.bounds.size;
    if (cs.width < 1.0 || cs.height < 1.0) return;
    CGFloat w = MIN(cs.width - 36.0, 420.0);
    CGFloat h = MIN(cs.height - 72.0, 580.0);
    w = MAX(w, 220.0);
    h = MAX(h, 200.0);
    CGRect r = CGRectMake(round((cs.width - w) / 2.0), round((cs.height - h) / 2.0), round(w), round(h));
    // 用 bounds+center 定位（弹出入场动画期间 panel 上有缩放 transform，直接设 frame 会错位）
    CGSize bs = CGSizeMake(round(w), round(h));
    CGPoint ctr = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    if (!CGSizeEqualToSize(self.panel.bounds.size, bs)) {
        self.panel.bounds = (CGRect){ CGPointZero, bs };
    }
    if (!CGPointEqualToPoint(self.panel.center, ctr)) self.panel.center = ctr;
    if (!CGRectEqualToRect(self.nav.view.frame, self.panel.bounds)) {
        self.nav.view.frame = self.panel.bounds;
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (!self.panel) return YES;
    CGPoint p = [touch locationInView:self.view];
    return !CGRectContainsPoint(self.panel.frame, p);
}

- (void)backdropTapped:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (self.onBackdropTap) self.onBackdropTap();
}

@end

#pragma mark - 选择器窗口

@implementation SLAppPicker {
    UIWindow *_window;
    SLAppPickerController *_controller;
    UINavigationController *_nav;
    SLAppPickerPopupController *_popup;
    UIWindow *_previousKeyWindow;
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
    // 高于 Slip 卡片窗口（StatusBar+1=1001），低于控制中心 1080
    _window.windowLevel = UIWindowLevelStatusBar + 2.0;
    _window.backgroundColor = [UIColor clearColor];

    _controller = [[SLAppPickerController alloc] initWithStyle:UITableViewStylePlain];
    _nav = [[UINavigationController alloc] initWithRootViewController:_controller];
    _nav.view.backgroundColor = [UIColor systemBackgroundColor];
    _nav.view.layer.cornerRadius = 20.0;
    _nav.view.layer.cornerCurve = kCACornerCurveContinuous;
    _nav.view.layer.masksToBounds = YES;

    SLAppPickerPopupController *popup = [[SLAppPickerPopupController alloc] initWithNibName:nil bundle:nil];
    popup.nav = _nav;
    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.backgroundColor = [UIColor clearColor];
    panel.layer.shadowColor = [UIColor blackColor].CGColor;
    panel.layer.shadowOpacity = 0.30;
    panel.layer.shadowRadius = 24.0;
    panel.layer.shadowOffset = CGSizeMake(0.0, 10.0);
    panel.layer.masksToBounds = NO;
    popup.panel = panel;
    UIView *root = popup.view;   // 触发 loadView/viewDidLoad（挂遮罩点按手势）
    [root addSubview:panel];
    [panel addSubview:_nav.view];
    __weak SLAppPicker *weakSelf = self;
    popup.onBackdropTap = ^{
        SLAppPicker *strongSelf = weakSelf;
        if (strongSelf) [strongSelf hide];
    };
    _popup = popup;
    _window.rootViewController = popup;

    UIWindow *prev = _window.isKeyWindow ? nil : (scene.keyWindow ?: [UIApplication sharedApplication].keyWindow);
    _previousKeyWindow = (prev && prev != _window) ? prev : nil;
    [_window makeKeyAndVisible];
    [root setNeedsLayout];
    [root layoutIfNeeded];
    [popup layoutPopup];

    panel.alpha = 0.0;
    panel.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.20 delay:0.0 options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
        panel.alpha = 1.0;
        panel.transform = CGAffineTransformIdentity;
    } completion:nil];

    CGSize cs = root.bounds.size;
    SLLog(@"[picker] 弹窗选择 显示 apps=%lu 收藏=%lu 逻辑屏=%.0fx%.0f 弹窗=%@",
          (unsigned long)_controller.allApps.count, (unsigned long)_controller.favorites.count,
          cs.width, cs.height, NSStringFromCGRect(panel.frame));
}

- (void)hide {
    if (!_window) return;
    [_controller.searchBar resignFirstResponder];
    [_popup.view endEditing:YES];
    UIWindow *prev = _previousKeyWindow;
    _previousKeyWindow = nil;
    _popup.onBackdropTap = nil;
    _window.hidden = YES;
    _window.rootViewController = nil;
    _window = nil;
    _popup = nil;
    _nav = nil;
    _controller = nil;
    if (prev) [prev makeKeyWindow];
    SLLog(@"[picker] 弹窗关闭");
}

@end
