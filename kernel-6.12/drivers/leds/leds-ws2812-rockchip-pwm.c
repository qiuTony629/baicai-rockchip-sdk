// SPDX-License-Identifier: GPL-2.0
/*
 * WS2812 LED driver using Rockchip PWM wave generator
 *
 * Drives one or more WS2812/NeoPixel LEDs on a single data line via the
 * Rockchip PWM v4 hardware wave table (rockchip_pwm_set_wave).
 */

#include <linux/delay.h>
#include <linux/kernel.h>
#include <linux/led-class-multicolor.h>
#include <linux/leds.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/netdevice.h>
#include <linux/notifier.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/pm.h>
#include <linux/pwm.h>
#include <linux/pwm-rockchip.h>
#include <linux/random.h>
#include <linux/rtnetlink.h>
#include <linux/workqueue.h>

#define WS2812_BIT_PERIOD_NS	1250
#define WS2812_T0H_NS		400
#define WS2812_T1H_NS		800
#define WS2812_RESET_US		300
#define WS2812_RESET_SLOTS	DIV_ROUND_UP(WS2812_RESET_US * NSEC_PER_USEC, \
					     WS2812_BIT_PERIOD_NS)
#define WS2812_MAX_LEDS		8
#define WS2812_WAVE_TABLE_MAX	512
#define WS2812_DEFAULT_CLK_RATE	80000000UL
#define WS2812_DEFAULT_LIMIT	32

struct ws2812_led {
	struct led_classdev_mc mc_cdev;
	struct mc_subled subleds[3];
	struct fwnode_handle *fwnode;
	u8 grb[3];
	u8 brightness_limit;
	bool random_color_boot;
	bool status_led;
	u8 color_standby[3];
	u8 color_network[3];
	u8 color_idle[3];
	char netdev_name[IFNAMSIZ];
};

struct ws2812_priv {
	struct device *dev;
	struct pwm_device *pwm;
	struct mutex lock;
	struct ws2812_led *leds;
	int num_leds;
	int status_led_idx;
	u64 *wave_table;
	unsigned long wave_clk_rate;
	struct work_struct update_work;
	bool suspended;
	bool net_carrier;
	bool ready;
	bool wave_enabled;
	bool notifier_registered;
	struct notifier_block netdev_nb;
};

static void ws2812_sync_grb_from_mc(struct ws2812_led *led)
{
	struct led_classdev_mc *mc = &led->mc_cdev;
	struct led_classdev *cdev = &mc->led_cdev;
	unsigned int max = cdev->max_brightness;
	int i;

	for (i = 0; i < mc->num_colors; i++) {
		unsigned int val = min(mc->subled_info[i].brightness, max);
		u8 byte = DIV_ROUND_CLOSEST(val * 255, max);

		switch (mc->subled_info[i].color_index) {
		case LED_COLOR_ID_GREEN:
			led->grb[0] = byte;
			break;
		case LED_COLOR_ID_RED:
			led->grb[1] = byte;
			break;
		case LED_COLOR_ID_BLUE:
			led->grb[2] = byte;
			break;
		default:
			break;
		}
	}
}

static void ws2812_set_grb_from_rgb(struct ws2812_led *led, const u8 rgb[3])
{
	led->grb[0] = rgb[1];
	led->grb[1] = rgb[0];
	led->grb[2] = rgb[2];
}

static int ws2812_parse_rgb(struct fwnode_handle *fwnode, const char *prop,
			    u8 rgb[3])
{
	u32 values[3];

	if (fwnode_property_read_u32_array(fwnode, prop, values, 3))
		return -EINVAL;

	rgb[0] = clamp_val(values[0], 0U, 255U);
	rgb[1] = clamp_val(values[1], 0U, 255U);
	rgb[2] = clamp_val(values[2], 0U, 255U);

	return 0;
}

