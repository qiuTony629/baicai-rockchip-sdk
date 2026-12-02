// SPDX-License-Identifier: GPL-2.0 or MIT
/* Copyright 2019 Collabora ltd. */

#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/devfreq.h>
#include <linux/devfreq_cooling.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/pm_opp.h>
#include <linux/regmap.h>
#include <linux/string.h>

#include <drm/drm_managed.h>

#include "panthor_devfreq.h"
#include "panthor_device.h"

/**
 * struct panthor_devfreq - Device frequency management
 */
struct panthor_devfreq {
	/** @devfreq: devfreq device. */
	struct devfreq *devfreq;

	/** @cooling: Optional thermal cooling device (not devm-managed by itself). */
	struct thermal_cooling_device *cooling;

	/** @gov_data: Governor data. */
	struct devfreq_simple_ondemand_data gov_data;

	/** @busy_time: Busy time. */
	ktime_t busy_time;

	/** @idle_time: Idle time. */
	ktime_t idle_time;

	/** @time_last_update: Last update time. */
	ktime_t time_last_update;

	/** @last_busy_state: True if the GPU was busy last time we updated the state. */
	bool last_busy_state;

	/**
	 * @lock: Lock used to protect busy_time, idle_time, time_last_update and
	 * last_busy_state.
	 *
	 * These fields can be accessed concurrently by panthor_devfreq_get_dev_status()
	 * and panthor_devfreq_record_{busy,idle}().
	 */
	spinlock_t lock;
};

static void panthor_devfreq_cooling_destroy(struct drm_device *drm, void *res)
{
	devfreq_cooling_unregister(res);
}

static void panthor_devfreq_update_utilization(struct panthor_devfreq *pdevfreq)
{
	ktime_t now, last;

	now = ktime_get();
	last = pdevfreq->time_last_update;

	if (pdevfreq->last_busy_state)
		pdevfreq->busy_time += ktime_sub(now, last);
	else
		pdevfreq->idle_time += ktime_sub(now, last);

	pdevfreq->time_last_update = now;
}

static int panthor_devfreq_target(struct device *dev, unsigned long *freq,
				  u32 flags)
{
	struct panthor_device *ptdev = dev_get_drvdata(dev);
	struct dev_pm_opp *opp;
	int err;

	opp = devfreq_recommended_opp(dev, freq, flags);
	if (IS_ERR(opp))
		return PTR_ERR(opp);
	dev_pm_opp_put(opp);

	err = dev_pm_opp_set_rate(dev, *freq);
	if (!err)
		ptdev->current_frequency = *freq;

	return err;
}

static void panthor_devfreq_reset(struct panthor_devfreq *pdevfreq)
{
	pdevfreq->busy_time = 0;
	pdevfreq->idle_time = 0;
	pdevfreq->time_last_update = ktime_get();
}

static int panthor_devfreq_get_dev_status(struct device *dev,
					  struct devfreq_dev_status *status)
{
	struct panthor_device *ptdev = dev_get_drvdata(dev);
	struct panthor_devfreq *pdevfreq = ptdev->devfreq;
	unsigned long irqflags;

	status->current_frequency = clk_get_rate(ptdev->clks.core);

	spin_lock_irqsave(&pdevfreq->lock, irqflags);

	panthor_devfreq_update_utilization(pdevfreq);

	status->total_time = ktime_to_ns(ktime_add(pdevfreq->busy_time,
						   pdevfreq->idle_time));

	status->busy_time = ktime_to_ns(pdevfreq->busy_time);

	panthor_devfreq_reset(pdevfreq);

	spin_unlock_irqrestore(&pdevfreq->lock, irqflags);

	drm_dbg(&ptdev->base, "busy %lu total %lu %lu %% freq %lu MHz\n",
		status->busy_time, status->total_time,
		status->busy_time / (status->total_time / 100),
		status->current_frequency / 1000 / 1000);

	return 0;
}

