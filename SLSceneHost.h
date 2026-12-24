#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class SLSceneHost;

@protocol SLSceneHostDelegate <NSObject>
/// 场景画面已可发布：stack 为可放进卡片的主画面视图，keyboardStack 为键盘层容器（可为 nil）
- (void)sceneHost:(SLSceneHost *)host
 didPublishSceneStack:(UIView *)stack
      keyboardStack:(UIView *)keyboardStack
           bundleId:(NSString *)bundleId
         generation:(NSUInteger)generation;
- (void)sceneHost:(SLSceneHost *)host
     didFailBundleId:(NSString *)bundleId
              reason:(NSString *)reason
          generation:(NSUInteger)generation;
@end

@interface SLSceneHost : NSObject
+ (instancetype)shared;
@property (nonatomic, weak) id<SLSceneHostDelegate> delegate;
@property (nonatomic, readonly, copy) NSString *activeBundleId;
@property (nonatomic, readonly) NSUInteger generation;
- (void)openBundleId:(NSString *)bundleId;
- (void)close;
/// v0.1.6：钩子发现受保护 FBScene 被系统销毁时调用；清理并让窗口 fail-close，避免留黑卡。
- (void)protectedSceneDidDie;
@end

/// v0.1.14：把 App 交还全屏（上滑收起小窗后调用）。
void SLBringBundleToForeground(NSString *bundleId);
