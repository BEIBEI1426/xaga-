#!/bin/bash
# 把功能开关写进 .config（在 kernel 目录下执行，便于检查 KernelSU 源码）
set -euo pipefail

CFG="${1:?用法: set-config.sh <config 路径>}"

set_cfg() {
  local k="$1" v="$2"
  if grep -q "^${k}=" "$CFG"; then
    sed -i "s|^${k}=.*|${k}=${v}|" "$CFG"
  elif grep -q "^# ${k} is not set" "$CFG"; then
    sed -i "s|^# ${k} is not set|${k}=${v}|" "$CFG"
  else
    echo "${k}=${v}" >> "$CFG"
  fi
}

unset_cfg() {
  local k="$1"
  sed -i "/^${k}=/d" "$CFG"
  grep -q "^# ${k} is not set" "$CFG" || echo "# ${k} is not set" >> "$CFG"
}

# ---- KernelSU 基础 ----
set_cfg CONFIG_KSU y
set_cfg CONFIG_KALLSYMS_ALL y
unset_cfg CONFIG_MODULE_SIG
# modules_install 必须留下未压缩的 .ko，否则打包脚本按 *.ko 找不到模块
unset_cfg CONFIG_MODULE_COMPRESS

# GitHub Actions 没有原厂 abi_symbollist.raw。若继续裁剪未使用导出符号，
# gpueb/ged/mali_kbase 等厂商模块会因符号缺失而加载失败，最终卡在开机动画。
unset_cfg CONFIG_TRIM_UNUSED_KSYMS

# ---- Polly 关闭 ----
# AOSP clang 22 的 Polly ISL 调度器在 net/ipv4/udp_tunnel_nic.c 上会 SIGABRT
# （clang frontend command failed with exit code 134）。关掉 Polly 不影响功能，
# 只是少一层循环优化。
unset_cfg CONFIG_LLVM_POLLY

# ---- LTO ----
# gki_defconfig 默认 Full LTO，但官方 ESK 5.10.274 出厂内核用的是
# ThinLTO（CONFIG_LTO_CLANG_THIN=y）。Full LTO 会改变代码布局，
# 与官方镜像和厂商模块的兼容性不一致。
unset_cfg CONFIG_LTO_CLANG_FULL
unset_cfg CONFIG_LTO_NONE
set_cfg CONFIG_LTO_CLANG_THIN y

# clang 22 把 net/bluetooth/rfcomm/core.c 的 rfcomm_run 内联后算到 5664 字节，
# 超过默认 4096 的 -Werror 阈值。提高到 8192，仍保留超大栈帧检查。
set_cfg CONFIG_FRAME_WARN 8192

if grep -qs '^config KSU_MULTI_MANAGER_SUPPORT' KernelSU/kernel/Kconfig; then
  set_cfg CONFIG_KSU_MULTI_MANAGER_SUPPORT y
fi

# ---- KPM ----
if [ "${USE_KPM:-true}" = "true" ]; then
  if grep -RqsE '^[[:space:]]*config[[:space:]]+KPM([[:space:]]|$)' KernelSU 2>/dev/null; then
    set_cfg CONFIG_KPM y
    echo "KPM: 已启用"
  else
    echo "::warning::KernelSU 源码未声明 CONFIG_KPM，KPM 跳过"
    unset_cfg CONFIG_KPM
  fi
else
  unset_cfg CONFIG_KPM
  echo "KPM: 已关闭"
fi

# ---- SUSFS ----
if [ "${USE_SUSFS:-true}" = "true" ]; then
  if ! grep -qs 'config KSU_SUSFS' KernelSU/kernel/Kconfig; then
    echo "::error::要求启用 SUSFS，但当前 KernelSU 源码没有 KSU_SUSFS 支持"
    exit 1
  fi
  set_cfg CONFIG_KSU_SUSFS y
  for opt in INLINE_HOOK SUS_PATH SUS_MOUNT SUS_KSTAT SPOOF_UNAME ENABLE_LOG \
             HIDE_KSU_SUSFS_SYMBOLS SPOOF_CMDLINE_OR_BOOTCONFIG \
             OPEN_REDIRECT SUS_MAP PRIORITY_UID_FILTER; do
    key="CONFIG_KSU_SUSFS_${opt}"
    if grep -qs "^config KSU_SUSFS_${opt}$" KernelSU/kernel/Kconfig; then
      set_cfg "$key" y
    fi
  done
  echo "SUSFS: 已启用"
else
  unset_cfg CONFIG_KSU_SUSFS
  unset_cfg CONFIG_KSU_SUSFS_INLINE_HOOK
  echo "SUSFS: 已关闭"
fi

# ---- NoMount ----
if [ "${USE_NOMOUNT:-true}" = "true" ]; then
  set_cfg CONFIG_NOMOUNT y
  echo "NoMount: 已启用"
else
  unset_cfg CONFIG_NOMOUNT
  echo "NoMount: 已关闭"
fi

# ---- ZRAM（保持厂商默认的模块化，只确保压缩算法可用）----
if [ "${USE_ZRAM:-true}" = "true" ]; then
  set_cfg CONFIG_ZRAM m
  set_cfg CONFIG_ZSMALLOC m
  set_cfg CONFIG_CRYPTO_LZ4 y
  set_cfg CONFIG_LZ4_COMPRESS y
  set_cfg CONFIG_LZ4_DECOMPRESS y
  echo "ZRAM: 已启用（LZ4）"
else
  unset_cfg CONFIG_ZRAM
  unset_cfg CONFIG_ZSMALLOC
  echo "ZRAM: 已关闭"
fi

# ---- BBG（默认关闭）----
if [ "${USE_BBG:-false}" = "true" ]; then
  set_cfg CONFIG_BBG y
  echo "BBG: 已启用"
else
  unset_cfg CONFIG_BBG
  echo "BBG: 已关闭"
fi

# ---- Droidspaces / 容器 ----
if [ "${DROIDSPACES:-off}" != "off" ]; then
  for k in CONFIG_NAMESPACES CONFIG_UTS_NS CONFIG_IPC_NS CONFIG_PID_NS \
           CONFIG_NET_NS CONFIG_USER_NS CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE \
           CONFIG_CGROUP_DEVICE CONFIG_SECCOMP CONFIG_SECCOMP_FILTER \
           CONFIG_OVERLAY_FS CONFIG_DEVTMPFS CONFIG_BRIDGE CONFIG_NF_NAT; do
    set_cfg "$k" y
  done
  echo "Droidspaces: 已启用"
fi

# ---- 网络增强（可选）----
if [ "${USE_NET:-false}" = "true" ]; then
  for k in CONFIG_IP_SET CONFIG_NET_SCH_FQ CONFIG_CIFS; do
    set_cfg "$k" y
  done
  echo "网络增强: 已启用"
fi
