# Repo Sync — RB3 Server 仓库克隆

在 RB3 server (`rb3@rb3dev`) 上执行。所有路径相对于项目根目录 `/home/rb3/work/2026/xenomai/`。

## 项目根目录

```bash
mkdir -p /home/rb3/work/2026/xenomai
cd /home/rb3/work/2026/xenomai
```

## 克隆仓库

### 1. linux-dovetail (Dovetail 补丁来源)

```bash
git clone --depth=200 \
    -b v6.6.y-dovetail \
    https://gitlab.com/Xenomai/linux-dovetail.git \
    linux-dovetail
```

6.6.69 + Dovetail patches，用于提取补丁和参考。200 层 depth 覆盖所有 dovetail commit（实际约 179 个）。

### 2. qcom (Qualcomm BSP 目标内核)

```bash
git clone --depth=100 \
    -b kernel.qclinux.1.0.r1-rel \
    https://git.codelinaro.org/clo/la/kernel/qcom.git \
    qcom
```

6.6.119 QCLINUX 1.0，打 Dovetail 补丁的目标树。CodeLinaro 仓库较大，depth=100 足以拿到 merge base。

### 3. xenomai (Xenomai 用户态 + Cobalt 内核驱动)

```bash
git clone \
    -b stable/v3.3.x \
    https://gitlab.com/Xenomai/xenomai3/xenomai.git \
    xenomai
```

Xenomai 3.3.x，仓库较小，全量 clone。

### 4. meta-qcom-realtime (Yocto Layer 参考模板)

```bash
git clone \
    -b scarthgap \
    https://github.com/qualcomm-linux/meta-qcom-realtime.git \
    meta-qcom-realtime
```

PREEMPT_RT Yocto layer，我们的 `meta-qcom-xenomai` 照这个结构做。

## 一次性全部克隆

```bash
cd /home/rb3/work/2026/xenomai

git clone --depth=200 -b v6.6.y-dovetail \
    https://gitlab.com/Xenomai/linux-dovetail.git linux-dovetail &

git clone --depth=100 -b kernel.qclinux.1.0.r1-rel \
    https://git.codelinaro.org/clo/la/kernel/qcom.git qcom &

git clone -b stable/v3.3.x \
    https://gitlab.com/Xenomai/xenomai3/xenomai.git xenomai &

git clone -b scarthgap \
    https://github.com/qualcomm-linux/meta-qcom-realtime.git meta-qcom-realtime &

wait
echo "All repos cloned."
```

并行克隆，省时间。

## 同步 patches-dovetail

补丁目录不在 git 里，需要从 Laptop 同步：

```bash
# 在 Laptop 上执行：
rsync -avz -e "ssh -p 5522" \
    ~/work/2026/xenomai/patches-dovetail/ \
    rb3@45.80.139.198:/home/rb3/work/2026/xenomai/patches-dovetail/
```

## 验证

```bash
cd /home/rb3/work/2026/xenomai
for d in linux-dovetail qcom xenomai meta-qcom-realtime; do
    echo "=== $d ==="
    git -C $d branch --show-current
    git -C $d log --oneline -1
    echo ""
done
ls patches-dovetail/*.patch | wc -l
# 预期: 179 patches
```
