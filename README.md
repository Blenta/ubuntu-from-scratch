# Ubuntu 26.04 (Resolute Raccoon) from Scratch for RK3568

Build a complete, bootable **Ubuntu 26.04.1 LTS (arm64)** TF card image from scratch for **Rockchip RK3568** boards (configured for **Liontron RK3568 EVB1 DDR4 V10**), featuring **Mainline U-Boot 2027.01**, **Rockchip BSP Linux 6.1**, **Weston** + **`greetd`/`gtkgreet`**, and hardware-accelerated multimedia (**Rockchip MPP**, **librga**, **libplacebo**, **ffmpeg-rockchip**, and **mpv**).

## Features & Software Stack

- **Bootloader:** Mainline **U-Boot 2027.01** (`u-boot-rockchip.bin`) packaged with Rockchip DDR init (`TPL`), `BL31` ATF, and `BL32` OP-TEE (`TEE`).
- **Kernel:** **Rockchip BSP Linux 6.1** (`develop-6.1`) with custom Liontron DTS, `fiq-debugger` (`ttyFIQ0`), Panfrost Mali-G52 GPU, RKNPU, and `aic8800_sdio` Wi-Fi driver support.
- **Desktop & Display:** Wayland session powered by **Weston**, **`greetd`**, and **`gtkgreet`**, with **PipeWire** audio.
- **Hardware Multimedia Acceleration:** Native compilation inside the arm64 rootfs of:
  - **librga** (2D raster graphic acceleration)
  - **Rockchip MPP** (hardware video decode/encode)
  - **libplacebo** (OpenGL/GLES rendering backend)
  - **ffmpeg-rockchip** (with `--enable-rkmpp --enable-rkrga --enable-libdrm`)
  - **mpv** (with `libmpv`, Wayland, DRM, GBM, and EGL support)
- **Incremental Staged Rootfs Builds:** Caches intermediate rootfs tarballs (`base` -> `mini` -> `weston` -> `mpp`) so you can rebuild or customize upper layers without starting from zero.

## Repository Structure

```text
.
├── build.sh                  # Main modular build script
├── external/
│   └── librga/
│       └── librga_1.10.6_[3].tar.gz
├── patches/
│   ├── kernel/
│   │   ├── config/
│   │   │   └── rk3568_liontron_linux_defconfig
│   │   ├── drivers/
│   │   │   └── aic8800_sdio/
│   │   ├── dts/
│   │   │   └── rk3568-liontron-evb1-ddr4-v10-linux.dts
│   │   └── patches/
│   ├── mpv/                  # Custom patches for mpv
│   ├── rootfs/
│   │   └── overlay/          # Rootfs overlay files (weston.ini, greetd, disk-helper, etc.)
│   └── u-boot/
│       ├── config/
│       │   └── liontron-rk3568_defconfig
│       ├── dts/
│       │   └── rk3568-evb1-v10-u-boot.dtsi
│       └── patches/
├── LICENSE
└── README.md
```

## Prerequisites

### Host Build Environment

Tested on **Ubuntu 24.04 / 26.04 (x86_64)** with `qemu-user-static` and an AArch64 cross-compiler:

```bash
sudo apt update
sudo apt install -y \
  build-essential git git-lfs patch wget curl ca-certificates bc bison flex libssl-dev \
  device-tree-compiler swig python3-dev python3-setuptools python3-pyelftools \
  qemu-user-static binfmt-support parted udev kpartx e2fsprogs dosfstools
```

- **Cross-Toolchain:** Ensure `aarch64-none-linux-gnu-gcc` (Arm GNU Toolchain) is installed and in your `PATH`, or update `CROSS_COMPILE` at the top of `build.sh` (e.g., `aarch64-linux-gnu-`).
- **Git LFS:** Pull LFS artifacts (such as `external/librga/librga_1.10.6_[3].tar.gz`) before building:
  ```bash
  git lfs pull
  ```

