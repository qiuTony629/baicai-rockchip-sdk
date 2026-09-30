echo [boot.cmd] rk3576-lubancat-generic
setenv bootargs root=/dev/mmcblk0p3 boot_part=2 earlyprintk console=tty1 console=ttyFIQ0 consoleblank=0 loglevel=7 rootwait rw rootfstype=ext4 cgroup_enable=cpuset cgroup_memory=1 cgroup_enable=memory swapaccount=1 switolb=1 coherent_pool=1m
if load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr_r} /Image-6.12.69-g470f9dccbdc4-dirty; then
    if load ${devtype} ${devnum}:${distro_bootpart} ${fdt_addr_r} /rk-kernel.dtb; then
        if load ${devtype} ${devnum}:${distro_bootpart} ${ramdisk_addr_r} /initrd-6.12; then
            booti ${kernel_addr_r} ${ramdisk_addr_r} ${fdt_addr_r}
        fi
    fi
fi
echo [boot.cmd] boot failed
false