static struct devfreq_dev_profile panthor_devfreq_profile = {
	.timer = DEVFREQ_TIMER_DELAYED,
	.polling_ms = 50, /* ~3 frames */
	.target = panthor_devfreq_target,
	.get_dev_status = panthor_devfreq_get_dev_status,
};

#if IS_ENABLED(CONFIG_ROCKCHIP_OPP)
static int panthor_opp_config_regulators(struct device *dev,
					 struct dev_pm_opp *old_opp,
					 struct dev_pm_opp *new_opp,
					 struct regulator **regulators,
					 unsigned int count)
{
	struct panthor_device *ptdev = dev_get_drvdata(dev);

	return rockchip_opp_config_regulators(dev, old_opp, new_opp, regulators,
					      count, &ptdev->opp_info);
}

static int panthor_opp_config_clks(struct device *dev, struct opp_table *opp_table,
				   struct dev_pm_opp *opp, void *data,
				   bool scaling_down)
{
	struct panthor_device *ptdev = dev_get_drvdata(dev);
	unsigned long rate;

	/*
	 * rockchip_opp_config_clks() expects data = &target_freq.
	 * dev_pm_opp_set_rate() passes that; dev_pm_opp_set_opp() passes NULL.
	 */
	if (!data) {
		if (!opp)
			return -EINVAL;
		rate = dev_pm_opp_get_freq(opp);
		data = &rate;
	}

	return rockchip_opp_config_clks(dev, opp_table, opp, data, scaling_down,
					&ptdev->opp_info);
}

static int panthor_rk3572_set_read_margin(struct device *dev,
					  struct rockchip_opp_info *opp_info,
					  u32 rm)
{
	if (!opp_info->grf || !opp_info->volt_rm_tbl)
		return 0;
	if (rm == opp_info->current_rm || rm == UINT_MAX)
		return 0;

	dev_dbg(dev, "set rm to %d\n", rm);
	regmap_write(opp_info->grf, 0, 0x001c0000 | (rm << 2));
	regmap_write(opp_info->grf, 0x4, 0x001c0000 | (rm << 2));
	regmap_write(opp_info->grf, 0xc, 0x01000100);
	udelay(1);
	regmap_write(opp_info->grf, 0xc, 0x01000000);

	opp_info->current_rm = rm;

	return 0;
}

static int panthor_rk3576_set_read_margin(struct device *dev,
					  struct rockchip_opp_info *opp_info,
					  u32 rm)
{
	if (!opp_info->grf || !opp_info->volt_rm_tbl)
		return 0;
	if (rm == opp_info->current_rm || rm == UINT_MAX)
		return 0;

	dev_dbg(dev, "set rm to %d\n", rm);
	regmap_write(opp_info->grf, 0x3c, 0x001c0000 | (rm << 2));
	regmap_write(opp_info->grf, 0x40, 0x001c0000 | (rm << 2));
	regmap_write(opp_info->grf, 0x48, 0x001c0000 | (rm << 2));

	opp_info->current_rm = rm;

	return 0;
}

static int panthor_rk3588_set_read_margin(struct device *dev,
					  struct rockchip_opp_info *opp_info,
					  u32 rm)
{
	u32 val;
	int ret;

	if (!opp_info->grf || !opp_info->volt_rm_tbl)
		return 0;
	if (rm == opp_info->current_rm || rm == UINT_MAX)
		return 0;

	dev_dbg(dev, "set rm to %d\n", rm);
	ret = regmap_read(opp_info->grf, 0x24, &val);
	if (ret)
		return ret;
	val &= ~0x1c;
	regmap_write(opp_info->grf, 0x24, val | (rm << 2));

	ret = regmap_read(opp_info->grf, 0x28, &val);
	if (ret)
		return ret;
	val &= ~0x1c;
	regmap_write(opp_info->grf, 0x28, val | (rm << 2));

	opp_info->current_rm = rm;

	return 0;
}

