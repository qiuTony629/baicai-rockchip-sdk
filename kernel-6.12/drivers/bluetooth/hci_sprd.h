/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef __HCI_SPRD_H
#define __HCI_SPRD_H

struct hci_dev;

void sprd_ttybt_hci_init(struct hci_dev *hdev, const char *tty_name);
int sprd_load_bt_calib(struct hci_dev *hdev);
void sprd_reset_bt_calib(void);

#endif
