// SPDX-License-Identifier: GPL-2.0-only
/*
 * Spreadtrum/Unisoc UWE5621 marlin BT pskey + RF calibration (vendor HCI).
 * Loads pre-built blobs from /lib/firmware/uwe5621ds/bt_{pskey,rf}.bin.
 */

#include <linux/firmware.h>
#include <linux/kernel.h>
#include <linux/slab.h>

#include <net/bluetooth/bluetooth.h>
#include <net/bluetooth/hci_core.h>

#include "hci_sprd.h"

#define SPRD_HCI_PSKEY		0xFCA0
#define SPRD_HCI_RF_PARA	0xFCA2
#define SPRD_HCI_ENABLE		0xFCA1

#define SPRD_PSKEY_FW		"uwe5621ds/bt_pskey.bin"
#define SPRD_RF_FW		"uwe5621ds/bt_rf.bin"

/* device_class(4) + feature_set(16) */
#define SPRD_PSKEY_BDADDR_OFF	20

static atomic_t sprd_calib_done = ATOMIC_INIT(0);

static int sprd_vendor_cmd(struct hci_dev *hdev, u16 opcode,
			   const void *data, u16 len)
{
	struct sk_buff *skb;

	skb = __hci_cmd_sync(hdev, opcode, len, data, HCI_INIT_TIMEOUT);
	if (IS_ERR(skb))
		return PTR_ERR(skb);

	kfree_skb(skb);
	return 0;
}

int sprd_load_bt_calib(struct hci_dev *hdev)
{
	struct sk_buff *skb;
	const struct firmware *pskey_fw, *rf_fw;
	u8 *pskey, enable[3];
	size_t pskey_len;
	int err;

	if (atomic_read(&sprd_calib_done))
		return 0;

	err = request_firmware(&pskey_fw, SPRD_PSKEY_FW, &hdev->dev);
	if (err) {
		bt_dev_err(hdev, "sprd: pskey firmware %s missing (%d)",
			   SPRD_PSKEY_FW, err);
		return err;
	}

	if (pskey_fw->size < SPRD_PSKEY_BDADDR_OFF + sizeof(bdaddr_t)) {
		bt_dev_err(hdev, "sprd: pskey firmware too small (%zu)",
			   pskey_fw->size);
		release_firmware(pskey_fw);
		return -EINVAL;
	}

	pskey_len = pskey_fw->size;

	pskey = kmemdup(pskey_fw->data, pskey_len, GFP_KERNEL);
	release_firmware(pskey_fw);
	if (!pskey)
		return -ENOMEM;

	bacpy((bdaddr_t *)&pskey[SPRD_PSKEY_BDADDR_OFF], &hdev->bdaddr);

	err = sprd_vendor_cmd(hdev, SPRD_HCI_PSKEY, pskey, pskey_len);
	kfree(pskey);
	if (err) {
		bt_dev_err(hdev, "sprd: pskey load failed (%d)", err);
		return err;
	}

	err = request_firmware(&rf_fw, SPRD_RF_FW, &hdev->dev);
	if (err) {
		bt_dev_err(hdev, "sprd: RF firmware %s missing (%d)",
			   SPRD_RF_FW, err);
		return err;
	}

	err = sprd_vendor_cmd(hdev, SPRD_HCI_RF_PARA, rf_fw->data, rf_fw->size);
	release_firmware(rf_fw);
	if (err) {
		bt_dev_err(hdev, "sprd: RF load failed (%d)", err);
		return err;
	}

	/* DUAL_MODE=0, ENABLE_BT=1 (marlin3 hw_core_enable) */
	enable[0] = 0x00;
	enable[1] = 0x00;
	enable[2] = 0x01;

	err = sprd_vendor_cmd(hdev, SPRD_HCI_ENABLE, enable, sizeof(enable));
	if (err) {
		bt_dev_err(hdev, "sprd: BT enable failed (%d)", err);
		return err;
	}

	atomic_set(&sprd_calib_done, 1);
	bt_dev_info(hdev, "sprd: pskey + RF + enable loaded");

	skb = __hci_cmd_sync(hdev, HCI_OP_RESET, 0, NULL, HCI_INIT_TIMEOUT);
	if (!IS_ERR(skb))
		kfree_skb(skb);
	msleep(200);

	return 0;
}

void sprd_reset_bt_calib(void)
{
	atomic_set(&sprd_calib_done, 0);
}