static void ws2812_build_wave_table(struct ws2812_priv *priv)
{
	int bit_idx = 0;
	int led, b, bit;

	for (led = 0; led < priv->num_leds; led++) {
		struct ws2812_led *pixel = &priv->leds[led];

		for (b = 0; b < 3; b++) {
			u8 byte = DIV_ROUND_CLOSEST(pixel->grb[b] *
						   pixel->brightness_limit, 255);

			if (pixel->grb[b] && !byte)
				byte = 1;

			for (bit = 7; bit >= 0; bit--) {
				bool one = byte & BIT(bit);

				priv->wave_table[bit_idx] = one ?
					WS2812_T1H_NS : WS2812_T0H_NS;
				bit_idx++;
			}
		}
	}

	for (b = 0; b < WS2812_RESET_SLOTS; b++) {
		priv->wave_table[bit_idx] = 0;
		bit_idx++;
	}
}

static int ws2812_stop_locked(struct ws2812_priv *priv)
{
	struct rockchip_pwm_wave_config config = {
		.clk_src = PWM_SELECT_CLK_PWM,
		.clk_rate = priv->wave_clk_rate,
	};
	struct pwm_state state;
	int ret;

	pwm_get_state(priv->pwm, &state);
	state.enabled = false;
	ret = pwm_apply_might_sleep(priv->pwm, &state);
	if (ret)
		return ret;

	/* Never rewrite wave RAM or change its clock while PWM is running. */
	if (priv->wave_enabled) {
		ret = rockchip_pwm_set_wave(priv->pwm, &config);
		if (ret)
			return ret;
		priv->wave_enabled = false;
	}

	usleep_range(WS2812_RESET_US, WS2812_RESET_US + 100);
	return 0;
}

static int ws2812_transmit_locked(struct ws2812_priv *priv)
{
	struct rockchip_pwm_wave_table wave_table;
	struct rockchip_pwm_wave_config wave_config = {};
	struct pwm_state state;
	int total_bits = priv->num_leds * 24;
	int total = total_bits + WS2812_RESET_SLOTS;
	int ret;

	ret = ws2812_stop_locked(priv);
	if (ret)
		return ret;

	ws2812_build_wave_table(priv);

	wave_table.table = priv->wave_table;
	wave_table.offset = 0;
	wave_table.len = total;

	wave_config.wave_table = &wave_table;
	wave_config.clk_src = PWM_SELECT_CLK_PWM;
	wave_config.mem_clk_src = PWM_SELECT_CLK_PWM_OSC;
	wave_config.width_mode = PWM_WAVE_TABLE_8BITS_WIDTH;
	wave_config.update_mode = PWM_WAVE_INCREASING;
	wave_config.enable = true;
	wave_config.duty_en = true;
	wave_config.period_en = false;
	wave_config.clk_rate = priv->wave_clk_rate;
	/* RPT is zero-based: advance the table after every PWM period. */
	wave_config.rpt = 0;
	wave_config.duty_min = 0;
	wave_config.duty_max = total - 1;

	ret = rockchip_pwm_set_wave(priv->pwm, &wave_config);
	if (ret) {
		dev_err(priv->dev, "failed to configure wave generator: %d\n", ret);
		return ret;
	}
	priv->wave_enabled = true;

	pwm_get_state(priv->pwm, &state);
	state.period = WS2812_BIT_PERIOD_NS;
	state.duty_cycle = 0;
	state.polarity = PWM_POLARITY_NORMAL;
	state.enabled = true;
#ifdef CONFIG_PWM_ROCKCHIP_ONESHOT
	state.oneshot_count = 0;
	state.oneshot_repeat = 0;
	state.duty_offset = 0;
#endif
	ret = pwm_apply_might_sleep(priv->pwm, &state);
	if (ret) {
		dev_err(priv->dev, "failed to enable PWM output: %d\n", ret);
		ws2812_stop_locked(priv);
		return ret;
	}

	/* Repeat complete frames in hardware; a sleep cannot locate a frame end. */
	return 0;
}

static void ws2812_update_work(struct work_struct *work)
{
	struct ws2812_priv *priv = container_of(work, struct ws2812_priv, update_work);

	mutex_lock(&priv->lock);
	if (priv->ready && !priv->suspended) {
		int ret = ws2812_transmit_locked(priv);

		if (ret)
			dev_err_ratelimited(priv->dev, "failed to update LEDs: %d\n", ret);
	}
	mutex_unlock(&priv->lock);
}

static void ws2812_queue_update(struct ws2812_priv *priv)
{
	schedule_work(&priv->update_work);
}

