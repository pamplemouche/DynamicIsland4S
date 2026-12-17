ARCHS = armv7
TARGET = iphone:clang:latest:6.0
INSTALL_TARGET_PROCESSES = SpringBoard
THEOS_PACKAGE_SCHEME =
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = SpringBoard27
SpringBoard27_FILES = Tweak.xm
SpringBoard27_FRAMEWORKS = UIKit QuartzCore
SpringBoard27_CFLAGS = -fno-objc-arc -Wall
SpringBoard27_CODESIGN_FLAGS = -S -Hsha1
include $(THEOS_MAKE_PATH)/tweak.mk
