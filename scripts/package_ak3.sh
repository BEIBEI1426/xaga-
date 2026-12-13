#!/bin/bash
# 把 out/ 里的 Image + 模块打包成设备专属 AnyKernel3
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KSRC="${KSRC:-$ROOT/kernel}"
OUT="${OUT_DIR:-$ROOT/out}"
DIST="$ROOT/dist"
WORK="$ROOT/work"

mkdir -p "$DIST" "$WORK"

IMAGE="$OUT/arch/arm64/boot/Image"
[ -f "$IMAGE" ] || { echo "::error::找不到 $IMAGE"; exit 1; }

KV=$(make -s -C "$KSRC" O="$OUT" kernelrelease)
echo "kernelrelease: $KV"
KV_SAFE=$(printf '%s' "$KV" | tr '/' '_')

# ---------- 安装模块 ----------
MODROOT="$WORK/modules"
rm -rf "$MODROOT"
mkdir -p "$MODROOT"
make -C "$KSRC" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  INSTALL_MOD_PATH="$MODROOT" INSTALL_MOD_STRIP=1 modules_install
MODDIR="$MODROOT/lib/modules/$KV"
[ -d "$MODDIR" ] || { echo "::error::模块安装目录不存在: $MODDIR"; exit 1; }

# ---------- AK3 模板（ESK 0.3，逻辑已在该设备验证）----------
TPL="$WORK/ak3"
if [ ! -f "$TPL/anykernel.sh" ]; then
  rm -rf "$TPL"
  curl -fL -o "$WORK/tpl.zip" \
    "https://github.com/ENGRahsepar/ESK-Kernel-Reborn-Releases/releases/download/0.3/ESK-Reborn-5.10.270-KSU-SUSFS-213d9b3599c2-AnyKernel3.zip"
  unzip -q "$WORK/tpl.zip" -d "$TPL"
fi

# ---------- vendor_boot 第一阶段模块清单 ----------
VB_LIST="$WORK/vendor_boot_modules.load"
if [ ! -f "$VB_LIST" ]; then
  tar -xJf "$TPL/module.tar.xz" -C "$WORK" vendor_boot/lib/modules/modules.load
  cp "$WORK/vendor_boot/lib/modules/modules.load" "$VB_LIST"
fi

# ---------- 分类组装 ----------
STAGE="$WORK/stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/vendor_dlkm/lib/modules" "$STAGE/vendor_boot/lib/modules"

vb=0; dlkm=0
while IFS= read -r ko; do
  name=$(basename "$ko")
  if grep -qxF "$name" "$VB_LIST"; then
    cp "$ko" "$STAGE/vendor_boot/lib/modules/"
    vb=$((vb+1))
  else
    cp "$ko" "$STAGE/vendor_dlkm/lib/modules/"
    dlkm=$((dlkm+1))
  fi
done < <(find "$MODDIR" -name '*.ko')

echo "模块分类: vendor_boot=$vb  vendor_dlkm=$dlkm  合计=$((vb+dlkm))"
[ $((vb+dlkm)) -gt 0 ] || { echo "::error::没有找到任何 .ko"; exit 1; }

for d in vendor_boot vendor_dlkm; do
  for f in "$MODDIR"/modules.dep "$MODDIR"/modules.alias "$MODDIR"/modules.softdep "$MODDIR"/modules.order; do
    if [ -f "$f" ]; then cp "$f" "$STAGE/$d/lib/modules/"; fi
  done
done

# modules_install 不会生成 modules.load（那是 Android 构建系统的事），
# 缺了它 init 第一阶段/第二阶段不会主动加载模块，必须自己生成
for d in vendor_boot vendor_dlkm; do
  # Android 的 modules.load 需要完整文件名，不能去掉 .ko 后缀
  ( cd "$STAGE/$d/lib/modules" && ls *.ko 2>/dev/null ) \
    > "$STAGE/$d/lib/modules/modules.load"
  cp "$STAGE/$d/lib/modules/modules.load" "$STAGE/$d/lib/modules/modules.load.recovery"
  awk 'NF && $0 !~ /\.ko$/ { bad = 1 } END { exit bad }' \
    "$STAGE/$d/lib/modules/modules.load" || {
      echo "::error::$d/modules.load 含无 .ko 后缀的条目"
      exit 1
    }
done

# ---------- 替换内核与模块 ----------
rm -f "$TPL/Image.zst" "$TPL/Image.zst.sha256" "$TPL/module.tar.xz"
zstd -19 -T0 -q -f "$IMAGE" -o "$TPL/Image.zst"
( cd "$TPL" && sha256sum Image.zst > Image.zst.sha256 )
tar -cJf "$TPL/module.tar.xz" -C "$STAGE" vendor_dlkm vendor_boot

# ---------- 改 anykernel.sh ----------
# 模板会拦截 HyperOS，这里放行；同时写入自定义版本名
sed -i 's|^[[:space:]]*abort "\[!\] HyperOS detected.*|    :|' "$TPL/anykernel.sh"
sed -i "s|^kernel.string=.*|kernel.string=xaga ${VERSION_NAME:-custom} (${KSU_VARIANT:-SukiSU-Nova}) by GitHub Actions|" "$TPL/anykernel.sh"

# vendor_dlkm 的 422 个文件用普通 LZ4 会超过原厂分区容量；
# LZ4HC 保留同一种 EROFS 压缩格式，同时把镜像稳定压入分区边界。
if grep -q -- '-z lz4 -b 4096' "$TPL/anykernel.sh"; then
  sed -i 's/-z lz4 -b 4096/-z lz4hc,9 -b 4096/g' "$TPL/anykernel.sh"
fi

# 这台机器的 vendor_ramdisk 是 lz4 legacy 压缩的，AK3 里的 busybox cpio 解不开。
# vendor_boot 由 PC 端单独构建并 fastboot 刷入，这里跳过该步骤。
sed -i 's|^if \[ -d "\$module_extract_dir/vendor_boot" \]; then|if false; then|' "$TPL/anykernel.sh"
sed -i 's|^flash_boot # use flash_boot to skip ramdisk repack, e.g. for dtb on devices with hdr v4 but no vendor_kernel_boot|: vendor_boot flashed separately|' "$TPL/anykernel.sh"

grep -q 'do.devicecheck=1' "$TPL/anykernel.sh" || { echo "::error::设备检查缺失"; exit 1; }
grep -q 'device.name1=xaga' "$TPL/anykernel.sh" || { echo "::error::设备名缺失"; exit 1; }
grep -q -- '-z lz4hc,9 -b 4096' "$TPL/anykernel.sh" || {
  echo "::error::vendor_dlkm 未启用 LZ4HC，镜像可能超出分区容量"
  exit 1
}

# ---------- 打包 ----------
if [ "${USE_KPM:-false}" = "true" ]; then
  KPM_SUFFIX="-KPM"
else
  KPM_SUFFIX=""
fi
ZIP="$DIST/xaga-${KV_SAFE}-${KSU_VARIANT:-SukiSU-Nova}${KPM_SUFFIX}-AnyKernel3.zip"
rm -f "$ZIP"
( cd "$TPL" && zip -rq9 "$ZIP" . )

echo "产物: $ZIP"
ls -lh "$ZIP"
unzip -l "$ZIP" | tail -5
