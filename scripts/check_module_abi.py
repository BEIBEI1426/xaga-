#!/usr/bin/env python3
"""Compare built module symbol CRCs against the trusted official module set.

Reads the ELF ``__versions`` section directly so the check does not depend on
kmod being installed and works the same on the runner and locally.
"""

import os
import struct
import sys

MODULE_NAME_LEN = 56
VERSION_ENTRY = struct.Struct("<Q56s")
SECTION_HEADER = struct.Struct("<IIQQQQIIQQ")


def dump_versions(path):
    with open(path, "rb") as stream:
        data = stream.read()
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        raise SystemExit(f"not a 64-bit little-endian ELF: {path}")

    (section_offset,) = struct.unpack_from("<Q", data, 0x28)
    entry_size, section_count, string_index = struct.unpack_from("<HHH", data, 0x3A)
    if (
        entry_size < SECTION_HEADER.size
        or section_count == 0
        or section_offset + section_count * entry_size > len(data)
    ):
        raise SystemExit(f"invalid ELF section table: {path}")

    sections = []
    for index in range(section_count):
        sections.append(
            SECTION_HEADER.unpack_from(data, section_offset + index * entry_size)
        )

    if string_index >= section_count:
        raise SystemExit(f"invalid ELF section-name table: {path}")
    _, _, _, _, names_offset, names_size, _, _, _, _ = sections[string_index]
    names = data[names_offset : names_offset + names_size]

    def section_name(name_offset):
        end = names.find(b"\0", name_offset)
        if end < 0:
            end = len(names)
        return names[name_offset:end].decode("ascii", "replace")

    for section in sections:
        name_offset, _, _, _, offset, size, _, _, _, _ = section
        if section_name(name_offset) != "__versions":
            continue
        if size % VERSION_ENTRY.size:
            raise SystemExit(f"malformed __versions section: {path}")
        versions = {}
        for position in range(offset, offset + size, VERSION_ENTRY.size):
            crc, raw_name = VERSION_ENTRY.unpack_from(data, position)
            name = raw_name.split(b"\0", 1)[0].decode("ascii", "replace")
            if name:
                versions[name] = crc & 0xFFFFFFFF
        return versions

    raise SystemExit(f"missing __versions section: {path}")


def ko_names(path):
    return {
        name
        for name in os.listdir(path)
        if name.endswith(".ko") and os.path.isfile(os.path.join(path, name))
    }


def main():
    args = sys.argv[1:]
    warn_only = False
    if args and args[0] == "--warn":
        warn_only = True
        args = args[1:]
    if len(args) != 2:
        raise SystemExit(
            "usage: check_module_abi.py [--warn] "
            "<built_modules_dir> <official_modules_dir>"
        )
    built_dir, official_dir = args
    built_names = ko_names(built_dir)
    official_names = ko_names(official_dir)
    if built_names != official_names:
        raise SystemExit(
            "module name mismatch: "
            f"missing={sorted(official_names - built_names)[:10]} "
            f"extra={sorted(built_names - official_names)[:10]}"
        )

    mismatches = {}
    for name in sorted(built_names):
        built = dump_versions(os.path.join(built_dir, name))
        official = dump_versions(os.path.join(official_dir, name))
        if built != official:
            mismatches[name] = {
                key: (official.get(key), built.get(key))
                for key in sorted(set(official) | set(built))
                if official.get(key) != built.get(key)
            }

    if mismatches:
        level = "warning" if warn_only else "error"
        print(
            f"::{level}::模块 ABI CRC 与官方不一致: "
            f"{len(mismatches)}/{len(built_names)} 个模块"
        )
        for name in sorted(mismatches)[:10]:
            changed = mismatches[name]
            symbols = ", ".join(list(changed)[:6])
            print(f"  {name}: {len(changed)} 个符号 ({symbols})")
        if not warn_only:
            raise SystemExit(1)
        print("ABI 差异仅记录，不阻止打包（275 测试线，模块全部由同一内核构建）")
        return
    print(f"模块 ABI CRC: {len(built_names)} 个模块全部与官方一致")


if __name__ == "__main__":
    main()
