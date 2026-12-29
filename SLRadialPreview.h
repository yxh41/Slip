#import <UIKit/UIKit.h>

/// v0.1.89：底角手势「识别范围」可视化预览。
/// 同一套绘制用在两处：① 设置页表头缩略示意图（随滑条实时重绘）；② 点一下打开的全屏实际尺寸预览。
@interface SLRadialRangePreviewView : UIView

/// YES = 全屏实际尺寸（1:1）预览；NO = 设置页表头缩略示意图（等比缩放到视图内）
@property (nonatomic, assign) BOOL fullScreen;

/// 表头模式下点按视图 ⇒ 调这个 block（设置页用它弹全屏实际尺寸预览）
@property (nonatomic, copy) void (^tapHandler)(void);

/// 设置改了 ⇒ 让示意图重画（滑条回调里调用）
- (void)refresh;

@end
