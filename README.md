# xaga 设备内核构建

给 Redmi Note 11T Pro / POCO X4 GT（`xaga`，MT6895）用的 GitHub Actions 内核构建。
和通用 GKI 仓库不同，这里拉的是 **xaga 厂商源码树**，带设备相机、触摸、充电等驱动，
所以刷完相机不会崩。

## 用之前要知道

- 编译在 GitHub 的机器上跑，公开仓库不花额度，一次大约 60 到 120 分钟。
- 产物是设备专属 AnyKernel3，只能刷 `xaga / xagain / xagapro / xagaproin`。
- 只替换 boot 内核 + vendor_dlkm 模块，不动 userdata，不清数据。
- 刷之前先留好能救回来的 boot，出问题用 `RESTORE_ESK274.bat` 回滚。

## 怎么用

1. 在 GitHub 新建一个仓库（公开即可），把本目录所有文件按原结构上传。
2. 打开 `Actions` → `xaga 设备内核构建` → `Run workflow`。
3. 按需要选参数：

| 参数 | 说明 |
|---|---|
| 内核源码线 | `5.10.269-esk-project` 和你手机同源，最稳；`5.10.274-engrahsepar` 功能最全；`latest-*` 跟随该线最新提交 |
| 指定 commit | 留空用该线最新；想固定版本就填完整 SHA |
| KernelSU 变体 | `SukiSU-Nova`（支持 KPM）或 `BakaSU` |
| KPM | 默认开 |
| SUSFS | 默认开 |
| ZRAM | 默认开（LZ4） |
| NoMount | 默认开 |
| BBG | 默认关（MTK 平台不建议） |
| 版本名 | 默认 `bei-12.12`，显示为 `5.10.269-bei-12.12` |

4. 跑完在 Artifacts 里下载 `xaga-*.zip`，进 Recovery 用 `adb sideload` 刷入。

## 跟上游更新

- 选 `最新 · xxx HEAD` 就是跟随该源码线最新提交，每次运行都会重新拉。
- 想固定某个历史版本，把 `指定 commit` 填成对应 SHA。
- 上游源码树更新后（比如 esk-project 从 269 合到 270），重新跑一次即可。

## 目录

```
.github/workflows/build.yml   构建流程
scripts/set-config.sh         功能开关写进 .config
scripts/package_ak3.sh        打包 AnyKernel3
scripts/ksu_post_setup.sh     KernelSU 版本标识校准
```

## 出问题怎么看

- 编译日志在 Actions 页面，`编译内核与模块` 那一步。
- 打包阶段会打印 `模块分类: vendor_boot=xx vendor_dlkm=xx 合计=xx`，正常应该是 600 上下。
- 刷完进系统后核对：`adb shell uname -r` 应该显示 `5.10.xxx-bei-12.12`。

## 上游来源

本仓库只是构建配置，内核本体和补丁都来自下面这些上游项目：

| 项目 | 地址 |
|---|---|
| 内核源码（`-esk` 线，5.10.269） | https://github.com/esk-project/android_kernel_xiaomi_mt6895 |
| 内核源码（ESK Reborn 线，5.10.274） | https://github.com/ENGRahsepar/android_kernel_xiaomi_mt6895 |
| ESK Reborn 发布页 / AK3 模板 | https://github.com/ENGRahsepar/ESK-Kernel-Reborn-Releases |
| KernelSU（SukiSU Ultra） | https://github.com/SukiSU-Ultra/SukiSU-Ultra |
| SUSFS | https://gitlab.com/simonpunk/susfs4ksu |
| AnyKernel3 原项目 | https://github.com/osm0sis/AnyKernel3 |
| Linux 5.10 稳定分支 | https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git |

## 跟上游更新

- `latest-esk-project` / `latest-engrahsepar` 每次运行都会重新拉上游最新提交。
- 上游内核合并新的 5.10.x 之后，直接重跑一次即可，不需要改本仓库。
- 想固定到某个版本，把 `指定 commit` 填成对应上游的完整 SHA。
