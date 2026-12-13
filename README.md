# xaga 设备内核构建

> **已废弃（2026-12-13）**：ESK 274 / 275 内核线停止维护，本仓库仅作归档保留。
> 当前可用路线是通用 GKI `5.10.269bei-12.08`，配合原厂 226 的 vendor_boot /
> vendor_dlkm 使用；不要再用本仓库产物覆盖这三个分区。

给 Redmi Note 11T Pro / POCO X4 GT（`xaga`，MT6895）用的 GitHub Actions 内核构建。
和通用 GKI 仓库不同，这里拉的是 **xaga 厂商源码树**，带设备相机、触摸、充电等驱动，
目标是在使用较新 5.10 内核时保持原厂相机和厂商模块可用。

## 用之前要知道

- 编译在 GitHub 的机器上跑，公开仓库不花额度，一次大约 60 到 120 分钟。
- 产物是设备专属 AnyKernel3，只能刷 `xaga / xagain / xagapro / xagaproin`。
- 目前只验证了 **5.10.274**：内核源码固定为 `esk-project/android_kernel_xiaomi_mt6895` 的 `v4.0` 标签（提交 `5bf560eb`），它和 ESK v4.0.1 官方 274 包的模块集合与 `__versions` CRC 完全一致。
- 上游 `16.2-rebase` 已经被 rebase 到 5.10.269，旧的 270 模块模板不能套到 269 上；仓库会在源码 SUBLEVEL 不是 274 时直接失败，避免生成有启动风险的包。
- `ENGRahsepar/android_kernel_xiaomi_mt6895` 的 274 树使用另一套配置（HZ=250、NR_CPUS=32、多出 8 个调试模块、默认 LTO_NONE），与 ESK v4.0.1 官方模块不兼容，因此不再作为源码线。
- AK3 会一起更新 boot、vendor_boot 和 vendor_dlkm。自定义版本名会产生 `5.10.274-bei-12.12/5bf560eb` 这样的内核版本，和官方模块的 `-esk` 不同；如果只换 boot/vendor_dlkm 而保留官方 vendor_boot，第一阶段模块会因 vermagic 不一致加载失败，这是之前卡 MI 的关键风险之一。
- 仍然建议从同一批 ESK v4.0.1（5.10.274）的 vendor_boot 基线开始，并先在电脑上刷入、确认分区正常，再用 AK3 更新三处模块。不要拿原厂 226 的 vendor_boot 直接硬配 274 内核。
- 不处理 userdata，不清数据。刷写前必须保留经过哈希校验的 boot、vendor_boot 和 super 回退镜像。

## 怎么用

1. 在 GitHub 新建一个仓库（公开即可），把本目录所有文件按原结构上传。
2. 打开 `Actions` → `xaga 设备内核构建` → `Run workflow`。
3. 按需要选参数：

| 参数 | 说明 |
|---|---|
| 内核源码线 | `5.10.274-verified` 是已验证的固定版本（`v4.0` / `5bf560eb`）；`5.10.275-esk-project` 是 5.10.275 实验线（`2c91ff12`）；`latest-esk-project` 跟随 `main` 分支 HEAD |
| 指定 commit | 留空时固定版本用锁定 SHA、`latest-*` 用分支 HEAD；只能填完整 40 位 SHA |
| KernelSU 变体 | `SukiSU-Nova`（支持 KPM）或 `BakaSU` |
| KSU 提交 | 留空用 SukiSU-Nova 分支最新；填 7-40 位 SHA 可固定到指定提交 |
| KPM | 默认开 |
| SUSFS | 默认开 |
| ZRAM | 默认开（LZ4）；当前官方模块模板要求保持开启 |
| NoMount | 默认开 |
| BBG | 默认关（MTK 平台不建议；当前 274 源码树没有该选项，开启会在配置检查阶段报错） |
| 网络增强 | 默认关（IPSet + FQ Qdisc + CIFS） |
| Droidspaces | 默认关（开启会补命名空间和容器相关配置） |
| 版本名 | 默认 `bei-12.12`，显示为 `5.10.274-bei-12.12/5bf560eb` |

4. 跑完在 Artifacts 里下载整组文件：`xaga-*.zip`、`SHA256SUMS.txt`、`BUILD_INFO.txt`。
5. 先核对 `SHA256SUMS.txt`，保留可用的 boot/vendor_boot/super 回退镜像，再从 ESK 274 的 vendor_boot 基线进 Recovery 刷 `xaga-*-AnyKernel3.zip`。刷机会更新 boot、vendor_boot、vendor_dlkm 三个分区。

## 跟上游更新

