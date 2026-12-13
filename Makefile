# 6x0k Space — jailbreak tweak (dylib) build
# Requires Theos: https://theos.dev  (see .github/workflows/build-tweak.yml)
#
# Built as a plain dynamic library (library.mk), NOT with tweak.mk: the dylib
# deliberately does not link against Substrate. Hooks use the Objective-C
# runtime, so the same binary works under a jailbreak and inside an injected
# (decrypted) IPA on a jailed device.

# Rootless (Dopamine/palera1n/XinaA15) only exists on iOS 15+, so the
# deployment target differs between the two schemes. Theos applies the /var/jb
# install prefix to both the dylib and layout/ items automatically.
ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
export TARGET = iphone:clang:latest:15.0
else
export TARGET = iphone:clang:latest:14.0
endif
export ARCHS = arm64

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = XbTweak

XbTweak_FILES = Tweak.m XbTweakCommon.m XbTweakBridge.m XbTweakController.m XbTweakWebViewController.m
XbTweak_FRAMEWORKS = UIKit Foundation WebKit
XbTweak_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-nullability-completeness
XbTweak_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

include $(THEOS_MAKE_PATH)/library.mk
