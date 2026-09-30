// SPDX-License-Identifier: GPL-2.0+
/* Register the vendor OTP routines using the current driver-model ABI. */
#include <dm.h>
#include <misc.h>

/* The assembly routines use four consecutive 64-bit register pointers. */
struct rk3562_secure_otp_plat {
	void *base;
	void *secure_conf;
	void *mask_addr;
	void *cru_rst_addr;
};

extern int secure_otp_read(struct udevice *dev, int offset, void *buf, int size);
extern int secure_otp_write(struct udevice *dev, int offset, const void *buf,
			    int size);
extern int secure_otp_ioctl(struct udevice *dev, unsigned long request, void *buf);
extern int rockchip_secure_otp_ofdata_to_platdata(struct udevice *dev);
extern const struct udevice_id rockchip_otp_ids[];

static const struct misc_ops rk3562_secure_otp_ops = {
	.read = secure_otp_read,
	.write = secure_otp_write,
	.ioctl = secure_otp_ioctl,
};

/* Do not embed linker-list names or numeric UCLASS IDs in vendor assembly. */
U_BOOT_DRIVER(rockchip_secure_otp) = {
	.name = "rockchip_secure_otp",
	.id = UCLASS_MISC,
	.of_match = rockchip_otp_ids,
	.of_to_plat = rockchip_secure_otp_ofdata_to_platdata,
	.plat_auto = sizeof(struct rk3562_secure_otp_plat),
	.ops = &rk3562_secure_otp_ops,
};
