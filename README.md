# xaga 设备内核构建

给 Redmi Note 11T Pro / POCO X4 GT（`xaga`，MT6895）用的 GitHub Actions 内核构建。
拉的是 xaga 厂商源码树（带相机、触摸、充电驱动），产物是设备专属 AnyKernel3。

## 两条源码线

| 源码线 | 源码 | 定位 |
|---|---|---|
| `5.10.275-esk-main-1130` | `esk-project/android_kernel_xiaomi_mt6895` `main`，固定提交 `2c91ff12` | 275 测试线（含 MGLRU） |
| `5.10.274-verified` | 同一仓库 `v4.0` 标签，固定提交 `5bf560eb` | 已实机验证的回退线 |
| `latest-esk-main` | `main` 当前 HEAD | 只有 HEAD 仍是 275 时才会打包 |

## 为什么 275 可以沿用 274 的模块模板

打包用的是官方 `ESK v4.0.1` 的 xaga AK3 模板（5.10.274 分区布局，SHA256
`5fdd590c...150707`），但每个 `.ko` 都替换成同一次编译的 275 产物。沿用之前
已经逐项核对过：

- 275 与 274 的三个 defconfig 完全一致；
- 417 个模块名完全一致；
- `modules.dep` 的 417 个条目、依赖关系 0 差异；
- 官方 `modules.alias` / `modules.softdep` 的每一行都能在 275 构建输出中找到；
- 官方 `modules.load` 与实际模块文件一一对应。

打包脚本每次都会重新做这些检查，任何一项不满足就直接失败，不会产出可刷包。

ABI 符号 CRC 在 275 上只记录不阻断：点版本升级后 CRC 可能变化，而包内所有
模块都来自同一内核，彼此仍然自洽。274 线仍按完全一致处理，有差异直接失败。

## 刷写行为

- AK3 会同时更新 `boot`、`vendor_boot`、`vendor_dlkm` 三个分区，不能只换其中
  一两个，否则第一阶段模块会因 vermagic 不一致加载失败。
- 自定义版本名会产生 `5.10.275-bei-12.13-t1/2c91ff12` 这样的内核版本，属于正常现象。
- 不处理 userdata，不清数据。刷写前必须保留经过哈希校验的 boot、vendor_boot
  和 super 回退镜像。

## 怎么用

1. 打开 `Actions` → `xaga 设备内核构建` → `Run workflow`。
2. 参数说明：

| 参数 | 说明 |
|---|---|
| 内核源码线 | 默认 `5.10.275-esk-main-1130`；需要已知可用版本时选 `5.10.274-verified` |
| 指定 commit | 留空即可；填了必须是完整 40 位 SHA，且 SUBLEVEL 与所选线一致 |
| KernelSU 变体 | `SukiSU-Nova`（支持 KPM）或 `BakaSU` |
| KPM | 默认开，仅 SukiSU-Nova 可用 |
| SUSFS | 默认开 |
| ZRAM | 必须开（LZ4），官方模板需要 `zram.ko` / `zsmalloc.ko` |
| NoMount | 默认开 |
| BBG | 默认关（MTK 平台不建议） |
| 网络增强 | 默认关 |
| Droidspaces | 默认关 |
| 版本名 | 默认 `bei-12.13-t1` |

3. 跑完下载整个 artifact：`xaga-*.zip`、`SHA256SUMS.txt`、`BUILD_INFO.txt`。
4. 先核对 `SHA256SUMS.txt`，保留可用的 boot/vendor_boot/super 回退镜像，再刷包。

## 构建时自动断言

- 源码必须是 5.10 线且 SUBLEVEL 与所选源码线一致；
- clang 固定优先 `r614150`（官方 274 同款），缺失时退到 `r596125`，其它一律拒绝；
- `ThinLTO`、`CFI`、`SCS`、`MODVERSIONS` 必须开启，`Full LTO`/`LTO_NONE` 必须关闭；
- `TRIM_UNUSED_KSYMS`、`MODULE_SIG`、`MODULE_COMPRESS` 必须关闭；
- 模块集合、依赖图、加载清单必须与官方 274 模板一致；
- 每个替换进去的 `.ko` 都要校验 vermagic 与本批内核一致。

## 出问题怎么看

- 编译日志：Actions 页面 `编译内核与模块` 步骤；失败时会单独上传 `build.log`。
- 打包日志会打印 `vendor_boot=182  vendor_dlkm=417`、依赖图对比和 ABI 差异数量。
- 刷完进系统后 `adb shell uname -r` 应显示类似 `5.10.275-bei-12.13-t1/2c91ff12`。

## 目录

```
.github/workflows/build.yml          构建流程
scripts/set-config.sh               功能开关写进 .config
scripts/package_ak3.sh              AK3 打包与模块分区校验
scripts/patch_ak3_template.py       定向修改 AK3 模板并断言结果
scripts/validate_module_layout.py   校验模块分区与加载清单
scripts/check_module_metadata.py    校验依赖图/alias/softdep 与官方模板兼容
scripts/check_module_abi.py         校验模块 __versions 符号 CRC
scripts/ksu_post_setup.sh           KernelSU 版本标识校准
```

## 上游来源

| 项目 | 地址 |
|---|---|
| 内核源码（275 main / 274 v4.0） | https://github.com/esk-project/android_kernel_xiaomi_mt6895 |
| ESK 官方发布页 / AK3 模板 | https://github.com/ESK-Project/esk-releases |
| KernelSU（SukiSU-Nova） | https://github.com/SukiSU-Nova/SukiSU-Nova |
| SUSFS | https://gitlab.com/simonpunk/susfs4ksu |
| AnyKernel3 原项目 | https://github.com/osm0sis/AnyKernel3 |
| Linux 5.10 稳定分支 | https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git |
