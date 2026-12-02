# SPDX-License-Identifier: GPL-2.0
# Vendor driver: silence strict Werror noise from legacy Samsung sources.
ccflags-y += -Wno-missing-prototypes -Wno-missing-declarations
ccflags-y += -Wno-unused-function -Wno-vla -Wno-restrict

sec_ts-y := sec_ts_main.o sec_ts_fw.o sec_ts_fn.o sec_ts_selftest.o
obj-$(CONFIG_TOUCHSCREEN_SEC_TS) += sec_ts.o
