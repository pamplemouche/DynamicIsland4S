ARCHS = armv7
TARGET = iphone:clang:latest:6.0
INSTALL_TARGET_PROCESSES = SpringBoard
THEOS_PACKAGE_SCHEME =
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = LockScreen27
LockScreen27_FILES = Tweak.xm
LockScreen27_FRAMEWORKS = UIKit QuartzCore
LockScreen27_CFLAGS = -fno-objc-arc -Wall
LockScreen27_CODESIGN_FLAGS = -S -Hsha1
include $(THEOS_MAKE_PATH)/tweak.mk
