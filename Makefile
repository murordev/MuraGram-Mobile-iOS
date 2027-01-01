THEOS ?= $(HOME)/theos

ifeq ($(THEOS_PROJECT_DIR),)
THEOS_PROJECT_DIR := /tmp/MuraGramMobile-theos-link
$(shell ln -Ffs "$(CURDIR)" "$(THEOS_PROJECT_DIR)")
endif

TARGET := iphone:clang:9.3:5.1
ARCHS := armv7 arm64
PACKAGE_FORMAT := ipa
FINALPACKAGE := 1
GO_EASY_ON_ME := 1

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME := MuraGramMobile

MuraGramMobile_FILES := \
	core/base/mg_status.c \
	core/base/mg_bytes.c \
	core/base/mg_arena.c \
	core/base/mg_random.c \
	core/crypto/mg_crypto.c \
	core/tl/mg_tl.c \
	core/tl/generated/mg_tl_schema_data.c \
	core/mtproto/mg_mt_keys.c \
	core/mtproto/mg_mt_msg.c \
	core/mtproto/mg_mt_transport.c \
	core/mtproto/mg_mt_handshake.c \
	core/mtproto/mg_mt_client.c \
	core/storage/mg_store.c \
	core/client/mg_client.c \
	core/client/mg_version_gate.c \
	core/client/mg_opus_wav.c \
	core/layout/mg_layout_rules.c \
	core/layout/mg_qr.c \
	$(wildcard third_party/opus/celt/*.c third_party/opus/silk/*.c third_party/opus/silk/float/*.c third_party/opus/src/*.c third_party/opus/ogg/*.c third_party/opus/opusfile/*.c) \
	third_party/libwebp/src/dec/alpha_dec.c \
	third_party/libwebp/src/dec/buffer_dec.c \
	third_party/libwebp/src/dec/frame_dec.c \
	third_party/libwebp/src/dec/idec_dec.c \
	third_party/libwebp/src/dec/io_dec.c \
	third_party/libwebp/src/dec/quant_dec.c \
	third_party/libwebp/src/dec/tree_dec.c \
	third_party/libwebp/src/dec/vp8_dec.c \
	third_party/libwebp/src/dec/vp8l_dec.c \
	third_party/libwebp/src/dec/webp_dec.c \
	third_party/libwebp/src/dsp/alpha_processing.c \
	third_party/libwebp/src/dsp/alpha_processing_neon.c \
	third_party/libwebp/src/dsp/cpu.c \
	third_party/libwebp/src/dsp/dec.c \
	third_party/libwebp/src/dsp/dec_clip_tables.c \
	third_party/libwebp/src/dsp/dec_neon.c \
	third_party/libwebp/src/dsp/filters.c \
	third_party/libwebp/src/dsp/filters_neon.c \
	third_party/libwebp/src/dsp/lossless.c \
	third_party/libwebp/src/dsp/lossless_neon.c \
	third_party/libwebp/src/dsp/rescaler.c \
	third_party/libwebp/src/dsp/rescaler_neon.c \
	third_party/libwebp/src/dsp/upsampling.c \
	third_party/libwebp/src/dsp/upsampling_neon.c \
	third_party/libwebp/src/dsp/yuv.c \
	third_party/libwebp/src/dsp/yuv_neon.c \
	third_party/libwebp/src/utils/bit_reader_utils.c \
	third_party/libwebp/src/utils/color_cache_utils.c \
	third_party/libwebp/src/utils/filters_utils.c \
	third_party/libwebp/src/utils/huffman_utils.c \
	third_party/libwebp/src/utils/palette.c \
	third_party/libwebp/src/utils/quant_levels_dec_utils.c \
	third_party/libwebp/src/utils/random_utils.c \
	third_party/libwebp/src/utils/rescaler_utils.c \
	third_party/libwebp/src/utils/thread_utils.c \
	third_party/libwebp/src/utils/utils.c \
	$(wildcard third_party/rlottie/src/binding/c/*.cpp third_party/rlottie/src/lottie/*.cpp third_party/rlottie/src/vector/*.cpp third_party/rlottie/src/vector/freetype/*.cpp third_party/rlottie/src/vector/stb/*.cpp) \
			app/platform/MGPlatform.m \
		app/platform/MGCPPCompat.cpp \
		app/theme/MGTheme.m \
	app/ui/MGStaticGlass.m \
	app/ui/MGSpring.m \
	app/ui/MGLiquidGlassView.m \
	app/ui/MGAvatarView.m \
	app/ui/MGIconCatalog.m \
	app/ui/MGEmojiLabel.m \
	app/ui/MGLottieView.m \
	app/ui/MGAlertSheet.m \
	app/ui/MGAttachmentSheet.m \
	app/ui/MGEmojiPanelView.m \
	app/ui/MGAnimation.m \
	app/ui/MGBubbleCache.m \
	app/ui/MGChatPreviewView.m \
	app/ui/MGMediaViewerView.m \
	app/ui/MGVideoPlayerView.m \
	app/ui/MGHEVCVideoView.m \
	app/ui/MGMP4Demuxer.c \
	app/ui/MGMusicPlayer.m \
	app/ui/MGTelegramPlayerUI.m \
	app/bridge/MGSession.m \
	app/features/auth/MGAuthViewController.m \
	app/features/gate/MGVersionGateViewController.m \
	app/features/tabs/MGMainTabController.m \
	app/features/chats/MGChatListViewController.m \
	app/features/chats/MGComposeViewController.m \
	app/features/chat/MGChatViewController.m \
	app/features/profile/MGProfileViewController.m \
	app/features/contacts/MGContactsViewController.m \
	app/features/calls/MGCallsViewController.m \
	app/features/settings/MGSettingsKit.m \
	app/features/settings/MGSettingsViewController.m \
	app/features/settings/MGEditProfileViewController.m \
	app/features/settings/MGNotificationsViewController.m \
	app/features/settings/MGPrivacyViewController.m \
	app/features/settings/MGBlockedPeersViewController.m \
	app/features/settings/MGDataAndStorageViewController.m \
	app/features/settings/MGFoldersViewController.m \
	app/features/settings/MGStickersViewController.m \
	app/features/settings/MGAppearanceViewController.m \
	app/features/settings/MGAppearanceDetailControllers.m \
	app/features/settings/MGWallpaperViewController.m \
	app/features/settings/MGAccentColorViewController.m \
	app/features/settings/MGLanguageViewController.m \
	app/features/settings/MGDevicesViewController.m \
	app/features/settings/MGStorageUsageViewController.m \
	app/lifecycle/MGAppDelegate.m \
	app/lifecycle/main.m

MG_INCLUDES := \
	-Icore/base \
	-Icore/crypto \
	-Icore/tl \
	-Icore/tl/generated \
	-Icore/mtproto \
	-Icore/storage \
	-Icore/client \
	-Icore/layout \
	-Ibuild/generated \
	-Iapp/platform \
	-Iapp/theme \
	-Iapp/ui \
	-Iapp/bridge \
	-Iapp/features/auth \
	-Iapp/features/gate \
	-Iapp/features/tabs \
	-Iapp/features/chats \
	-Iapp/features/chat \
	-Iapp/features/profile \
	-Iapp/features/contacts \
	-Iapp/features/calls \
	-Iapp/features/settings \
	-Iapp/lifecycle \
	-Ithird_party/libwebp \
	-Ithird_party/libwebp/src \
	-Ithird_party/opus \
	-Ithird_party/opus/include \
	-Ithird_party/opus/celt \
	-Ithird_party/opus/silk \
	-Ithird_party/opus/silk/float \
	-Ithird_party/opus/src \
	-Ithird_party/rlottie/inc \
	-Ithird_party/rlottie/src \
	-Ithird_party/rlottie/src/lottie \
	-Ithird_party/rlottie/src/vector \
	-Ithird_party/rlottie/src/vector/freetype \
	-Ithird_party/rlottie/src/vector/stb \
	-Ithird_party/ffmpeg/include

MuraGramMobile_CFLAGS := \
	-Wno-deprecated-module-dot-map \
	-Wno-deprecated-declarations \
	-Wno-unused-function \
	-Wno-unused-parameter \
	-Wno-sign-compare \
	-DOPUS_BUILD \
	-DHAVE_ALLOCA_H \
	-DUSE_ALLOCA \
	-DFLOATING_POINT \
	-fblocks \
	-O3 \
	-fomit-frame-pointer \
	-DNDEBUG \
	$(MG_INCLUDES)

MuraGramMobile_OBJCFLAGS := -fno-objc-arc
MuraGramMobile_CCFLAGS := -std=c++14 -O3 -fomit-frame-pointer -DNDEBUG -w -fno-modules -fno-exceptions -fno-rtti -DRLOTTIE_NO_NEON -stdlib=libc++ -isystem /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/c++/v1 -Ithird_party/rlottie/inc -Ithird_party/rlottie/src -Ithird_party/rlottie/src/lottie -Ithird_party/rlottie/src/vector -Ithird_party/rlottie/src/vector/freetype -Ithird_party/rlottie/src/vector/stb
MuraGramMobile_LDFLAGS := -Wl,-ld_classic -Wl,-dead_strip third_party/ffmpeg/lib/libavcodec.a third_party/ffmpeg/lib/libavutil.a
MuraGramMobile_LIBS := sqlite3 z iconv c++ c++abi
MuraGramMobile_LIBRARIES := sqlite3 z iconv c++ c++abi
MuraGramMobile_FRAMEWORKS := UIKit Foundation CoreGraphics CoreText QuartzCore Security AVFoundation CoreMedia CoreVideo MediaPlayer ImageIO Accelerate

MuraGramMobile_RESOURCE_FILES := $(wildcard resources/AppIcons/*.png) $(wildcard resources/LaunchImages/*.png)

include $(THEOS_MAKE_PATH)/application.mk

before-all::
	@python3 scripts/gen_credentials.py build/generated/mg_credentials.h

after-stage::
	@mkdir -p "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/en.lproj"
	@mkdir -p "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/ru.lproj"
	@cp -f resources/Info.plist "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/Info.plist"
	@cp -f resources/PhoneCountries.txt "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/PhoneCountries.txt"
	@cp -f resources/en.lproj/Localizable.strings "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/en.lproj/"
	@cp -f resources/ru.lproj/Localizable.strings "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/ru.lproj/"
	@if [ -d resources/AppIcons ]; then cp -f resources/AppIcons/*.png "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/" 2>/dev/null || true; fi
	@if [ -d resources/Assets ]; then cp -f resources/Assets/*.png resources/Assets/*.tgs "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/" 2>/dev/null || true; fi
	@if [ -d resources/Emoji/72x72 ]; then mkdir -p "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/Emoji/72x72"; cp -f resources/Emoji/72x72/*.png "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/Emoji/72x72/" 2>/dev/null || true; fi
	@if [ -d resources/Emoji ]; then cp -f resources/Emoji/LICENSE-*.txt "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/" 2>/dev/null || true; fi
	@if [ -d resources/LaunchImages ]; then cp -f resources/LaunchImages/*.png "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/" 2>/dev/null || true; fi
	@if [ -d resources/Wallpapers ]; then cp -f resources/Wallpapers/* "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/" 2>/dev/null || true; fi
	@if [ -d resources/StaticGlass ]; then mkdir -p "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/StaticGlass"; cp -f resources/StaticGlass/*.bin "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app/StaticGlass/" 2>/dev/null || true; fi

.PHONY: tlgen test ipa
ipa: package
	@true
tlgen:
	python3 tools/tlgen.py --out core/tl/generated schemas/api.tl schemas/mtproto.tl

test:
	@mkdir -p build/generated
	@python3 scripts/gen_credentials.py build/generated/mg_credentials.h
	clang -std=c99 -O2 -Wall -Wextra -Werror -Wno-unused-function -Wno-deprecated-declarations \
		$(MG_INCLUDES) \
		tests/test_core.c \
		core/base/mg_status.c core/base/mg_bytes.c core/base/mg_arena.c core/base/mg_random.c \
		core/crypto/mg_crypto.c \
		core/tl/mg_tl.c core/tl/generated/mg_tl_schema_data.c \
		core/mtproto/mg_mt_keys.c core/mtproto/mg_mt_msg.c core/mtproto/mg_mt_transport.c core/mtproto/mg_mt_handshake.c core/mtproto/mg_mt_client.c \
		core/storage/mg_store.c core/client/mg_client.c core/client/mg_version_gate.c core/layout/mg_layout_rules.c core/layout/mg_qr.c \
		-framework Security -framework CoreFoundation -lsqlite3 -lz \
		-o build/test_core
	./build/test_core
