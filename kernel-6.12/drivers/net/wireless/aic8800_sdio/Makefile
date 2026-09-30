# SPDX-License-Identifier: GPL-2.0-only
obj-$(CONFIG_AIC_WLAN_SDIO_SUPPORT) += aic8800_bsp/ aic8800_fdrv/
export CONFIG_USE_FW_REQUEST = n
export CONFIG_PREALLOC_RX_SKB = y
export CONFIG_PREALLOC_TXQ = y
export CONFIG_OOB = n
export CONFIG_GPIO_WAKEUP = n
export CONFIG_RESV_MEM_SUPPORT = y
export CONFIG_PLATFORM_ROCKCHIP = n
export CONFIG_PLATFORM_ROCKCHIP2 = n
export CONFIG_PLATFORM_ALLWINNER = n
export CONFIG_PLATFORM_AMLOGIC = n
export CONFIG_PLATFORM_UBUNTU = y

# Vendor cross-file entry points lack prototypes; keep other diagnostics fatal.
subdir-ccflags-y += -Wno-missing-prototypes -Wno-missing-declarations
