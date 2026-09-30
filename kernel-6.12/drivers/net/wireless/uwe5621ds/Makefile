# UWE5621DS WiFi/BT driver for Rockchip RK3576 (Linux 6.12, SDIO)
obj-$(CONFIG_RK_WIFI_DEVICE_UWE5621) += unisocwcn/
obj-$(CONFIG_WLAN_UWE5621) += unisocwifi/
obj-$(CONFIG_TTY_OVERY_SDIO) += tty-sdio/

UNISOCWCN_DIR := $(shell cd $(src)/unisocwcn/ && /bin/pwd)
UNISOC_BSP_INCLUDE := $(UNISOCWCN_DIR)/include
export UNISOC_BSP_INCLUDE

TARGET_BUILD_VARIANT := eng
export TARGET_BUILD_VARIANT

UNISOC_FW_PATH_CONFIG := "/lib/firmware/uwe5621ds/"
export UNISOC_FW_PATH_CONFIG
UNISOC_WIFI_CUS_CONFIG := $(UNISOC_FW_PATH_CONFIG)
export UNISOC_WIFI_CUS_CONFIG
