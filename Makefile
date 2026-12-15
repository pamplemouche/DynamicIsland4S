ARCHS = armv7
TARGET = iphone:clang:latest:6.0
INSTALL_TARGET_PROCESSES = SpringBoard

# iOS 6/7 jailbreaks are rootful; never let a rootless scheme leak in from CI.
THEOS_PACKAGE_SCHEME =

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DynamicIsland4S
DynamicIsland4S_FILES = Tweak.xm
DynamicIsland4S_FRAMEWORKS = UIKit QuartzCore MediaPlayer
DynamicIsland4S_CFLAGS = -fno-objc-arc -Wall
# SHA-1 code signatures are the safest choice for iOS 6-era dyld.
DynamicIsland4S_CODESIGN_FLAGS = -S -Hsha1

include $(THEOS_MAKE_PATH)/tweak.mk
