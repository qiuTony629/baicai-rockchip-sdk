# UWE5621DS on Rockchip RK3576 — SDIO only
PWD := $(shell pwd)

LD_CFLAGS += -D__linux__
EXTRA_CFLAGS = -fno-pic

export CONFIG_WCN_SDIO = y
export CONFIG_WCN_SWD = y

BSP_CHIP_ID := uwe5621
WCN_HW_TYPE := sdio
MODULE_NAME := $(BSP_CHIP_ID)_bsp_$(WCN_HW_TYPE)

ifneq ($(UNISOC_FW_PATH_CONFIG),)
ccflags-y += -DCONFIG_CUSTOMIZE_UNISOC_FW_PATH=\"$(UNISOC_FW_PATH_CONFIG)\"
endif
ifneq ($(UNISOC_DBG_FILESIZE_CONFIG),)
ccflags-y += -DCONFIG_CUSTOMIZE_UNISOC_DBG_FILESIZE=$(UNISOC_DBG_FILESIZE_CONFIG)
endif
ifneq ($(UNISOC_DBG_FILENUM_CONFIG),)
ccflags-y += -DCONFIG_CUSTOMIZE_UNISOC_DBG_FILENUM=$(UNISOC_DBG_FILENUM_CONFIG)
endif
ifneq ($(UNISOC_DBG_PATH_CONFIG),)
ccflags-y += -DCONFIG_CUSTOMIZE_UNISOC_DBG_PATH=\"$(UNISOC_DBG_PATH_CONFIG)\"
endif
ifneq ($(UNISOC_SDIO_IRQ_TYPE_CONFIG),)
ccflags-y += -DCONFIG_CUSTOMIZE_SDIO_IRQ_TYPE=$(UNISOC_SDIO_IRQ_TYPE_CONFIG)
endif

ccflags-y += -DCONFIG_WCN_SDIO
ccflags-y += -DCONFIG_WCN_SLP
ccflags-y += -DCONFIG_WCN_SWD
ccflags-y += -DCONFIG_WCN_BOOT
ccflags-y += -DCONFIG_WCN_UTILS
ccflags-y += -DCONFIG_CHECK_DRIVER_BY_CHIPID

ccflags-y += -I$(src)/include/
ccflags-y += -I$(src)/platform/
ccflags-y += -I$(src)/platform/rf/

# Rockchip RK3576 board
ccflags-y += -DCONFIG_RK_BOARD
ccflags-y += -DCONFIG_WCN_PARSE_DTS
ccflags-y += -Wno-error=missing-prototypes

ifdef CONFIG_WCN_BSP_DRIVER_BUILDIN
obj-y := $(MODULE_NAME).o
else
obj-m := $(MODULE_NAME).o
endif

$(MODULE_NAME)-y += wcn_bus.o \
			platform/wcn_boot.o \
			platform/wcn_dump.o \
			platform/bufring.o \
			platform/wcn_txrx.o \
			platform/wcn_op.o \
			platform/wcn_parn_parser.o \
			platform/rdc_debug.o \
			platform/wcn_log.o \
			platform/wcn_misc.o \
			platform/wcn_procfs.o \
			platform/loopcheck.o \
			platform/wcn_swd_dp.o \
			sdio/sdiohal_main.o \
			sdio/sdiohal_common.o \
			sdio/sdiohal_tx.o \
			sdio/sdiohal_rx.o \
			sdio/sdio_v3.o \
			sdio/sdiohal_ctl.o \
			sleep/sdio_int.o \
			sleep/slp_mgr.o \
			sleep/slp_sdio.o \
			sleep/slp_test.o \
			platform/mem_pd_mgr.o

KDIR ?= /lib/modules/$(shell uname -r)/build
ARCH ?= arm64
CROSS_COMPILE ?=

EXTRA_CFLAGS += -I$(src)/include -D__linux__

all:
	$(MAKE) ARCH=$(ARCH) CROSS_COMPILE=$(CROSS_COMPILE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean
	$(RM) Module.markers modules.order
