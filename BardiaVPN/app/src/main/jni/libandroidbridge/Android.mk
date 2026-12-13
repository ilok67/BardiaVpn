LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)

# copy-n-paste from Makefile.am
LOCAL_SRC_FILES := \
android_jni.c \
backend/android_attr.c \
backend/android_creds.c \
backend/android_fetcher.c \
backend/android_dns_proxy.c \
backend/android_private_key.c \
backend/android_scheduler.c \
backend/android_service.c \
charonservice.c \
kernel/android_ipsec.c \
kernel/android_net.c \
kernel/network_manager.c \
vpnservice_builder.c

ifneq ($(engine_USE_BYOD),)
LOCAL_SRC_FILES += \
byod/imc_android_state.c \
byod/imc_android.c
endif

# build libandroidbridge -------------------------------------------------------

LOCAL_C_INCLUDES += \
	$(engine_PATH)/libipsec \
	$(engine_PATH)/libbike \
	$(engine_PATH)/libbcore

ifneq ($(engine_USE_BYOD),)
LOCAL_C_INCLUDES += \
	$(engine_PATH)/libimcv \
	$(engine_PATH)/libtncif \
	$(engine_PATH)/libtnccs \
	$(engine_PATH)/libtpmtss \
	$(engine_PATH)/libtls
endif

LOCAL_CFLAGS := $(engine_CFLAGS) \
	-DPLUGINS='"$(engine_CHARON_PLUGINS)"'

ifneq ($(engine_USE_BYOD),)
LOCAL_CFLAGS += -DPLUGINS_BYOD='"$(engine_BYOD_PLUGINS)"'
endif

LOCAL_MODULE := libandroidbridge

LOCAL_MODULE_TAGS := optional

LOCAL_ARM_MODE := arm

LOCAL_PRELINK_MODULE := false

LOCAL_LDLIBS := -llog

LOCAL_SHARED_LIBRARIES := libbcore libipsec libbike

ifneq ($(engine_USE_BYOD),)
LOCAL_SHARED_LIBRARIES += libimcv libtncif libtnccs libtpmtss
endif

include $(BUILD_SHARED_LIBRARY)
