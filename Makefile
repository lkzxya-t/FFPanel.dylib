ARCHS = arm64
TARGET = iphone:clang:16.5:15.0
include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = FFPanel
FFPanel_FILES = FFPanel.m
FFPanel_FRAMEWORKS = UIKit Foundation QuartzCore
FFPanel_LDFLAGS = -undefined dynamic_lookup
include $(THEOS)/makefiles/library.mk
