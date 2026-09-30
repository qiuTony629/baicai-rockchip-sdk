// SPDX-License-Identifier: GPL-2.0+
/*
 * Copyright (c) 2022 Rockchip Electronics Co., Ltd
 */

#include <debug_uart.h>
#include <asm/io.h>
#include <asm/arch-rockchip/bootrom.h>
#include <asm/arch-rockchip/timer.h>

int sdram_init(void);

void rockchip_stimer_init(void)
{
	u32 rate = CONFIG_COUNTER_FREQUENCY;

	asm volatile("msr cntfrq_el0, %0" : : "r" (rate));
	writel(0, CONFIG_ROCKCHIP_STIMER_BASE + 0x10);
	writel(0xffffffff, CONFIG_ROCKCHIP_STIMER_BASE);
	writel(0xffffffff, CONFIG_ROCKCHIP_STIMER_BASE + 0x4);
	writel(1, CONFIG_ROCKCHIP_STIMER_BASE + 0x10);
}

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
