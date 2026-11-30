TARGET := iphone:clang:latest:14.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CodaLocalize

CodaLocalize_FILES = Tweak.xm
CodaLocalize_FRAMEWORKS = UIKit Foundation QuartzCore Vision CoreGraphics

include $(THEOS_MAKE_PATH)/tweak.mk
