// SPDX-License-Identifier: GPL-2.0-only
/*
 * Spreadtrum/Unisoc UWE5621 marlin BT ttyBT* hooks.
 */

#include <net/bluetooth/bluetooth.h>
#include <net/bluetooth/hci_core.h>

#include "hci_sprd.h"

static int sprd_post_init(struct hci_dev *hdev)
{
	return sprd_load_bt_calib(hdev);
}

void sprd_ttybt_hci_init(struct hci_dev *hdev, const char *tty_name)
{
	if (!tty_name || strncmp(tty_name, "ttyBT", 5))
		return;

	bt_dev_info(hdev, "sprd: ttyBT init on %s", tty_name);
	hdev->post_init = sprd_post_init;
}
EXPORT_SYMBOL_GPL(sprd_ttybt_hci_init);
