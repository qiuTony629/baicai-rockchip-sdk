/* SPDX-License-Identifier: GPL-2.0+ */
/*
 * (C) Copyright 2020 Rockchip Electronics Co., Ltd
 */

#ifndef __CONFIG_RK3528_COMMON_H
#define __CONFIG_RK3528_COMMON_H

#define CFG_CPUID_OFFSET		0xa

#include "rockchip-common.h"

#define CFG_IRAM_BASE			0xfe480000
#define CFG_SYS_SDRAM_BASE		0
#define SDRAM_MAX_SIZE			0xfc000000

#define GICD_BASE			0xfed01000
#define GICC_BASE			0xfed02000

#ifdef CONFIG_ARM_SMP
#define SMP_CPU1			0x1
#define SMP_CPU1_STACK			0x04fe0000
#define SMP_CPU2			0x2
#define SMP_CPU2_STACK			0x05fe0000
#endif

/* secure otp */
#define OTP_UBOOT_ROLLBACK_OFFSET	0x350
#define OTP_UBOOT_ROLLBACK_WORDS	2	/* 64 bits, 2 words */
#define OTP_ALL_ONES_NUM_BITS		32
#define OTP_SECURE_BOOT_ENABLE_ADDR	0x20
#define OTP_SECURE_BOOT_ENABLE_SIZE	1
#define OTP_RSA4096_ENABLE_ADDR		0x21
#define OTP_RSA4096_ENABLE_SIZE		1
#define OTP_RSA_HASH_ADDR		0x180
#define OTP_RSA_HASH_SIZE		32

#define CONFIG_ROCKUSB_G_DNL_PID	0x350c
#define ROCKUSB_FSG_BUFLEN		0x400000

#ifndef ROCKCHIP_DEVICE_SETTINGS
#define ROCKCHIP_DEVICE_SETTINGS
#endif

#define ENV_MEM_LAYOUT_SETTINGS		\
	"scriptaddr=0x00c00000\0"	\
	"script_offset_f=0xffe000\0"	\
	"script_size_f=0x2000\0"	\
	"pxefile_addr_r=0x00e00000\0"	\
	"fdt_over_addr=0x08000000\0"	\
	"fdt_addr_r=0x08300000\0"	\
	"kernel_addr_r=0x00280000\0"	\
	"kernel_addr_c=0x04080000\0"	\
	"env_addr_r=0x0a100000\0"	\
	"ramdisk_addr_r=0x0a200000\0"

#define CFG_EXTRA_ENV_SETTINGS		\
	"fdtfile=" CONFIG_DEFAULT_FDT_FILE "\0"	\
	"partitions=" PARTS_DEFAULT	\
	ENV_MEM_LAYOUT_SETTINGS		\
	ROCKCHIP_DEVICE_SETTINGS	\
	"boot_targets=" BOOT_TARGETS "\0"

#endif /* __CONFIG_RK3528_COMMON_H */