- `5.10.274-verified` 按 `v4.0` 标签取代码，并校验标签提交必须是 `5bf560eb`，不会因为上游 force-push 而漂移。
- `5.10.275-esk-project` 固定到 `2c91ff12`（5.10.275），属于实验线：模块模板仍是 274 的，出包前会做模块布局与 CRC 校验，失败就停止。
- `latest-esk-project` 每次运行都重新拉 `main` 的 HEAD；SUBLEVEL 与预期不符时会在拉源码阶段直接报错，不会继续套 274 模板。
- 想固定或切换某个 274 历史版本，把 `指定 commit` 填成对应完整 40 位 SHA；提交可以不在当前分支上，工作流会按 SHA 直接 fetch。非 274 提交会因缺少匹配模板而安全失败。
- `BUILD_INFO.txt` 会记录实际源码、KernelSU、SUSFS、clang 和 kernelrelease，便于复核产物来源。

## KernelSU 版本号

SukiSU-Nova 的管理器版本和内核内置版本是两条独立的版本线。管理器上的 `35192-7`
是 APK 构建号；内核页显示的 `35189-7` 一类数字由
`30000 + SukiSU main 提交数 + 996` 计算，其中 `-7` 是 UAPI 版本。

工作流会在注入时读取 SukiSU `main` 分支提交数，写入
`KernelSU/kernel/kbuild-config/version.mk` 的 `LOCAL_COUNT`，并导出给后续编译。
如果 API 连续失败、源码中没有可写入的 `LOCAL_COUNT`，或者编译日志里的
`-- SukiSU version:` 与预期值不一致，构建会直接失败，不再生成只显示 `30000` 的包。

构建还会读取 Codeberg 上 `manager-ci` 的 APK 文件名（SukiSU-Nova 管理器按
`30000 + main 提交数 + 996` 编号），要求模板里的管理器版本与内核版本完全一致。
上游刚推送新提交但管理器还没构建完时，构建会在这里停止并提示等待，避免刷入后
管理器显示的内核版本偏低。手动填写 `KSU 提交` 时跳过这一项对齐。

```
管理器版本   35192-7   manager-ci APK 文件名里的构建号
内核版本     35192-7   30000 + SukiSU main 提交数 4196 + 996
```

## 目录

```
.github/workflows/build.yml   构建流程
scripts/set-config.sh         功能开关写进 .config
scripts/package_ak3.sh        打包 AnyKernel3
scripts/patch_ak3_template.py 定向修改 AK3 模板并断言结果
scripts/validate_module_layout.py  校验模块分区、加载清单和依赖
scripts/check_module_abi.py   校验模块 __versions 符号 CRC
scripts/ksu_post_setup.sh     KernelSU 版本标识校准
```

## 出问题怎么看

- 编译日志在 Actions 页面，`编译内核与模块` 那一步。
- 打包阶段会打印官方模块布局。5.10.274 是 vendor_boot 182 / vendor_dlkm 417，其中 182 个模块同时存在于两个分区，去重后是 417 个不同模块。
- 官方 274 的加载数是 vendor_boot 159 条、vendor_dlkm 168 条；vendor_dlkm 其余模块由 HAL 按需加载，不能把全部 `.ko` 都塞进开机清单。模块集合与官方模板不一致时，构建会直接失败。
- 5.10.274 打包时还会逐个比较模块 `__versions` 符号 CRC；任何模块与原厂 ABI 不一致都会停止打包。
- AK3 必须保留官方 `modules.load`、`modules.load.recovery`、`modules.dep`、`modules.alias` 和 `modules.softdep`，不能按字母排序或把全部模块塞进开机清单。
- 刷完进系统后核对：`adb shell uname -r` 应显示类似 `5.10.274-bei-12.12/5bf560eb`；末尾的 `/5bf560eb` 来自 `LOCALVERSION_AUTO`，属于正常现象。

## 上游来源

本仓库只是构建配置，内核本体和补丁都来自下面这些上游项目：

| 项目 | 地址 |
|---|---|
| 内核源码（已验证 5.10.274，commit `5bf560eb`） | https://github.com/esk-project/android_kernel_xiaomi_mt6895 |
| 内核源码（ESK Reborn 分支，配置与官方 274 不一致，仅作参考） | https://github.com/ENGRahsepar/android_kernel_xiaomi_mt6895 |
| ESK 官方发布页 / AK3 模板 | https://github.com/ESK-Project/esk-releases |
| KernelSU（SukiSU-Nova，作者自建 Git 服务） | https://git.zako.shirkneko.top:20004/shirkneko/SukiSU |
| SUSFS | https://gitlab.com/simonpunk/susfs4ksu |
| AnyKernel3 原项目 | https://github.com/osm0sis/AnyKernel3 |
| Linux 5.10 稳定分支 | https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git |
