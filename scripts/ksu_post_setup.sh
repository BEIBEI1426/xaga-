#!/bin/bash
# KernelSU 版本标识校准（沿用原仓库逻辑）
set -e

KSU_DIR="${1:-KernelSU}"
MODE="${2:-auto}"   # auto | bakasu | sukisu | finasu

BRAND="${KSU_BRAND:-LingLuo}"

apply_bakasu() {
  local kbuild="$KSU_DIR/kernel/Kbuild"
  [ -f "$kbuild" ] || return 0
  sed -i "s/^REPO_NAME := BakaSU$/REPO_NAME := ${BRAND}/" "$kbuild"
  git -C "$KSU_DIR" update-index --skip-worktree kernel/Kbuild 2>/dev/null || true
}

apply_sukisu() {
  local version_file="$KSU_DIR/kernel/Kbuild"
  local version_target="Kbuild"
  if [ -f "$KSU_DIR/kernel/kbuild-config/version.mk" ]; then
    version_file="$KSU_DIR/kernel/kbuild-config/version.mk"
    version_target="kbuild-config/version.mk"
  fi
  [ -f "$version_file" ] || { echo "::warning::未找到 $version_file，跳过版本后缀校准"; return 0; }
  sed -i -E "s|^(KSU_VERSION_FULL[[:space:]]*:=.*)\\\$\(call git_branch\)|\1${BRAND}|" "$version_file"
  git -C "$KSU_DIR" update-index --skip-worktree "kernel/$version_target" 2>/dev/null || true
}

apply_finasu() {
  local kbuild="$KSU_DIR/kernel/Kbuild"
  [ -f "$kbuild" ] || return 0
  sed -i "s/@\$(KSU_VERSION_BRANCH)/@${BRAND}/" "$kbuild"
  git -C "$KSU_DIR" update-index --skip-worktree kernel/Kbuild 2>/dev/null || true
}

case "$MODE" in
  bakasu) apply_bakasu ;;
  sukisu) apply_sukisu ;;
  finasu) apply_finasu ;;
  auto)
    if [ -f "$KSU_DIR/kernel/Kbuild" ] && grep -q "BakaSU" "$KSU_DIR/kernel/Kbuild" 2>/dev/null; then
      apply_bakasu
    elif [ -f "$KSU_DIR/kernel/Kbuild" ] && grep -q "KSU_VERSION_BRANCH" "$KSU_DIR/kernel/Kbuild" 2>/dev/null; then
      apply_finasu
    else
      apply_sukisu
    fi
    ;;
  *) echo "未知模式: $MODE" >&2; exit 1 ;;
esac
