#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// 私有接口声明仅用于编译器生成正确 ABI 调用；所有调用点必须先 respondsToSelector / @try。
// 参考：PullOver-X SceneHosting/ContextInterfaces.h（iOS 15+ 实测接口）。

@interface FBSceneLayer : NSObject
- (NSString *)externalSceneID;
- (BOOL)isKeyboardLayer;
@end

@interface FBSceneLayerManager : NSObject
@property (nonatomic, readonly) NSOrderedSet *layers;
@end

@interface FBSceneHostManager : NSObject
- (UIView *)hostViewForRequester:(id)requester enableAndOrderFront:(BOOL)orderFront;
- (void)enableHostingForRequester:(id)requester orderFront:(BOOL)orderFront;
- (void)disableHostingForRequester:(id)requester;
@end

@interface FBSMutableSceneSettings : NSObject
@property (assign, getter=isForeground, nonatomic) BOOL foreground;
- (void)setBackgrounded:(BOOL)backgrounded;
- (void)setDeactivationReasons:(unsigned long long)reasons;
@end

@interface UIMutableApplicationSceneSettings : FBSMutableSceneSettings
- (void)setDisplayConfiguration:(id)configuration;
- (void)setFrame:(CGRect)frame;
- (void)setDeviceOrientationEventsEnabled:(BOOL)enabled;
- (UIEdgeInsets)safeAreaInsetsPortrait;
- (void)setSafeAreaInsetsPortrait:(UIEdgeInsets)insets;
/// v0.1.102：PullOver-X 同款托管场景方向契约（只写托管场景，不改系统方向）
- (void)setInterfaceOrientation:(NSInteger)orientation;
- (void)setDeviceOrientation:(NSInteger)orientation;
@end

@interface UIMutableApplicationSceneClientSettings : NSObject
- (void)setInterfaceOrientation:(NSInteger)orientation;
- (NSInteger)interfaceOrientation;
- (NSInteger)sb_effectiveInterfaceOrientation;
- (NSInteger)preferredInterfaceOrientation;
- (NSUInteger)supportedInterfaceOrientations;
@end

@interface FBSSceneIdentity : NSObject
+ (instancetype)identityForIdentifier:(NSString *)identifier;
@end

@interface FBSSceneClientIdentity : NSObject
+ (instancetype)identityForBundleID:(NSString *)bundleId;
@end

@interface UIApplicationSceneSpecification : NSObject
+ (instancetype)specification;
@end

@interface FBSMutableSceneDefinition : NSObject
+ (instancetype)definition;
- (void)setIdentity:(FBSSceneIdentity *)identity;
- (void)setClientIdentity:(FBSSceneClientIdentity *)identity;
- (void)setSpecification:(id)specification;
@end

@interface FBSMutableSceneParameters : NSObject
+ (instancetype)parametersForSpecification:(id)specification;
- (void)setSettings:(id)settings;
- (void)setClientSettings:(id)settings;
@end

@interface FBScene : NSObject
- (NSString *)identifier;
- (BOOL)isValid;
- (BOOL)isActive;
- (FBSceneHostManager *)hostManager;
- (FBSceneLayerManager *)layerManager;
- (id)settings;
- (id)mutableSettings;
- (id)clientSettings;
- (void)updateSettings:(id)settings withTransitionContext:(id)context;
- (void)updateSettings:(id)settings withTransitionContext:(id)context completion:(void (^)(void))completion;
- (void)invalidate;
@end

@interface FBSceneManager : NSObject
+ (instancetype)sharedInstance;
- (void)enumerateScenesWithBlock:(void (^)(FBScene *scene, BOOL *stop))block;
- (FBScene *)createSceneWithDefinition:(id)definition initialParameters:(id)parameters;
@end

@interface _UIContextLayerHostView : UIView
- (instancetype)initWithSceneLayer:(id)layer;
@end

@interface _UIKeyboardLayerHostView : UIView
- (instancetype)initWithKeyboardLayer:(id)layer owningScene:(id)scene;
@end

@interface SBApplication : NSObject
- (FBScene *)mainScene;
@end

@interface SBApplicationController : NSObject
+ (instancetype)sharedInstance;
- (SBApplication *)applicationWithBundleIdentifier:(NSString *)bundleId;
@end

@interface UIApplication (SLPrivate)
- (void)launchApplicationWithIdentifier:(NSString *)identifier suspended:(BOOL)suspended;
@end
