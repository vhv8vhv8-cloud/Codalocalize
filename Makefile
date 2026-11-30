TARGET := iphone:clang:latest:14.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Codalocalize

Codalocalize_FILES = Tweak.xm
Codalocalize_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/tweak.mk
