#!/usr/bin/env python3
"""Validate the official xaga module layout before an AK3 package is built."""

import hashlib
import sys
from pathlib import Path


PARTITIONS = ("vendor_boot", "vendor_dlkm")
METADATA = (
    "modules.load",
    "modules.load.recovery",
    "modules.dep",
    "modules.alias",
    "modules.softdep",
    "modules.order",
)


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def module_dir(root, partition):
    return root / partition / "lib" / "modules"


def module_files(directory):
    if not directory.is_dir():
        raise SystemExit(f"missing module directory: {directory}")
    return {path.name: path for path in directory.glob("*.ko") if path.is_file()}


def load_entries(path):
    names = []
    for line_number, raw in enumerate(path.read_text().splitlines(), 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        name = line.split()[0]
        if not name.endswith(".ko"):
            raise SystemExit(f"{path}:{line_number}: missing .ko suffix: {name}")
        names.append(name)
    return names


def validate(root, label):
    layouts = {}
    for partition in PARTITIONS:
        directory = module_dir(root, partition)
        modules = module_files(directory)
        layouts[partition] = modules

        for load_name in ("modules.load", "modules.load.recovery"):
            path = directory / load_name
            if not path.is_file():
                continue
            for name in load_entries(path):
                if name not in modules:
                    raise SystemExit(f"{label}: {path} references missing {name}")

        dep = directory / "modules.dep"
        if not dep.is_file():
            raise SystemExit(f"{label}: missing {dep}")
        for line_number, raw in enumerate(dep.read_text().splitlines(), 1):
            if not raw.strip():
                continue
            if ":" not in raw:
                raise SystemExit(f"{label}: {dep}:{line_number}: missing ':' separator")
            left, right = raw.split(":", 1)
            referenced = [Path(item).name for item in [left, *right.split()] if item.strip()]
            missing = sorted(name for name in referenced if name not in modules)
            if missing:
                raise SystemExit(
                    f"{label}: {dep}:{line_number}: missing dependencies: {missing[:10]}"
                )

        order = directory / "modules.order"
        if order.is_file():
            for line_number, raw in enumerate(order.read_text().splitlines(), 1):
                name = Path(raw.strip()).name
                if name and name not in modules:
                    raise SystemExit(
                        f"{label}: {order}:{line_number}: missing module: {name}"
                    )

    shared = sorted(set(layouts["vendor_boot"]) & set(layouts["vendor_dlkm"]))
    different = [
        name
        for name in shared
        if sha256(layouts["vendor_boot"][name]) != sha256(layouts["vendor_dlkm"][name])
    ]
    if different:
        raise SystemExit(f"{label}: partition copies differ: {different[:10]}")

    print(
        f"{label}: vendor_boot={len(layouts['vendor_boot'])} "
        f"vendor_dlkm={len(layouts['vendor_dlkm'])} shared_identical={len(shared)}"
    )


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: validate_module_layout.py <stock_root> <stage_root>")
    stock_root, stage_root = map(Path, sys.argv[1:3])
    validate(stock_root, "stock")
    validate(stage_root, "stage")

    for partition in PARTITIONS:
        stock_dir = module_dir(stock_root, partition)
        stage_dir = module_dir(stage_root, partition)
        stock_names = set(module_files(stock_dir))
        stage_names = set(module_files(stage_dir))
        if stock_names != stage_names:
            raise SystemExit(
                f"{partition}: module set changed: "
                f"missing={sorted(stock_names - stage_names)[:10]} "
                f"extra={sorted(stage_names - stock_names)[:10]}"
            )
        for name in METADATA:
            stock = stock_dir / name
            stage = stage_dir / name
            if stock.is_file() != stage.is_file():
                raise SystemExit(f"{partition}: metadata presence changed: {name}")
            if stock.is_file() and sha256(stock) != sha256(stage):
                raise SystemExit(f"{partition}: metadata changed unexpectedly: {name}")


if __name__ == "__main__":
    main()
