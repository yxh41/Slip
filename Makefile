# ===== 轻窗 Slip · roothide Theos 构建（iOS 16，arm64e） =====
# 与 QuickPanel 同一构建基线：16.5 SDK 编出来、最低部署 16.0。
ARCHS = arm64e
TARGET = iphone:clang:16.5:16.0
THEOS_PACKAGE_SCHEME = roothide
FINALPACKAGE = 1
DEBUG = 0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Slip
Slip_FILES = Tweak.xm SLConfig.m SLSceneHost.m SLWindow.m SLAppPicker.m SLAppSettings.m SLFanMenu.m SLRadial.m SLRadialGesture.m SLRadialSettings.m SLRadialPreview.m SLRadialCornerOverlay.m
Slip_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore AudioToolbox
Slip_CFLAGS = -fobjc-arc -Wno-unused-parameter -Wno-unused-variable -Wno-deprecated-declarations

include $(THEOS_MAKE_PATH)/tweak.mk
