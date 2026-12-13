#!/usr/bin/env python3
"""Check that the official partition metadata is still valid for this build.

The AnyKernel3 template ships a curated first-stage module list and
pre-computed dependency metadata.  We keep that metadata and replace the
``.ko`` files, so the freshly generated dependency graph must still agree
with it.  A mismatch means the vendor module layout changed and the
template can no longer be used safely.
"""

import sys
from pathlib import Path

PARTITIONS = ("vendor_boot", "vendor_dlkm")
SUBSET_FILES = ("modules.alias", "modules.softdep")


def read_dep(path):
    graph = {}
    for raw in path.read_text().splitlines():
        if not raw.strip():
            continue
        left, right = raw.split(":", 1)
        key = Path(left.strip()).name
        graph[key] = tuple(
            sorted(Path(item).name for item in right.split() if item.strip())
        )
    return graph


def read_lines(path):
    return {line for line in path.read_text().splitlines() if line.strip()}


def main():
    if len(sys.argv) != 3:
        raise SystemExit(
            "usage: check_module_metadata.py <built_module_dir> <stock_root>"
        )
    built_dir = Path(sys.argv[1])
    stock_root = Path(sys.argv[2])

    built_dep = read_dep(built_dir / "modules.dep")
    built_alias = read_lines(built_dir / "modules.alias")
    built_softdep = read_lines(built_dir / "modules.softdep")
    print(
        f"built metadata: dep={len(built_dep)} "
        f"alias={len(built_alias)} softdep={len(built_softdep)}"
    )

    failed = False
    for partition in PARTITIONS:
        directory = stock_root / partition / "lib/modules"
        stock_dep = read_dep(directory / "modules.dep")

        missing = sorted(set(stock_dep) - set(built_dep))
        changed = {
            name: (stock_dep[name], built_dep[name])
            for name in sorted(set(stock_dep) & set(built_dep))
            if stock_dep[name] != built_dep[name]
        }
        if missing or changed:
            failed = True
            print(
                f"::error::{partition}: 依赖图与官方模板不一致 "
                f"(missing={len(missing)} changed={len(changed)})"
            )
            if missing:
                print("  模板有、本次构建没有:", missing[:10])
            for name in list(changed)[:10]:
                print(
                    f"  {name}: 模板={changed[name][0]} 本次={changed[name][1]}"
                )
        else:
            print(
                f"{partition}: {len(stock_dep)} 条依赖与本次构建完全一致"
            )

        for name in SUBSET_FILES:
            stock_lines = read_lines(directory / name)
            built_lines = built_alias if name == "modules.alias" else built_softdep
            extra = sorted(stock_lines - built_lines)
            if extra:
                failed = True
                print(
                    f"::error::{partition}: {name} 有 {len(extra)} 行"
                    " 不在本次构建输出中"
                )
                print("  例如:", extra[:5])
            else:
                print(
                    f"{partition}: {name} 的 {len(stock_lines)} 行"
                    " 均可在本次构建中找到"
                )

    if failed:
        raise SystemExit(1)
    print("官方分区元数据与本次构建兼容")


if __name__ == "__main__":
    main()