static void ws2812_status_update_locked(struct ws2812_priv *priv)
{
	struct ws2812_led *led;
	const u8 *color;

	if (priv->status_led_idx < 0)
		return;

	led = &priv->leds[priv->status_led_idx];

	if (priv->suspended)
		color = led->color_standby;
	else if (priv->net_carrier)
		color = led->color_network;
	else
		color = led->color_idle;

	for (int i = 0; i < 3; i++)
		led->subleds[i].intensity = color[i];
	led_mc_calc_color_components(&led->mc_cdev,
				     led->mc_cdev.led_cdev.brightness);
	ws2812_sync_grb_from_mc(led);
}

static int ws2812_mc_set(struct led_classdev *cdev, enum led_brightness brightness)
{
	struct led_classdev_mc *mc = lcdev_to_mccdev(cdev);
	struct ws2812_led *led = container_of(mc, struct ws2812_led, mc_cdev);
	struct ws2812_priv *priv = dev_get_drvdata(cdev->dev->parent);

	mutex_lock(&priv->lock);
	if (led->status_led && priv->suspended)
		ws2812_status_update_locked(priv);
	else {
		led_mc_calc_color_components(mc, brightness);
		ws2812_sync_grb_from_mc(led);
	}
	if (priv->ready && !priv->suspended)
		ws2812_queue_update(priv);
	mutex_unlock(&priv->lock);

	return 0;
}

static void ws2812_random_boot_color(struct ws2812_led *led)
{
	u8 rgb[3];
	int i;

	get_random_bytes(rgb, sizeof(rgb));
	if (!rgb[0] && !rgb[1] && !rgb[2])
		rgb[0] = 128;

	for (i = 0; i < 3; i++)
		led->subleds[i].intensity = rgb[i];

	ws2812_set_grb_from_rgb(led, rgb);
}

static int ws2812_register_led(struct ws2812_priv *priv, struct ws2812_led *led,
			       struct fwnode_handle *fwnode)
{
	struct led_init_data init_data = {};
	struct led_classdev *cdev;
	const char *netdev;
	u32 limit = WS2812_DEFAULT_LIMIT;
	int ret;

	led->fwnode = fwnode;
	fwnode_property_read_u32(fwnode, "rockchip,brightness-limit", &limit);
	if (!limit || limit > 255)
		return dev_err_probe(priv->dev, -EINVAL, "brightness limit must be 1..255\n");
	led->brightness_limit = limit;
	led->mc_cdev.subled_info = led->subleds;
	led->mc_cdev.num_colors = 3;
	led->subleds[0].color_index = LED_COLOR_ID_RED;
	led->subleds[1].color_index = LED_COLOR_ID_GREEN;
	led->subleds[2].color_index = LED_COLOR_ID_BLUE;

	for (int i = 0; i < 3; i++)
		led->subleds[i].intensity = 255;

	cdev = &led->mc_cdev.led_cdev;
	cdev->max_brightness = 255;
	cdev->brightness_set_blocking = ws2812_mc_set;
	cdev->flags = LED_CORE_SUSPENDRESUME;

	led->random_color_boot = fwnode_property_read_bool(fwnode,
							   "rockchip,random-color-at-boot");
	led->status_led = fwnode_property_read_bool(fwnode, "rockchip,status-led");

	if (led->status_led) {
		static const u8 default_standby[] = { 255, 160, 0 };
		static const u8 default_network[] = { 0, 255, 0 };
		static const u8 default_idle[] = { 0, 0, 128 };

		memcpy(led->color_standby, default_standby, 3);
		memcpy(led->color_network, default_network, 3);
		memcpy(led->color_idle, default_idle, 3);
		ws2812_parse_rgb(fwnode, "rockchip,color-standby", led->color_standby);
		ws2812_parse_rgb(fwnode, "rockchip,color-network", led->color_network);
		ws2812_parse_rgb(fwnode, "rockchip,color-idle", led->color_idle);

		if (fwnode_property_read_string(fwnode, "netdev", &netdev))
			strscpy(led->netdev_name, "eth0", IFNAMSIZ);
		else
			strscpy(led->netdev_name, netdev, IFNAMSIZ);
	}

