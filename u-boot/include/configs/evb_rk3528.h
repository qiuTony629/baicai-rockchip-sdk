/*
 * SPDX-License-Identifier:     GPL-2.0+
 *
 * Copyright (c) 2020 Rockchip Electronics Co., Ltd
 */

#ifndef __CONFIGS_RK3528_EVB_H
#define __CONFIGS_RK3528_EVB_H

#include <configs/rk3528_common.h>

#ifndef CONFIG_XPL_BUILD

#undef ROCKCHIP_DEVICE_SETTINGS
#define ROCKCHIP_DEVICE_SETTINGS \
		"stdin=serial,usbkbd\0" \
		"stdout=serial,vidconsole\0" \
		"stderr=serial,vidconsole\0"

#endif

#endif /* __CONFIGS_RK3528_EVB_H */