static const struct rockchip_opp_data panthor_rk3572_opp_data = {
	.set_read_margin = panthor_rk3572_set_read_margin,
	.config_regulators = panthor_opp_config_regulators,
	.config_clks = panthor_opp_config_clks,
};

static const struct rockchip_opp_data panthor_rk3576_opp_data = {
	.set_read_margin = panthor_rk3576_set_read_margin,
	.set_soc_info = rockchip_opp_set_low_length,
	.config_regulators = panthor_opp_config_regulators,
	.config_clks = panthor_opp_config_clks,
};

static const struct rockchip_opp_data panthor_rk3588_opp_data = {
	.set_read_margin = panthor_rk3588_set_read_margin,
	.config_regulators = panthor_opp_config_regulators,
	.config_clks = panthor_opp_config_clks,
};

static const struct rockchip_opp_data panthor_rockchip_opp_data = {
	.config_clks = panthor_opp_config_clks,
};

static const struct of_device_id panthor_rockchip_opp_of_match[] = {
	{ .compatible = "rockchip,rk3572", .data = &panthor_rk3572_opp_data },
	{ .compatible = "rockchip,rk3572s", .data = &panthor_rk3572_opp_data },
	{ .compatible = "rockchip,rk3576", .data = &panthor_rk3576_opp_data },
	{ .compatible = "rockchip,rk3588", .data = &panthor_rk3588_opp_data },
	{},
};

static void panthor_rockchip_opp_deinit(struct drm_device *ddev, void *data)
{
	struct panthor_device *ptdev = data;

	if (!ptdev->rockchip_opp)
		return;

	rockchip_uninit_opp_table(ptdev->base.dev, &ptdev->opp_info);
	ptdev->rockchip_opp = false;
}

static int panthor_rockchip_opp_init(struct panthor_device *ptdev)
{
	struct device *dev = ptdev->base.dev;
	struct rockchip_opp_info *info = &ptdev->opp_info;
	int ret;

	/* Only engage Rockchip helpers when the SoC is one we know about. */
	if (!of_match_node(panthor_rockchip_opp_of_match, of_root))
		return -ENODEV;

	memset(info, 0, sizeof(*info));
	info->data = &panthor_rockchip_opp_data;
	rockchip_get_opp_data(panthor_rockchip_opp_of_match, info);

	ret = rockchip_init_opp_table(dev, info, "clk_mali", "mali");
	if (ret) {
		DRM_DEV_ERROR(dev, "rockchip_init_opp_table failed: %d\n", ret);
		return ret;
	}

	ptdev->rockchip_opp = true;
	ret = drmm_add_action_or_reset(&ptdev->base, panthor_rockchip_opp_deinit,
				       ptdev);
	if (ret)
		return ret;

	DRM_DEV_INFO(dev, "using Rockchip OPP/PVTPLL for GPU\n");
	return 0;
}
#endif /* CONFIG_ROCKCHIP_OPP */

