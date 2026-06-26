# SpokenAudioFix — Theos tweak for YouTube on iOS.
#
#   make package            # build the .deb (for jailbroken installs)
#   make package DEBUG=1    # build with NSLog tracing (tag "SAFIX")
#
# The built dylib (.theos/obj/SpokenAudioFix.dylib) can also be injected into a
# decrypted YouTube .ipa for sideloading — see README.

TARGET := iphone:clang:latest:14.0
ARCHS = arm64

# Build for rootless jailbreaks by default; override with PACKAGE_SCHEME=rootful.
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SpokenAudioFix

SpokenAudioFix_FILES = Tweak.xm SAFRewind.xm SAFSettings.xm
SpokenAudioFix_FRAMEWORKS = UIKit Foundation AVFoundation QuartzCore CoreGraphics
SpokenAudioFix_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused

ifeq ($(DEBUG),1)
SpokenAudioFix_CFLAGS += -DSAF_DEBUG=1
endif

include $(THEOS_MAKE_PATH)/tweak.mk
