# CI: 由 GitHub Actions 编译 boot.img

本目录只提供**可复现的构建方法**，不含厂商镜像、固件或 rootfs。

## 产物

`.github/workflows/build-boot-image.yml` 在 `ubuntu-24.04` 上完成：

1. 下载上游 `linux-7.3.9.tar.xz`（cdn.kernel.org）并缓存；
2. 打 `kernel/patches/0001`–`0018`（跳过 3 个"new file"占位符与 0099 参考补丁），放入 3 个自写驱动；
3. `arm64 defconfig` + `ci/kernel.config.fragment` + `olddefconfig`，交叉编译未压缩 `Image`；
4. 用**本机** `dtbo_a.img` 的 `__fixups__` 符号生成 hybrid DTS，经 cpp + dtc 编出 `board.dtb`；
5. `ci/mkinitramfs.sh` 交叉编译静态 busybox 并打出 `initramfs.cpio.gz`；
6. `tools/pack_boot_v2.py` 按原厂头布局打包 `boot.img`；
7. `tools/manifest.py` + `tools/assert_img.py` 跑 31 项产物断言，全部 PASS 才上传 artifact。

产物在 Actions 的 `tbj607f-boot-<run_number>` artifact 中（保留 30 天）：
`boot.img`、`Image`、`board.dtb`、`initramfs.cpio.gz`、`.config`、`manifest.json`、
`assert.log`、`dtbo-symbols.json`、`SHA256SUMS`。

## 设备专属输入（草稿 Release，不公开）

`pack_boot_v2.py` 需要原厂 `boot_a.img` 取头布局/cmdline，
`dtbo_symbols.py` 需要 `dtbo_a.img` 取 overlay fixup 符号。
这两份是本机 adb + su 的**只读 dump**，已作为 `device-stock-backup` **草稿** Release 的资产上传，
不在 git 历史里，也不对公众可见。工作流用 `GITHUB_TOKEN` 经 API 读取并校验 `SHA256SUMS`。

上游仓库刻意不分发这些二进制，因此**不要**把它们 commit 进仓库。

## 已知边界

- 仓库不含 rootfs。本镜像是 bring-up 镜像：内核 + hybrid DTB + 最小 initramfs。
  若设备上存在可用的 Linux root 分区，`ci/initramfs/init` 会通过 sysfs LUN 映射找到并 `switch_root`；
  否则落到 fbcon / `ttyGS0` 的救援 shell。
- `docs/BUILD.md` 的命令与实际脚本有两处不一致：
  `mk_hybrid_dts.py` 收 `--symbols`（不是 `--dtbo`），`pack_boot_v2.py` 收 `--fdt`（不是 `--dtb`）。
  工作流按脚本实际参数调用，并先跑 `dtbo_symbols.py`。
- `kernel/patches/0004`、`0010`、`0013`、`0018` 只有一行 "new file ..." 占位，没有 unified diff 内容；
  工作流按"是否含 `@@` hunk"自动跳过。0004/0013/0018 的源码在 `kernel/drivers/`；
  `qcom_smb5.c` 未随仓库分发，故 `CONFIG_CHARGER_QCOM_SMB5` 仅在源码存在时启用。
- 参考补丁 `0099-venus-venc-reference.diff` 需手工 rebase，CI 不应用。

## 上机（由人决定，CI 绝不执行）

```
adb reboot bootloader
fastboot boot boot.img        # 一个 ABL 会话只给一次
```

红线：原厂 `dtbo_a` 不动；不擦 `persist` / `modemst`；已改 `boot_a` 的设备不要装 Android OTA；
回滚用 `fastboot flash boot_a <自己的原厂备份>`。
