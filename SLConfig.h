#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SL_VERSION "0.1.3"

/// 外部唤起通知名（可在越狱终端 `notifyutil -p com.yxh41.slip.open` 触发）
#define SL_OPEN_NOTIFICATION "com.yxh41.slip.open"
#define SL_CLOSE_NOTIFICATION "com.yxh41.slip.close"

/// 诊断日志（同时落盘 + NSLog，便于真机抓）
void SLLog(NSString *fmt, ...);

/// 本次要托管的目标 App。读 ~/Library/Preferences/com.yxh41.slip.target 纯文本，
/// 未配置时默认 Safari。写目标时只写这一行 bundleID，不带引号与换行也行。
NSString *SLTargetBundleId(void);

/// 9:16 居中浮卡尺寸（按当前窗口场景计算）
CGSize SLCardFloatSize(void);
/// 挂靠态宽度（右下角，高按 9:16 推）
CGFloat SLDockedWidth(void);

/// 左右下角触发区尺寸
CGFloat SLTriggerZoneWidth(void);
CGFloat SLTriggerZoneHeight(void);

/// 安全闸门：锁屏可见 / 前台不是 SpringBoard 且不是 Slip 自己托管的 App 时返回 YES
BOOL SLInteractionBlocked(void);

/// Slip 当前托管的 bundleID（未开窗时 nil）。
/// 🔴 开窗后托管 App 会被带到前台，闸门必须放行它，否则打开一次后触发层永久失效。
void SLSetHostedBundleId(NSString *bid);
NSString *SLHostedBundleId(void);

#ifdef __cplusplus
}
#endif
