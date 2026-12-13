#!/bin/bash
# 把 out/ 里的 Image + 模块打包成设备专属 AnyKernel3（boot/vendor_boot/vendor_dlkm）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KSRC="${KSRC:-$ROOT/kernel}"
OUT="${OUT_DIR:-$ROOT/out}"
DIST="${DIST_DIR:-$ROOT/dist}"
WORK="${WORK_DIR:-$ROOT/work}"

mkdir -p "$DIST" "$WORK"

IMAGE="${IMAGE:-$OUT/arch/arm64/boot/Image}"
[ -f "$IMAGE" ] || { echo "::error::找不到 $IMAGE"; exit 1; }

KV="${KV:-$(make -s -C "$KSRC" O="$OUT" kernelrelease)}"
echo "kernelrelease: $KV"
KV_SAFE=$(printf '%s' "$KV" | tr '/' '_')
SUBLEVEL=$(awk '/^SUBLEVEL/{print $3}' "$KSRC/Makefile")

# 官方 ESK v4.0.1 的 xaga AK3 模板是 5.10.274 的分区布局。
# 275 与 274 的 defconfig、417 个模块名、完整依赖图、alias/softdep 都一致，
# 因此 275 沿用该布局，但每个 .ko 都换成 275 同批产物。ABI 差异只记录
# 不阻断：点版本升级后符号 CRC 可能变化，模块之间仍然自洽。
case "$SUBLEVEL" in
  274)
    MODULE_TEMPLATE=official-274
    ABI_MODE=strict
    ;;
  275)
    MODULE_TEMPLATE=official-274
    ABI_MODE=warn
    ;;
  *)
    echo "::error::没有与 5.10.$SUBLEVEL 匹配且经过验证的模块分区模板"
    echo "::error::5.10.274/275 使用官方 v4.0.1 布局；其它版本需要先补对应模板"
    exit 1
    ;;
esac
echo "模块分区模板: $MODULE_TEMPLATE  ABI 策略: $ABI_MODE"

# ---------- 安装模块 ----------
MODROOT="$WORK/modules"
if [ -n "${MODDIR:-}" ]; then
  echo "使用预生成模块目录: $MODDIR"
else
  rm -rf "$MODROOT"
  mkdir -p "$MODROOT"
  make -C "$KSRC" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
    INSTALL_MOD_PATH="$MODROOT" INSTALL_MOD_STRIP=1 modules_install
  MODDIR="$MODROOT/lib/modules/$KV"
fi
[ -d "$MODDIR" ] || { echo "::error::模块安装目录不存在: $MODDIR"; exit 1; }

# ---------- AK3 模板（xaga 官方 5.10.274 分区布局）----------
fetch_checked() {
  local url="$1" destination="$2" expected="$3"
  if [ ! -f "$destination" ] ||
     ! echo "$expected  $destination" | sha256sum -c - >/dev/null 2>&1; then
    rm -f "$destination"
    curl --retry 3 --retry-delay 2 -fL -o "$destination" "$url"
  fi
  echo "$expected  $destination" | sha256sum -c -
}

TPL="$WORK/ak3"
TPL_ZIP="$WORK/tpl.zip"
TEMPLATE_ZIP_SHA256="5fdd590cb5619ca05768e6b20fdc59771c7075f581cddd34cb5936e65b150707"
fetch_checked \
  "https://github.com/ESK-Project/esk-releases/releases/download/v4.0.1/ESK-v4.0.1-xaga-ksu-susfs-5.10.274-AnyKernel3.zip" \
  "$TPL_ZIP" "$TEMPLATE_ZIP_SHA256"

# 每次从校验过的原包重新展开，避免复用上次改过的 anykernel.sh。
rm -rf "$TPL"
mkdir -p "$TPL"
unzip -q "$TPL_ZIP" -d "$TPL"
[ -f "$TPL/anykernel.sh" ] ||
  { echo "::error::AK3 模板缺少 anykernel.sh"; exit 1; }

echo "b8fdf188c0d8eb3a14bd3a58447b0f4d8a0f8bd61082478178196d717ac2a86f  $TPL/module.tar.xz" |
  sha256sum -c -

# 官方模板的第一阶段/第二阶段布局不能按 modules.load 简单二选一：
# 同一个模块可能同时存在于 vendor_boot 与 vendor_dlkm，而 vendor_dlkm
# 里也有大量只供 HAL 按需 modprobe 的模块。因此继承官方 274 的完整目录、
# 加载清单和依赖元数据，只替换 .ko。
# boot 的 LOCALVERSION 与官方 -esk 不同，所以 vendor_boot 的模块必须
# 与本内核同批替换，不能只改 boot 和 vendor_dlkm。
STOCK="$WORK/template_modules"
STAGE="$WORK/stage"
rm -rf "$STOCK" "$STAGE"
mkdir -p "$STOCK" "$STAGE"
tar -xJf "$TPL/module.tar.xz" -C "$STOCK"
cp -a "$STOCK/vendor_boot" "$STOCK/vendor_dlkm" "$STAGE/"
python3 "$ROOT/scripts/validate_module_layout.py" "$STOCK" "$STAGE"

# 本次构建生成的依赖图必须仍能覆盖官方模板的清单，否则说明模块布局变了。
python3 "$ROOT/scripts/check_module_metadata.py" "$MODDIR" "$STOCK"

BUILT_NAMES="$WORK/built-module-names.txt"
STOCK_NAMES="$WORK/template-module-names.txt"
find "$MODDIR" -type f -name '*.ko' -printf '%f\n' | LC_ALL=C sort >"$BUILT_NAMES"
find "$STOCK" -type f -name '*.ko' -printf '%f\n' | LC_ALL=C sort -u >"$STOCK_NAMES"

