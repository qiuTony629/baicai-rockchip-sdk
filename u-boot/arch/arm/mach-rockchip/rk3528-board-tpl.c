// SPDX-License-Identifier: GPL-2.0+
/*
 * (C) Copyright 2020 Rockchip Electronics Co., Ltd
 */

#include <debug_uart.h>
#include <asm/arch-rockchip/bootrom.h>
#include <asm/arch-rockchip/timer.h>

int sdram_init(void);

void board_init_f(ulong dummy)
{
#if defined(CONFIG_DEBUG_UART) && defined(CONFIG_TPL_SERIAL)
	debug_uart_init();
#if CONFIG_IS_ENABLED(TPL_BANNER_PRINT)
	printascii("U-Boot TPL board init\n");
#endif
#endif

	rockchip_stimer_init();

	if (sdram_init())
		printascii("sdram_init failed\n");

	back_to_bootrom(BROM_BOOT_NEXTSTAGE);
}
