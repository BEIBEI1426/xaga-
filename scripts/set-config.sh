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
if [ "${USE_SUSFS:-true}" = "true" ] && grep -qs 'config KSU_SUSFS' KernelSU/kernel/Kconfig; then
  set_cfg CONFIG_KSU_SUSFS y
  for opt in SUS_PATH SUS_MOUNT SUS_KSTAT SPOOF_UNAME ENABLE_LOG \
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
  echo "SUSFS: 未启用"
fi

# ---- NoMount ----
if [ "${USE_NOMOUNT:-true}" = "true" ]; then
  set_cfg CONFIG_NOMOUNT y
  echo "NoMount: 已启用"
fi

# ---- ZRAM（保持厂商默认的模块化，只确保压缩算法可用）----
if [ "${USE_ZRAM:-true}" = "true" ]; then
  set_cfg CONFIG_ZRAM m
  set_cfg CONFIG_ZSMALLOC m
  set_cfg CONFIG_CRYPTO_LZ4 y
  set_cfg CONFIG_LZ4_COMPRESS y
  set_cfg CONFIG_LZ4_DECOMPRESS y
  echo "ZRAM: 已启用（LZ4）"
fi

# ---- BBG（默认关闭）----
if [ "${USE_BBG:-false}" = "true" ]; then
  set_cfg CONFIG_BBG y
  echo "BBG: 已启用"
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