int panthor_devfreq_init(struct panthor_device *ptdev)
{
	/* There's actually 2 regulators (mali and sram), but the OPP core only
	 * supports one.
	 *
	 * We assume the sram regulator is coupled with the mali one and let
	 * the coupling logic deal with voltage updates.
	 */
	static const char * const reg_names[] = { "mali", NULL };
	struct thermal_cooling_device *cooling;
	struct device *dev = ptdev->base.dev;
	struct panthor_devfreq *pdevfreq;
	struct dev_pm_opp *opp;
	unsigned long cur_freq;
	unsigned long freq = ULONG_MAX;
	int ret;
	bool rockchip = false;

	pdevfreq = drmm_kzalloc(&ptdev->base, sizeof(*pdevfreq), GFP_KERNEL);
	if (!pdevfreq)
		return -ENOMEM;

	ptdev->devfreq = pdevfreq;

#if IS_ENABLED(CONFIG_ROCKCHIP_OPP)
	ret = panthor_rockchip_opp_init(ptdev);
	if (!ret) {
		rockchip = true;
	} else if (ret != -ENODEV) {
		return ret;
	}
#endif

	if (!rockchip) {
		ret = devm_pm_opp_set_regulators(dev, reg_names);
		if (ret) {
			if (ret != -EPROBE_DEFER)
				DRM_DEV_ERROR(dev, "Couldn't set OPP regulators\n");

			return ret;
		}

		ret = devm_pm_opp_of_add_table(dev);
		if (ret)
			return ret;
	}

	spin_lock_init(&pdevfreq->lock);

	panthor_devfreq_reset(pdevfreq);

	cur_freq = clk_get_rate(ptdev->clks.core);

	/* Regulator coupling only takes care of synchronizing/balancing voltage
	 * updates, but the coupled regulator needs to be enabled manually.
	 *
	 * We use devm_regulator_get_enable_optional() and keep the sram supply
	 * enabled until the device is removed, just like we do for the mali
	 * supply, which is enabled when dev_pm_opp_set_opp(dev, opp) is called,
	 * and disabled when the opp_table is torn down, using the devm action.
	 *
	 * If we really care about disabling regulators on suspend, we should:
	 * - use devm_regulator_get_optional() here
	 * - call dev_pm_opp_set_opp(dev, NULL) before leaving this function
	 *   (this disables the regulator passed to the OPP layer)
	 * - call dev_pm_opp_set_opp(dev, NULL) and
	 *   regulator_disable(ptdev->regulators.sram) in
	 *   panthor_devfreq_suspend()
	 * - call dev_pm_opp_set_opp(dev, default_opp) and
	 *   regulator_enable(ptdev->regulators.sram) in
	 *   panthor_devfreq_resume()
	 *
	 * But without knowing if it's beneficial or not (in term of power
	 * consumption), or how much it slows down the suspend/resume steps,
	 * let's just keep regulators enabled for the device lifetime.
	 */
	ret = devm_regulator_get_enable_optional(dev, "sram");
	if (ret && ret != -ENODEV) {
		if (ret != -EPROBE_DEFER)
			DRM_DEV_ERROR(dev, "Couldn't retrieve/enable sram supply\n");
		return ret;
	}

	opp = devfreq_recommended_opp(dev, &cur_freq, 0);
	if (IS_ERR(opp))
		return PTR_ERR(opp);

	panthor_devfreq_profile.initial_freq = cur_freq;
	ptdev->current_frequency = cur_freq;

	/*
	 * Apply the recommended OPP so the mali regulator stays enabled
	 * (avoids regulator_late_cleanup). Rockchip config_clks needs a
	 * frequency pointer — use set_rate there; set_opp passes NULL and
	 * would oops in rockchip_opp_config_clks().
	 */
	if (rockchip) {
		dev_pm_opp_put(opp);
		ret = dev_pm_opp_set_rate(dev, cur_freq);
	} else {
		ret = dev_pm_opp_set_opp(dev, opp);
		dev_pm_opp_put(opp);
	}
	if (ret) {
		DRM_DEV_ERROR(dev, "Couldn't set recommended OPP\n");
		return ret;
	}

	/* Find the fastest defined rate  */
	opp = dev_pm_opp_find_freq_floor(dev, &freq);
	if (IS_ERR(opp))
		return PTR_ERR(opp);
	ptdev->fast_rate = freq;

	dev_pm_opp_put(opp);

	/*
	 * Setup default thresholds for the simple_ondemand governor.
	 * The values are chosen based on experiments.
	 */
	pdevfreq->gov_data.upthreshold = 45;
	pdevfreq->gov_data.downdifferential = 5;

	pdevfreq->devfreq = devm_devfreq_add_device(dev, &panthor_devfreq_profile,
						    DEVFREQ_GOV_SIMPLE_ONDEMAND,
						    &pdevfreq->gov_data);
	if (IS_ERR(pdevfreq->devfreq)) {
		DRM_DEV_ERROR(dev, "Couldn't initialize GPU devfreq\n");
		ret = PTR_ERR(pdevfreq->devfreq);
		pdevfreq->devfreq = NULL;
		return ret;
	}

	cooling = devfreq_cooling_em_register(pdevfreq->devfreq, NULL);
	if (IS_ERR(cooling)) {
		DRM_DEV_INFO(dev, "Failed to register cooling device\n");
	} else {
		/*
		 * Cooling registration is not devm-managed. Bind it to the DRM
		 * device lifetime so a later probe failure (e.g. missing IRQs)
		 * does not leave a dangling cooling device that deadlocks
		 * thermal/cpufreq deferred probe.
		 */
		ret = drmm_add_action_or_reset(&ptdev->base,
					       panthor_devfreq_cooling_destroy,
					       cooling);
		if (ret)
			return ret;
		pdevfreq->cooling = cooling;
	}

	return 0;
}

