LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)

# use "bring your own device" (BYOD) features (also see USE_BYOD in
# MainActivity.java)
engine_USE_BYOD := true

engine_CHARON_PLUGINS := android-log socket-default openssl nonce \
	pkcs1 pem x509 xcbc kdf revocation \
	eap-identity eap-mschapv2 eap-md5 eap-gtc eap-tls

ifneq ($(engine_USE_BYOD),)
engine_BYOD_PLUGINS := eap-ttls eap-tnc tnc-imc tnc-tnccs tnccs-20
endif

engine_PLUGINS := $(engine_CHARON_PLUGINS) \
	$(engine_BYOD_PLUGINS)

engine_DIR := engine

# includes
engine_PATH := $(LOCAL_PATH)/$(engine_DIR)
openssl_PATH := $(LOCAL_PATH)/openssl/include

include $(engine_PATH)/common.mk

# CFLAGS (partially from a configure run using droid-gcc)
engine_CFLAGS := \
	-Wall \
	-Wextra \
	-Wno-format \
	-Wno-pointer-sign \
	-Wno-pointer-arith \
	-Wno-sign-compare \
	-Wno-strict-aliasing \
	-Wno-unused-parameter \
	-Wno-missing-field-initializers \
	-Wno-self-assign \
	-DHAVE___BOOL \
	-DHAVE_STDBOOL_H \
	-DHAVE_ALLOCA_H \
	-DHAVE_ALLOCA \
	-DHAVE_CLOCK_GETTIME \
	-DHAVE_DLADDR \
	-DHAVE_PRCTL \
	-DHAVE_LINUX_UDP_H \
	-DHAVE_STRUCT_SADB_X_POLICY_SADB_X_POLICY_PRIORITY \
	-DHAVE_IPSEC_MODE_BEET \
	-DHAVE_IPSEC_DIR_FWD \
	-DHAVE_IN6ADDR_ANY \
	-DHAVE_IN6_PKTINFO \
	-DHAVE_NETINET_IP6_H \
	-DCONFIG_H_INCLUDED \
	-DMONOLITHIC \
	-DUSE_IKEV1 \
	-DUSE_IKEV2 \
	-DUSE_BUILTIN_PRINTF \
	-DDEBUG \
	-DCHARON_UDP_PORT=0 \
	-DCHARON_NATT_PORT=0 \
	-DVERSION=\"$(engine_VERSION)\" \
	-DDEV_RANDOM=\"/dev/random\" \
	-DDEV_URANDOM=\"/dev/urandom\"

ifneq ($(engine_USE_BYOD),)
engine_CFLAGS += -DUSE_BYOD
endif

engine_BUILD := \
	openssl \
	libandroidbridge \
	$(engine_DIR)/libipsec \
	$(engine_DIR)/libbike \
	$(engine_DIR)/libbcore

ifneq ($(engine_USE_BYOD),)
engine_BUILD += \
	$(engine_DIR)/libtnccs \
	$(engine_DIR)/libtncif \
	$(engine_DIR)/libimcv \
	$(engine_DIR)/libtpmtss
endif

include $(addprefix $(LOCAL_PATH)/,$(addsuffix /Android.mk, \
		$(engine_BUILD)))