duplicates=$(uniq -d "$BUILT_NAMES" || true)
[ -z "$duplicates" ] || {
  echo "::error::编译输出存在同名模块，无法安全映射到分区:"
  printf '%s\n' "$duplicates"
  exit 1
}

missing=$(comm -23 "$STOCK_NAMES" "$BUILT_NAMES")
extra=$(comm -13 "$STOCK_NAMES" "$BUILT_NAMES")
if [ -n "$missing$extra" ]; then
  echo "::error::本次模块集合与官方模板不一致，拒绝生成有启动风险的包"
  [ -z "$missing" ] || {
    echo "模板有、本次未编译:"
    printf '%s\n' "$missing"
  }
  [ -z "$extra" ] || {
    echo "本次多出、模板没有:"
    printf '%s\n' "$extra"
  }
  exit 1
fi

declare -A BUILT_PATH
while IFS= read -r -d '' ko; do
  BUILT_PATH["${ko##*/}"]="$ko"
done < <(find "$MODDIR" -type f -name '*.ko' -print0)

while IFS= read -r name; do
  [ -n "$name" ] || continue
  found=0
  while IFS= read -r -d '' target; do
    install -m 0644 "${BUILT_PATH[$name]}" "$target"
    found=1
  done < <(find "$STAGE" -type f -name "$name" -print0)
  [ "$found" -eq 1 ] || {
    echo "::error::官方模板中没有可替换路径: $name"
    exit 1
  }
done <"$STOCK_NAMES"

while IFS= read -r -d '' staged; do
  name="${staged##*/}"
  cmp -s "$staged" "${BUILT_PATH[$name]}" || {
    echo "::error::模块替换后内容不一致: $staged"
    exit 1
  }
done < <(find "$STAGE" -type f -name '*.ko' -print0)

if [ "${VERIFY_MODULE_VERMAGIC:-true}" = "true" ]; then
  while IFS= read -r -d '' ko; do
    vermagic=$(modinfo -F vermagic "$ko")
    [ "${vermagic%% *}" = "$KV" ] || {
      echo "::error::模块 vermagic 与本批内核不一致: ${ko##*/}: $vermagic"
      exit 1
    }
  done < <(find "$STAGE" -type f -name '*.ko' -print0)
fi

# ABI 对比用“编译输出的唯一模块”对官方 vendor_dlkm 的全集。
UNION="$WORK/built-union"
rm -rf "$UNION"
mkdir -p "$UNION"
while IFS= read -r -d '' ko; do
  cp "$ko" "$UNION/${ko##*/}"
done < <(find "$MODDIR" -type f -name '*.ko' -print0)
if [ "$ABI_MODE" = "strict" ]; then
  python3 "$ROOT/scripts/check_module_abi.py" \
    "$UNION" "$STOCK/vendor_dlkm/lib/modules"
else
  python3 "$ROOT/scripts/check_module_abi.py" --warn \
    "$UNION" "$STOCK/vendor_dlkm/lib/modules"
fi

vb_files=$(find "$STAGE/vendor_boot" -type f -name '*.ko' | wc -l)
dlkm_files=$(find "$STAGE/vendor_dlkm" -type f -name '*.ko' | wc -l)
echo "官方模块布局: vendor_boot=$vb_files  vendor_dlkm=$dlkm_files"

for d in vendor_boot vendor_dlkm; do
  load="$STAGE/$d/lib/modules/modules.load"
  [ -f "$load" ] || {
    echo "::error::官方模板缺少 $d/modules.load"
    exit 1
  }
  while IFS= read -r entry; do
    entry="${entry%%#*}"
    read -r name _ <<<"$entry"
    [ -n "$name" ] || continue
    case "$name" in
      *.ko) ;;
      *)
        echo "::error::$d/modules.load 条目缺少 .ko 后缀: $name"
        exit 1
        ;;
    esac
    [ -f "$STAGE/$d/lib/modules/$name" ] || {
      echo "::error::$d/modules.load 引用了不存在的模块: $name"
      exit 1
    }
  done <"$load"

  recovery="$STAGE/$d/lib/modules/modules.load.recovery"
  if [ -f "$recovery" ]; then
    while IFS= read -r entry; do
      entry="${entry%%#*}"
      read -r name _ <<<"$entry"
      [ -n "$name" ] || continue
      case "$name" in
        *.ko) ;;
        *)
          echo "::error::$d/modules.load.recovery 条目缺少 .ko 后缀: $name"
          exit 1
          ;;
      esac
      [ -f "$STAGE/$d/lib/modules/$name" ] || {
        echo "::error::$d/modules.load.recovery 引用了不存在的模块: $name"
        exit 1
      }
    done <"$recovery"
  fi
done

# ---------- 替换内核与模块 ----------
rm -f "$TPL/Image.zst" "$TPL/Image.zst.sha256" "$TPL/module.tar.xz"
zstd -19 -T0 -q -f "$IMAGE" -o "$TPL/Image.zst"
( cd "$TPL" && sha256sum Image.zst > Image.zst.sha256 )
tar --owner=0 --group=0 --numeric-owner \
  -cJf "$TPL/module.tar.xz" -C "$STAGE" vendor_dlkm vendor_boot

# ---------- 改 anykernel.sh ----------
python3 "$ROOT/scripts/patch_ak3_template.py" \
  "$TPL/anykernel.sh" "${VERSION_NAME:-custom}" "${KSU_VARIANT:-SukiSU-Nova}"
bash -n "$TPL/anykernel.sh"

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
