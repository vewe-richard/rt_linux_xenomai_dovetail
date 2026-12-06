Step 0：x86_64 QEMU 基线验证
   先在 linux-dovetail 上跑通 Dovetail + Xenomai（prepare-kernel.sh、uname 含
   DOVETAIL、Cobalt 3.3.3、latency ~3.35µs），确认概念没问题，再去动 QCOM
   树。这是当时的"低成本验证层"。
   
   
Phase 1：生成补丁
   git format-patch a30cd70ab75a..HEAD 就是从这棵树生成 patches-dovetail/ 的 171 个 commit
   patch。没有它，最初那一步做不了。
   
   
- 上游：`https://gitlab.com/Xenomai/linux-dovetail.git`
- 分支：`v6.6.y-dovetail`
- 项目使用的 HEAD：`8e9ce988b9b4b94cf7e7286c2342c0398209f753`
- 基线（6.6.69）：`a30cd70ab75aa6b7ee880b6ec2ecc492faf205b2`

```bash
git clone --filter=blob:none --no-checkout --depth=1 \
  -b v6.6.y-dovetail \
  https://gitlab.com/Xenomai/linux-dovetail.git linux-dovetail

git -C linux-dovetail fetch --depth=1 origin \
  8e9ce988b9b4b94cf7e7286c2342c0398209f753

git -C linux-dovetail checkout \
  8e9ce988b9b4b94cf7e7286c2342c0398209f753
```

`patches-dovetail/` 已经是从 `a30cd70ab75a..8e9ce988b9b4` 生成的补丁系列，
因此恢复这棵树主要用于**参考和 diff**，不是重新生成补丁的必要条件。


########### 分析当时的思路
mainline:   ... ── 6.6.69 (a30cd70) ── ... ── 6.6.119 ── ...
                        │                                               
                        └── v6.6.y-dovetail: 171 个 commit ──> 8e9ce988  ===> 这条线是dovetail 改动
                        
                        
而 v6.6.119是 qcom 1.8的base???

为什么 HEAD 选 8e9ce988b9b4                         
                                                    
1. 它是 2026-05-08 克隆时 v6.6.y-dovetail 的分支 tip
   也就是当时最新、最完整的 Dovetail 系列。git log a

一句话总结                                                      
                                                                
- a30cd70 = Dovetail 系列的零起点（6.6.69，且是两棵树的共同祖先）
- 8e9ce988 = 当时最新的一版 Dovetail 系列（分支 tip，锁定可复现）


############# 6.6.119

1. 板子运行的是 QLI 1.8，内核由下游树构建

板子的 uname -r 是：

6.6.119-qli-1.8-ver.1.1-06201-g380a343250d3-dirty

g380a343250d3 就是 git describe 出来的 commit 前缀——板子内核的源码基线就是 380a3432。

2. QLI 1.8 的 Yocto 配方明确指向这个分支

QLI 1.8 用的 manifest 是 qcom-6.6.119-QLI.1.8-Ver.1.1.xml，它把 meta-qcom-hwe 锁在 commit 8e03a19...。该层的 linux-qcom-custom_6.6.bb 写着：

bitbake
SRCPROJECT = "git://git.codelinaro.org/clo/la/kernel/qcom.git;protocol=https"
SRCBRANCH  = "kernel.qclinux.1.0.r1-rel"
SRCREV     = "380a343250d3d41060b08349562c73aa078e4901"

所以分支和 commit 都是从官方构建配方里读出来的，不是猜的。kernel.qclinux.1.0.r1-rel 是 Qualcomm Linux 1.0 的下游 BSP 发布分支（r1-rel = release 1）。


所以171个patch是往下面这个commit上打的，
bitbake
SRCPROJECT = "git://git.codelinaro.org/clo/la/kernel/qcom.git;protocol=https"
SRCBRANCH  = "kernel.qclinux.1.0.r1-rel"
SRCREV     = "380a343250d3d41060b08349562c73aa078e4901"



### 过程
linux-dovetail @ 8e9ce988
  │  git format-patch a30cd70..8e9ce988
  ▼
patches-dovetail/            ← 171 个原始 Dovetail 补丁
  │
qcom @ 380a3432              ← QLI 1.8 基线（clean，作为父提交）
  │  git checkout -b dovetail-integration
  │  git am --3way 171 个补丁（3 个需手工解冲突）
  ▼
dovetail-integration         ← 380a3432 + 171 个 Dovetail commit
  + QCOM 编译修复
  + QCOM GIC deferred replay 修复（0176）
  + Xenomai Cobalt 集成
  ▼
dovetail-integration HEAD    ← 集成后的树（已不是 380a3432）
  │  git diff 380a3432..HEAD
  ▼
patches-deliverable/0515~0521 + combined patch
  ▼
meta-qcom-xenomai/patches/   ← 最终 176 个

### 当时是怎么环环相扣验证的?
1. Qemu
2. dovetail-integration的qemu arm 验证 -- Reviewed

### 环境是怎样的?
Reviewed
  Laptop (代码/构建)  ──SSH 5522──▶  rb3dev (直连 USB)                                      
                                        ├─ USB Hub ─┬─ RB3 Gen2 USB gadget (05c6:9135 → ADB)
                                        │           └─ Prolific PL2303GD 串口 (/dev/ttyACM0)
                                        └─ WiFi 局域网 10.0.198.x ─ 3 块继电器板            


回忆一下boardctrl的细节，尤其烧录模式和烧录部分
像rockchip，
- 烧录模式下，可以烧录任意分区
所以我要搞清楚当时是怎么更新内核的。。。。。
只要adb模式，其实怎么控制都行。那当时怎么有损坏的情形?


### 为QLI 2.0准备

### 如果还没到，下载代码复现当时的情况




