int panthor_devfreq_resume(struct panthor_device *ptdev)
{
	struct panthor_devfreq *pdevfreq = ptdev->devfreq;

	if (!pdevfreq || !pdevfreq->devfreq)
		return 0;

#if IS_ENABLED(CONFIG_ROCKCHIP_OPP)
	if (ptdev->rockchip_opp) {
		struct rockchip_opp_info *opp_info = &ptdev->opp_info;

		opp_info->is_runtime_active = true;
		if (opp_info->data && opp_info->data->set_read_margin &&
		    opp_info->target_rm != UINT_MAX) {
			opp_info->data->set_read_margin(ptdev->base.dev, opp_info,
							opp_info->target_rm);
		}
		panthor_devfreq_reset(pdevfreq);
		/*
		 * Skip devfreq_resume_device(): on RK3572 it can re-enter
		 * OPP/SCMI rate changes and hard-lock after RPM suspend.
		 */
		return 0;
	}
#endif

	panthor_devfreq_reset(pdevfreq);

	return devfreq_resume_device(pdevfreq->devfreq);
}

int panthor_devfreq_suspend(struct panthor_device *ptdev)
{
	struct panthor_devfreq *pdevfreq = ptdev->devfreq;

	if (!pdevfreq || !pdevfreq->devfreq)
		return 0;

#if IS_ENABLED(CONFIG_ROCKCHIP_OPP)
	if (ptdev->rockchip_opp) {
		struct rockchip_opp_info *opp_info = &ptdev->opp_info;

		/*
		 * Avoid SCMI POWER_DOWN_FREQ / devfreq_suspend_device() —
		 * both have hard-locked on RK3572 after CSF MCU halt.
		 * Clocks are gated by panthor_device_suspend() next.
		 */
		opp_info->current_rm = UINT_MAX;
		opp_info->is_runtime_active = false;
		return 0;
	}
#endif

	return devfreq_suspend_device(pdevfreq->devfreq);
}

void panthor_devfreq_record_busy(struct panthor_device *ptdev)
{
	struct panthor_devfreq *pdevfreq = ptdev->devfreq;
	unsigned long irqflags;

	if (!pdevfreq || !pdevfreq->devfreq)
		return;

	spin_lock_irqsave(&pdevfreq->lock, irqflags);

	panthor_devfreq_update_utilization(pdevfreq);
	pdevfreq->last_busy_state = true;

	spin_unlock_irqrestore(&pdevfreq->lock, irqflags);
}

void panthor_devfreq_record_idle(struct panthor_device *ptdev)
{
	struct panthor_devfreq *pdevfreq = ptdev->devfreq;
	unsigned long irqflags;

	if (!pdevfreq || !pdevfreq->devfreq)
		return;

	spin_lock_irqsave(&pdevfreq->lock, irqflags);

	panthor_devfreq_update_utilization(pdevfreq);
	pdevfreq->last_busy_state = false;

	spin_unlock_irqrestore(&pdevfreq->lock, irqflags);
}