	if (led->random_color_boot)
		ws2812_random_boot_color(led);
	else if (led->status_led) {
		for (int i = 0; i < 3; i++)
			led->subleds[i].intensity = led->color_idle[i];
		ws2812_set_grb_from_rgb(led, led->color_idle);
	} else
		memset(led->grb, 0, sizeof(led->grb));
	if (led->random_color_boot || led->status_led)
		cdev->brightness = LED_FULL;

	init_data.fwnode = fwnode;
	ret = devm_led_classdev_multicolor_register_ext(priv->dev, &led->mc_cdev,
							&init_data);
	if (ret)
		return dev_err_probe(priv->dev, ret, "failed to register ws2812 led\n");

	return 0;
}

static int ws2812_netdev_event(struct notifier_block *nb, unsigned long event,
			       void *ptr)
{
	struct net_device *dev = netdev_notifier_info_to_dev(ptr);
	struct ws2812_priv *priv = container_of(nb, struct ws2812_priv, netdev_nb);
	struct ws2812_led *led;
	bool carrier;

	if (priv->status_led_idx < 0)
		return NOTIFY_DONE;

	led = &priv->leds[priv->status_led_idx];
	if (strncmp(dev->name, led->netdev_name, IFNAMSIZ))
		return NOTIFY_DONE;

	switch (event) {
	case NETDEV_UP:
	case NETDEV_CHANGE:
	case NETDEV_DOWN:
		break;
	default:
		return NOTIFY_DONE;
	}

	carrier = netif_running(dev) && netif_carrier_ok(dev);
	mutex_lock(&priv->lock);
	if (carrier == priv->net_carrier) {
		mutex_unlock(&priv->lock);
		return NOTIFY_DONE;
	}
	priv->net_carrier = carrier;
	ws2812_status_update_locked(priv);
	if (priv->ready && !priv->suspended)
		ws2812_queue_update(priv);
	mutex_unlock(&priv->lock);

	return NOTIFY_DONE;
}

static void ws2812_check_initial_carrier(struct ws2812_priv *priv)
{
	struct ws2812_led *led;
	struct net_device *dev;

	if (priv->status_led_idx < 0)
		return;

	led = &priv->leds[priv->status_led_idx];
	rtnl_lock();
	dev = dev_get_by_name(&init_net, led->netdev_name);
	mutex_lock(&priv->lock);
	priv->net_carrier = dev && netif_running(dev) && netif_carrier_ok(dev);
	ws2812_status_update_locked(priv);
	mutex_unlock(&priv->lock);
	if (dev)
		dev_put(dev);
	rtnl_unlock();
}

static void ws2812_cleanup(void *data)
{
	struct ws2812_priv *priv = data;
	int ret;

	mutex_lock(&priv->lock);
	priv->ready = false;
	mutex_unlock(&priv->lock);

	if (priv->notifier_registered) {
		unregister_netdevice_notifier(&priv->netdev_nb);
		priv->notifier_registered = false;
	}
	cancel_work_sync(&priv->update_work);

	mutex_lock(&priv->lock);
	ret = ws2812_stop_locked(priv);
	mutex_unlock(&priv->lock);
	if (ret)
		dev_err(priv->dev, "failed to stop PWM: %d\n", ret);
}

