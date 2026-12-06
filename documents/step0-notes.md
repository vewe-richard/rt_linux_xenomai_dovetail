Linux 6.18.30(qli-2.0, yocto wrynose)

v6.18.y-dovetail(kernel 6.18.2)


Xenomai(v3.3.3) --- 不变

看看打完patch后，能否在qemu下工作。。

1. test "v6.18.y-dovetail" on qemu
2. 

########### Notes #########
xenomai/scripts/perpare-kernel.sh, --linux指定内核代码路径
会在内核树里面增加xenomai需要编译进入内核的代码

linux-qcom-custom-dovetail_6.6.bb
  ├─ 应用 patches/ 里的 171 个 Dovetail 补丁
  ├─ 应用 Xenomai 交叉编译修复等
  └─ do_prepare_kernel(): 调用 xenomai/scripts/prepare-kernel.sh
