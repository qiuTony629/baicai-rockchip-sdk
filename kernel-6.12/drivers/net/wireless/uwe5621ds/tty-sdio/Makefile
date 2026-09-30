# UWE5621DS Bluetooth over SDIO (ttyBT)
ccflags-y += -Wno-implicit-fallthrough
ccflags-y += -Wno-error=missing-prototypes

ifneq ($(UNISOC_BSP_INCLUDE),)
ccflags-y += -I$(UNISOC_BSP_INCLUDE)
endif

sprdbt_tty-objs := \
	tty.o \
	rfkill.o \
	lpm.o \
	woble.o \
	alignment/sitm.o \
	dump.o

obj-$(CONFIG_TTY_OVERY_SDIO) += sprdbt_tty.o
