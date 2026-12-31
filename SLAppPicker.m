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
    self.title = @"轻窗 · 选择应用";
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
    SLLog(@"[picker] 选中 %@ (%@)", app[@"name"], bid);
    SLRememberTarget(bid);
    [[SLAppPicker shared] hide];
    [SLWindow openOrFocusBundleId:bid];
}

@end

#pragma mark - 选择器窗口

@implementation SLAppPicker {
    UIWindow *_window;
    SLAppPickerController *_controller;
    UIWindow *_previousKeyWindow;
}

+ (instancetype)shared {
    static SLAppPicker *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLAppPicker alloc] init]; });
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
    // 高于 Slip 卡片窗口（StatusBar+1=1001），低于控制中心 1080
    _window.windowLevel = UIWindowLevelStatusBar + 2.0;
    _window.backgroundColor = [UIColor systemBackgroundColor];

    _controller = [[SLAppPickerController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *nav = SLCreateStageNavigationController(_controller);   // v0.1.122：逻辑画布导航控制器
    _window.rootViewController = nav;
    // v0.1.122：真横屏时全屏页面按逻辑画布（844×390）旋转铺满
    SLApplyDisplayLogicalOrientation(nav.view, scene ? scene.coordinateSpace.bounds.size : SLDisplayPortraitSize());

    UIWindow *prev = _window.isKeyWindow ? nil : (scene.keyWindow ?: [UIApplication sharedApplication].keyWindow);
    _previousKeyWindow = (prev && prev != _window) ? prev : nil;
    [_window makeKeyAndVisible];
    SLLog(@"[picker] 显示 apps=%lu 收藏=%lu", (unsigned long)_controller.allApps.count,
          (unsigned long)_controller.favorites.count);
}

- (void)hide {
    if (!_window) return;
    [_controller.searchBar resignFirstResponder];
    _window.hidden = YES;
    UIWindow *prev = _previousKeyWindow;
    _previousKeyWindow = nil;
    if (prev) [prev makeKeyWindow];
    _window = nil;
    _controller = nil;
    SLLog(@"[picker] 关闭");
}

@end
