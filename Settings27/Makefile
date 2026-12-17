ARCHS = armv7
TARGET = iphone:clang:latest:6.0
INSTALL_TARGET_PROCESSES = SpringBoard
THEOS_PACKAGE_SCHEME =
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = Settings27
Settings27_FILES = Tweak.xm
Settings27_FRAMEWORKS = UIKit QuartzCore
Settings27_CFLAGS = -fno-objc-arc -Wall
Settings27_CODESIGN_FLAGS = -S -Hsha1
include $(THEOS_MAKE_PATH)/tweak.mk