static int ws2812_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct ws2812_priv *priv;
	int count = 0;
	int idx = 0;
	int ret;

	priv = devm_kzalloc(dev, sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;

	priv->dev = dev;
	priv->status_led_idx = -1;
	priv->wave_clk_rate = WS2812_DEFAULT_CLK_RATE;
	mutex_init(&priv->lock);
	INIT_WORK(&priv->update_work, ws2812_update_work);

	device_for_each_child_node_scoped(dev, child)
		count++;

	if (!count || count > WS2812_MAX_LEDS)
		return dev_err_probe(dev, -EINVAL, "invalid number of ws2812 leds: %d\n", count);

	priv->num_leds = count;
	priv->leds = devm_kcalloc(dev, count, sizeof(*priv->leds), GFP_KERNEL);
	priv->wave_table = devm_kcalloc(dev, WS2812_WAVE_TABLE_MAX, sizeof(*priv->wave_table),
				      GFP_KERNEL);
	if (!priv->leds || !priv->wave_table)
		return -ENOMEM;

	priv->pwm = devm_pwm_get(dev, NULL);
	if (IS_ERR(priv->pwm))
		return dev_err_probe(dev, PTR_ERR(priv->pwm), "failed to get pwm\n");

	{
		u32 clk_rate = WS2812_DEFAULT_CLK_RATE;

		fwnode_property_read_u32(dev_fwnode(dev), "rockchip,wave-clk-rate",
					 &clk_rate);
		priv->wave_clk_rate = clk_rate;
	}
	/* Keep converted duty entries within eight bits, including clock rounding. */
	if (!priv->wave_clk_rate || priv->wave_clk_rate > 100000000UL)
		return dev_err_probe(dev, -EINVAL, "wave clock must be 1..100000000 Hz\n");

	platform_set_drvdata(pdev, priv);
	ret = devm_add_action_or_reset(dev, ws2812_cleanup, priv);
	if (ret)
		return ret;

	device_for_each_child_node_scoped(dev, child) {
		ret = ws2812_register_led(priv, &priv->leds[idx], child);
		if (ret)
			return ret;

		if (priv->leds[idx].status_led) {
			if (priv->status_led_idx >= 0)
				return dev_err_probe(dev, -EINVAL, "only one status LED is supported\n");
			priv->status_led_idx = idx;
		}

		idx++;
	}

	if (priv->status_led_idx >= 0) {
		priv->netdev_nb.notifier_call = ws2812_netdev_event;
		ret = register_netdevice_notifier(&priv->netdev_nb);
		if (ret)
			return dev_err_probe(dev, ret, "failed to register network notifier\n");
		priv->notifier_registered = true;

		ws2812_check_initial_carrier(priv);
	}

	mutex_lock(&priv->lock);
	priv->ready = true;
	ws2812_queue_update(priv);
	mutex_unlock(&priv->lock);

	return 0;
}

static void ws2812_remove(struct platform_device *pdev)
{
	ws2812_cleanup(platform_get_drvdata(pdev));
}

static int ws2812_suspend(struct device *dev)
{
	struct ws2812_priv *priv = dev_get_drvdata(dev);
	unsigned long frame_us;
	int ret;

	mutex_lock(&priv->lock);
	priv->suspended = true;
	mutex_unlock(&priv->lock);
	cancel_work_sync(&priv->update_work);

	mutex_lock(&priv->lock);
	ws2812_status_update_locked(priv);
	ret = ws2812_transmit_locked(priv);
	if (!ret) {
		/* Let the standby frame latch before its PWM clocks can be gated. */
		frame_us = DIV_ROUND_UP_ULL((u64)(priv->num_leds * 24 +
					WS2812_RESET_SLOTS) * WS2812_BIT_PERIOD_NS,
					NSEC_PER_USEC);
		usleep_range(frame_us * 2, frame_us * 2 + 100);
		ret = ws2812_stop_locked(priv);
	}
	if (ret) {
		priv->suspended = false;
		ws2812_queue_update(priv);
	}
	mutex_unlock(&priv->lock);

	return ret;
}

static int ws2812_resume(struct device *dev)
{
	struct ws2812_priv *priv = dev_get_drvdata(dev);

	mutex_lock(&priv->lock);
	priv->suspended = false;
	ws2812_status_update_locked(priv);
	ws2812_queue_update(priv);
	mutex_unlock(&priv->lock);

	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(ws2812_pm_ops, ws2812_suspend, ws2812_resume);

static const struct of_device_id ws2812_of_match[] = {
	{ .compatible = "rockchip,ws2812-pwm-wave" },
	{}
};
MODULE_DEVICE_TABLE(of, ws2812_of_match);

static struct platform_driver ws2812_driver = {
	.driver = {
		.name = "leds-ws2812-rockchip-pwm",
		.of_match_table = ws2812_of_match,
		.pm = pm_sleep_ptr(&ws2812_pm_ops),
	},
	.probe = ws2812_probe,
	.remove = ws2812_remove,
	.shutdown = ws2812_remove,
};
module_platform_driver(ws2812_driver);

MODULE_AUTHOR("Baicai LubanCat");
MODULE_DESCRIPTION("WS2812 LED driver via Rockchip PWM wave generator");
MODULE_LICENSE("GPL");
MODULE_ALIAS("platform:leds-ws2812-rockchip-pwm");
