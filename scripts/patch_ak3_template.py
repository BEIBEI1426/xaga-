#!/usr/bin/env python3
"""Apply the xaga-specific AK3 changes with scoped, checked replacements."""

import re
import sys


def replace_once(text, pattern, replacement, label, flags=0):
    updated, count = re.subn(pattern, replacement, text, count=1, flags=flags)
    if count != 1:
        raise SystemExit(f"{label}: expected one match, found {count}")
    return updated


def main():
    if len(sys.argv) != 4:
        raise SystemExit(
            "usage: patch_ak3_template.py <anykernel.sh> <version> <kernelsu>"
        )
    path, version, kernelsu = sys.argv[1:4]
    with open(path, "r", encoding="utf-8") as f:
        text = f.read().replace("\r\n", "\n")

    text = replace_once(
        text,
        r"(?m)^kernel\.string=.*$",
        f"kernel.string=xaga {version} ({kernelsu}) by GitHub Actions",
        "kernel.string",
    )
    text = replace_once(
        text,
        r"(?m)^do\.devicecheck=.*$",
        "do.devicecheck=1",
        "devicecheck",
    )
    for index, name in enumerate(("xaga", "xagain", "xagapro", "xagaproin"), 1):
        text = replace_once(
            text,
            rf"(?m)^device\.name{index}=.*$",
            f"device.name{index}={name}",
            f"device.name{index}",
        )
    text = replace_once(
        text,
        r"(?m)^    confirm_hyperos\n",
        "    is_hyperos=true\n",
        "HyperOS auto-confirm",
    )
    text = replace_once(
        text,
        r"(?m)^(\s*)-z lz4(?=\s+-b 4096)",
        r"\1-z lz4hc,9",
        "vendor_dlkm LZ4HC",
    )
    text = replace_once(
        text,
        r"(?m)^    is_hyperos=true\n",
        "    is_hyperos=true\n"
        '    ui_print "- [*] Updating boot, vendor_boot, and vendor_dlkm"\n',
        "partition update notice",
    )

    image_size_line = (
        '    image_size=$(wc -c <"$image") || '
        'abort "[!] Failed to get vendor_dlkm image size"'
    )
    guard = (
        image_size_line
        + "\n"
        + '    [ "$image_size" -le "$block_size" ] || '
        + 'abort "[!] vendor_dlkm image exceeds partition size"'
    )
    if text.count(image_size_line) != 1:
        raise SystemExit(
            f"vendor_dlkm image-size marker: expected 1, found {text.count(image_size_line)}"
        )
    text = text.replace(image_size_line, guard, 1)

    main_start = text.rfind("main() {")
    if main_start < 0:
        raise SystemExit("AK3 main function not found")
    main_body = text[main_start:]
    vendor_boot_calls = re.findall(r"(?m)^    install_vendor_boot\s*$", main_body)
    vendor_dlkm_calls = re.findall(r"(?m)^    install_vendor_dlkm\s*$", main_body)
    if len(vendor_boot_calls) != 1 or len(vendor_dlkm_calls) != 1:
        raise SystemExit(
            "AK3 partition order check failed: "
            f"vendor_boot={len(vendor_boot_calls)} vendor_dlkm={len(vendor_dlkm_calls)}"
        )
    if main_body.index("install_vendor_boot") > main_body.index("install_vendor_dlkm"):
        raise SystemExit("AK3 partition order check failed: vendor_boot must precede vendor_dlkm")

    checks = [
        "do.devicecheck=1" in text,
        "device.name1=xaga" in text,
        text.count("-z lz4hc,9 -b 4096") == 1,
        "    is_hyperos=true\n" in text,
        text.count('ui_print "- [*] Updating boot, vendor_boot, and vendor_dlkm"') == 1,
        text.count(
            '    [ "$image_size" -le "$block_size" ] || '
            'abort "[!] vendor_dlkm image exceeds partition size"'
        )
        == 1,
    ]
    if not all(checks):
        raise SystemExit(f"AK3 template post-check failed: {checks}")

    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


if __name__ == "__main__":
    main()