## Usage

Make `build.sh` executable:

```bash
chmod +x build.sh
```

### 1. Fetch Sources

Download `rkbin`, Mainline U-Boot, Rockchip BSP Linux 6.1, and the Ubuntu 26.04.1 arm64 base tarball:

```bash
# Set UPDATE_SOURCES="yes" in build.sh on your first run to checkout U-Boot & apply patches
./build.sh sources
```

### 2. Build Bootloader & Kernel

```bash
./build.sh uboot      # Outputs to output/u-boot/u-boot-rockchip.bin
./build.sh kernel     # Outputs Image, DTB, and modules to output/kernel/
```

### 3. Build Rootfs Stages

You can run `./build.sh rootfs_image` directly to build all stages automatically, or build each cached stage step-by-step:

```bash
./build.sh base_rootfs     # 1. Unpacks Ubuntu Base & updates apt sources
./build.sh mini_rootfs     # 2. Installs core CLI, networking, SSH, and Wi-Fi/BT tools
./build.sh weston_rootfs   # 3. Installs Weston, greetd/gtkgreet, PipeWire, and v4l-utils
./build.sh mpp_rootfs      # 4. Compiles librga, MPP, libplacebo, ffmpeg-rockchip, and mpv
./build.sh rootfs_image    # 5. Applies kernel modules, rootfs overlay, users/services, and creates rootfs.img
```

### 4. Pack Bootable TF Card Image

Assembles the `6G` GPT disk image (`output/images/ubuntu-26.04.1.img`) with U-Boot at sector `64`, a `512 MiB` `/boot` partition, and the root filesystem:

```bash
./build.sh image
```

### 5. Interactive Chroot Maintenance

Enter or clean up the chroot environment at any time to inspect or tweak packages:

```bash
./build.sh chroot     # Mounts /proc, /sys, /dev, /run and opens a root shell
./build.sh umount     # Safely unmounts all chroot bind-mounts
```

## Partition Layout

| Region / Partition | Offset / Size | Filesystem | Contents |
| :--- | :--- | :--- | :--- |
| **Raw Bootloader** | Sector `64` (`32 KiB`) | Raw | `u-boot-rockchip.bin` (DDR TPL + SPL + ATF/OP-TEE + U-Boot) |
| **Partition 1 (`boot`)** | `16 MiB` – `528 MiB` (`512 MiB`) | `ext4` (`EFI System` flag) | `/Image`, `/rk3568-liontron-evb1-ddr4-v10-linux.dtb`, `/extlinux/extlinux.conf` |
| **Partition 2 (`rootfs`)** | `528 MiB` – End | `ext4` | Ubuntu 26.04.1 arm64 + Weston + Rockchip MPP/FFmpeg/mpv |

## Flashing & First Boot

### Flash to TF Card

Identify your TF card device with `lsblk` (e.g., `/dev/sdX`), ensure all partitions on it are unmounted, and write the image:

```bash
sudo dd if=output/images/ubuntu-26.04.1.img of=/dev/sdX bs=4M conv=fsync status=progress
sync
```

### Default Credentials & Serial Console

- **Default Users:** `ubuntu` (password: `ubuntu`, `sudo` enabled) and `root` (password: `root`)
- **Debug UART:** UART2 (`serial@fe660000` / `ttyFIQ0`) at **`1500000` baud, 8N1**, no flow control.
- **Boot Priority Note:** RK3568 BootROM checks **eMMC (`mmc0`) before TF card (`mmc1`)**. If your board already has a bootloader on eMMC, hold the **Maskrom/Recovery** button during power-on (or erase the eMMC bootloader sectors) to boot from the TF card.
- **Filesystem Auto-Expansion:** On first boot, the rootfs resize helper automatically expands Partition 2 (`sfdisk` + `partx` + `resize2fs`) to fill the full capacity of your TF card.

## License

See [LICENSE](LICENSE) for details.
