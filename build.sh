#!/usr/bin/env bash
# set -euo pipefail

# ========================================================================#
# RK3568 Ubuntu 26.04 + Mainline U-Boot 2027.01 + Rockchip BSP kernel 6.1 #
# ========================================================================#

# -------------------------user config---------------------------
UPDATE_SOURCES="yes"
# ---------------------------------------------------------------

UBUNTU_VERSION=26.04.1
UBUNTU_BASE_URL="http://cdimage.ubuntu.com/ubuntu-base/releases/${UBUNTU_VERSION}/release/"
UBUNTU_TARBALL="ubuntu-base-${UBUNTU_VERSION}-base-arm64.tar.gz"
UBUNTU_BASE_TARBALL="ubuntu-${UBUNTU_VERSION}-rootfs-base.tar.xz"
UBUNTU_MINI_TARBALL="ubuntu-${UBUNTU_VERSION}-rootfs-mini.tar.xz"
UBUNTU_DEV_TARBALL="ubuntu-${UBUNTU_VERSION}-rootfs-dev.tar.xz"
UBUNTU_PYENV_TARBALL="ubuntu-${UBUNTU_VERSION}-rootfs-pyenv.tar.xz"
UBUNTU_WESTON_TARBALL="ubuntu-${UBUNTU_VERSION}-rootfs-weston.tar.xz"
UBUNTU_MPP_TARBALL="ubuntu-${UBUNTU_VERSION}-rootfs-mpp.tar.xz"
UBUNTU_RKNPU_TARBALL="ubuntu-${UBUNTU_VERSION}-rootfs-rknpu.tar.xz"

WORK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${WORK_DIR}/sources"
OUT_DIR="${WORK_DIR}/output"
EXT_DIR="${WORK_DIR}/external"
MNT_DIR="${WORK_DIR}/mnt"

ROOTFS_DIR="${WORK_DIR}/ubuntu-${UBUNTU_VERSION}-rootfs"
ROOTFS_IMG_FILE="${OUT_DIR}/rootfs/ubuntu-${UBUNTU_VERSION}-rootfs.img"

IMG_SIZE="6G"
IMG_FILE="${OUT_DIR}/images/ubuntu-${UBUNTU_VERSION}.img"


# Custom file names from patches/
UBOOT_DEFCONFIG="liontron-rk3568_defconfig"
UBOOT_DTSI="rk3568-evb1-v10-u-boot.dtsi"
KERNEL_DEFCONFIG="rk3568_liontron_linux_defconfig"
KERNEL_DTS="rk3568-liontron-evb1-ddr4-v10-linux.dts"
KERNEL_DTB="${KERNEL_DTS%.dts}.dtb"

# Repositories & Versions
RKBIN_REPO="https://github.com/rockchip-linux/rkbin"
UBOOT_REPO="https://github.com/u-boot/u-boot"
UBOOT_REF="v2027.01" # Fallback handled below if RC/master is needed
KERNEL_REPO="https://github.com/rockchip-linux/kernel"
KERNEL_BRANCH="develop-6.1"

RKNN_REPO="https://github.com/airockchip/rknn-toolkit2"
RKNN_BRANCH="v2.5.0"
PYENV_REPO="https://github.com/pyenv/pyenv"
PYTHON_TARBALL="Python-3.12.16.tar.xz"

ROCKCHIP_MPP_REPO="https://github.com/rockchip-linux/mpp"
LIBPLACEBO_REPO="https://code.videolan.org/videolan/libplacebo"
FFMPEG_ROCKCHIP_REPO="https://github.com/nyanmisaka/ffmpeg-rockchip"
MPV_REPO="https://github.com/mpv-player/mpv"
LIBRGA_TARBALL="librga/librga_1.10.6_[3].tar.gz"
MEDIAMTX_DEB="mediamtx_v1.23.0_linux_arm64.deb"

export ARCH=arm64
export CROSS_COMPILE=aarch64-none-linux-gnu-
JOBS="$(nproc)"

LOOP_DEV=""

log() {
    echo -e "\n\033[1;32m==>\033[0m \033[1m$*\033[0m"
}

fetch_uboot_sources() {
    if [[ ! -d "${SRC_DIR}/u-boot/.git" ]]; then
        git clone "${UBOOT_REPO}" "${SRC_DIR}/u-boot"
    fi
    pushd "${SRC_DIR}/u-boot" >/dev/null
    git fetch --tags
    if git rev-parse "${UBOOT_REF}" >/dev/null 2>&1; then
        git checkout -f "${UBOOT_REF}"
    else
        echo "Warning: tag ${UBOOT_REF} not found, checking latest v2027.01-rc* or master"
        LATEST_RC=$(git tag -l "v2027.01*" | sort -V | tail -n1)
        if [[ -n "${LATEST_RC}" ]]; then
            git checkout -f "${LATEST_RC}"
        else
            git checkout -f master
        fi
    fi

    popd >/dev/null
}

fetch_sources() {
    mkdir -p "${SRC_DIR}"

    log "Fetching rkbin"
    if [[ ! -d "${SRC_DIR}/rkbin/.git" ]]; then
        git clone --depth 1 "${RKBIN_REPO}" "${SRC_DIR}/rkbin"
    fi

    log "Fetching Mainline U-Boot (${UBOOT_REF})"
    [[ $UPDATE_SOURCES == yes ]] && fetch_uboot_sources

    log "Fetching Rockchip BSP Linux 6.1 (${KERNEL_BRANCH})"
    if [[ ! -d "${SRC_DIR}/kernel-6.1/.git" ]]; then
        git clone --depth 1 -b "${KERNEL_BRANCH}" "${KERNEL_REPO}" "${SRC_DIR}/kernel-6.1"
    fi

    log "Fetching pyenv"
    if [[ ! -d "${SRC_DIR}/pyenv/.git" ]]; then
        git clone --depth 1 "${PYENV_REPO}" "${SRC_DIR}/pyenv"
    fi

    # log "Fetching RKNN-Toolkit2 / RKNPU2 (${RKNN_BRANCH})"
    # if [[ ! -d "${SRC_DIR}/rknn-toolkit2/.git" ]]; then
    #     git clone --depth 1 -b "${RKNN_BRANCH}" "${RKNN_REPO}" "${SRC_DIR}/rknn-toolkit2"
    # fi

    log "Fetching Ubuntu arm64 Base rootfs (${UBUNTU_VERSION})"
    local rootfs_dir="${SRC_DIR}/rootfs"
    mkdir -p "${rootfs_dir}"

    pushd "${rootfs_dir}" >/dev/null
    if [[ ! -f "${UBUNTU_TARBALL}" ]]; then
        if ! wget -c "${UBUNTU_BASE_URL}/${UBUNTU_TARBALL}"; then
            # Fallback to base 26.04 release filename if .1 point release is not yet published
            UBUNTU_TARBALL="ubuntu-base-26.04-base-arm64.tar.gz"
            wget -c "${UBUNTU_BASE_URL}/${UBUNTU_TARBALL}"
        fi
    fi
    popd >/dev/null
}

apply_patches() {
    local target_dir="$1"
    local patch_dir="$2"

    pushd "${target_dir}" >/dev/null
    # Reset tracked files and remove untracked files so re-runs stay clean
    git reset --hard HEAD
    git clean -fd

    if [[ -d "${patch_dir}" ]]; then
        shopt -s nullglob
        local patches=("${patch_dir}"/*.patch)
        shopt -u nullglob

        if (( ${#patches[@]} > 0 )); then
            for p in "${patches[@]}"; do
                echo "Applying patch: $(basename "$p")"
                # Try git apply first; fall back to patch -p1 if not a git-formatted diff
                if ! git apply --check "$p" 2>/dev/null; then
                    patch -p1 --batch < "$p"
                else
                    git apply --whitespace=nowarn "$p"
                fi
            done
        fi
    fi
    popd >/dev/null
}

build_uboot() {
    log "Building Mainline U-Boot for RK3568"
    local uboot_dir="${SRC_DIR}/u-boot"
    local rkbin_dir="${SRC_DIR}/rkbin"
    local uboot_output_dir="${OUT_DIR}/u-boot"
    if [[ -d "${uboot_output_dir}" ]]; then
        rm -rf "${uboot_output_dir}"
    fi
    mkdir -p "${uboot_output_dir}"

    if [[ ${UPDATE_SOURCES} == yes ]]; then
        # 1. Reset tree and apply U-Boot patches
        apply_patches "${uboot_dir}" "${WORK_DIR}/patches/u-boot/patches"

    fi
    # 2. Copy custom defconfig and dtsi
    cp -vf "${WORK_DIR}/patches/u-boot/config/${UBOOT_DEFCONFIG}" "${uboot_dir}/configs/"
    cp -vf "${WORK_DIR}/patches/u-boot/dts/${UBOOT_DTSI}" "${uboot_dir}/arch/arm/dts/"

    # Dynamically pick the latest rk3568 DDR & BL31 && BL32 binaries from rkbin
    local ddr_bin bl31_elf bl32_bin
    ddr_bin=$(find "${rkbin_dir}/bin/rk35" -maxdepth 1 -name "rk3568_ddr_1560MHz_v*.bin" | sort -V | tail -n1)
    bl31_elf=$(find "${rkbin_dir}/bin/rk35" -maxdepth 1 -name "rk3568_bl31_v*.elf" | sort -V | tail -n1)
    bl32_bin=$(find "${rkbin_dir}/bin/rk35" -maxdepth 1 -name "rk3568_bl32_v*.bin" | sort -V | tail -n1)

    [[ -f "${ddr_bin}" ]] || { echo "RK3568 DDR binary not found in rkbin" >&2; exit 1; }
    [[ -f "${bl31_elf}" ]] || { echo "RK3568 BL31 binary not found in rkbin" >&2; exit 1; }
    [[ -f "${bl32_bin}" ]] || { echo "RK3568 BL32 binary not found in rkbin" >&2; exit 1; }

    pushd "${uboot_dir}" >/dev/null

    local bl32_elf="rk3568_bl32.elf"
    ${CROSS_COMPILE}objcopy -I binary -O elf64-littleaarch64 -B aarch64 \
        --rename-section .data=.text,alloc,load,readonly,code,contents ${bl32_bin} bl32.o 
    ${CROSS_COMPILE}ld -Ttext=0x08400000 -e 0x08400000 -o ${bl32_elf} bl32.o
    export ROCKCHIP_TPL="${ddr_bin}"
    export BL31="${bl31_elf}"
    export TEE="${bl32_elf}"
    [[ ${UPDATE_SOURCES} == yes ]] && make distclean
    make "${UBOOT_DEFCONFIG}"
    make -j"${JOBS}"
    cp -vf idbloader.img u-boot.itb u-boot-rockchip.bin "${uboot_output_dir}"

    popd >/dev/null
}

build_kernel() {
    log "Building Rockchip BSP Linux 6.1 Kernel & DTB"
    local kern_dir="${SRC_DIR}/kernel-6.1"
    local dts_dir="${kern_dir}/arch/arm64/boot/dts/rockchip"
    local kernel_output_dir="${OUT_DIR}/kernel"
    if [[ -d "${kernel_output_dir}" ]]; then
        rm -rf "${kernel_output_dir}"
    fi
    mkdir -p "${kernel_output_dir}"

    if [[ ${UPDATE_SOURCES} == yes ]]; then
        # 1. Reset tree and apply Kernel patches
        apply_patches "${kern_dir}" "${WORK_DIR}/patches/kernel/patches"

        # 2. Copy custom defconfig, dts and drivers
        cp -vf "${WORK_DIR}/patches/kernel/config/${KERNEL_DEFCONFIG}" "${kern_dir}/arch/arm64/configs/"
        cp -vf "${WORK_DIR}/patches/kernel/dts/${KERNEL_DTS}" "${dts_dir}/"
        cp -rf "${WORK_DIR}/patches/kernel/drivers/aic8800_sdio" "${kern_dir}/drivers/net/wireless/rockchip_wlan/"
    fi

    pushd "${kern_dir}" >/dev/null
    make "${KERNEL_DEFCONFIG}"
    make -j"${JOBS}" Image rockchip/${KERNEL_DTB} modules

    make INSTALL_MOD_PATH="${kernel_output_dir}/modules" modules_install

    cp -vf arch/arm64/boot/Image "${kernel_output_dir}/Image"
    cp -vf "arch/arm64/boot/dts/rockchip/${KERNEL_DTB}" "${kernel_output_dir}/${KERNEL_DTB}"
    popd >/dev/null
}

mount_rootfs() {
    local rfs="${1:-${ROOTFS_DIR}}"

    sudo mkdir -p "${rfs}/dev/pts"
    sudo mount -t proc /proc "${rfs}/proc"
    sudo mount -t sysfs /sys "${rfs}/sys"
    sudo mount --bind /dev "${rfs}/dev"
    sudo mount --bind /dev/pts "${rfs}/dev/pts"
    sudo mount -t tmpfs tmpfs "${rfs}/run"

    sudo rm -f "${rfs}/etc/resolv.conf"
    sudo cp -L /etc/resolv.conf "${rfs}/etc/resolv.conf"
}

run_chroot() {
    local rfs="${1:-${ROOTFS_DIR}}"
    shift

    local chroot_path="/opt/pyenv/shims:/opt/pyenv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

    if (( $# > 0 )); then
        sudo chroot "${rfs}" /usr/bin/env -i \
            http_proxy="${http_proxy}" \
            https_proxy="${https_proxy}" \
            HTTP_PROXY="${http_proxy}" \
            HTTPS_PROXY="${https_proxy}" \
            HOME=/root \
            TERM="${TERM:-xterm-256color}" \
            PATH="${chroot_path}" \
            PYENV_ROOT="/opt/pyenv" \
            DEBIAN_FRONTEND=noninteractive \
            /bin/bash "$@"
    else
        sudo chroot "${rfs}" /usr/bin/env -i \
            http_proxy="${http_proxy}" \
            https_proxy="${https_proxy}" \
            HTTP_PROXY="${http_proxy}" \
            HTTPS_PROXY="${https_proxy}" \
            HOME=/root \
            TERM="${TERM:-xterm-256color}" \
            PATH="${chroot_path}" \
            PYENV_ROOT="/opt/pyenv" \
            DEBIAN_FRONTEND=noninteractive \
            /bin/bash --login
    fi
}

umount_rootfs() {
    local rfs="${1:-${ROOTFS_DIR}}"

    for d in run sys proc dev/pts dev; do
        if mountpoint "${rfs}/${d}"; then
            sudo umount -lf "${rfs}/${d}"
        fi
    done
}

build_base_rootfs() {
    log "Building Ubuntu 26.04 base Rootfs"
    sudo rm -rf "${ROOTFS_DIR}"
    mkdir -p "${ROOTFS_DIR}"
    local rootfs_output_dir="${SRC_DIR}/rootfs"

    if [[ ! -f "${rootfs_output_dir}/${UBUNTU_TARBALL}" ]]; then
        fetch_sources
    fi
    sudo tar -xpf "${SRC_DIR}/rootfs/${UBUNTU_TARBALL}" -C "${ROOTFS_DIR}"

    mount_rootfs "${ROOTFS_DIR}"

    run_chroot "${ROOTFS_DIR}" -eux <<'CHROOT_EOF'
cat << 'EOF' > /etc/apt/sources.list.d/ubuntu.sources
Types: deb
URIs: http://cn.archive.ubuntu.com/ubuntu
Suites: resolute resolute-updates resolute-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
        rm -f /etc/apt/sources.list

        apt update && apt upgrade -y
        apt clean
        rm -rf /var/lib/apt/lists/*
        rm -rf /var/cache/
        mkdir -p /var/cache/apt/archives/partial
CHROOT_EOF

    umount_rootfs "${ROOTFS_DIR}"

    log "Creating Ubuntu 26.04 base rootfs tarball ..."
    sudo tar -cJpf "${rootfs_output_dir}/${UBUNTU_BASE_TARBALL}" -C "${ROOTFS_DIR}" .
}

build_mini_rootfs() {
    log "Building Ubuntu 26.04 mini Rootfs"
    sudo rm -rf "${ROOTFS_DIR}"
    mkdir -p "${ROOTFS_DIR}"
    local rootfs_output_dir="${SRC_DIR}/rootfs"

    if [[ ! -f "${rootfs_output_dir}/${UBUNTU_BASE_TARBALL}" ]]; then
        build_base_rootfs
    fi
    sudo tar -xpf "${SRC_DIR}/rootfs/${UBUNTU_BASE_TARBALL}" -C "${ROOTFS_DIR}"

    mount_rootfs "${ROOTFS_DIR}"

    run_chroot "${ROOTFS_DIR}" -eux <<'CHROOT_EOF'
        apt update && apt upgrade -y

        apt install -y --no-install-recommends systemd sudo openssh-server file parted psmisc fdisk htop git unzip xz-utils usbutils apt-utils curl gpg locales vim bash-completion python3-pip python3-venv rfkill bluez wireless-regdb iw net-tools iputils-ping network-manager systemd-resolved systemd-timesyncd

        id -u ubuntu >/dev/null 2>&1 || adduser --disabled-password --gecos "" ubuntu
        echo "ubuntu:ubuntu" | chpasswd
        echo "root:root" | chpasswd

        locale-gen en_US.UTF-8
        update-locale LANG=en_US.UTF-8

        ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime

        sed -i 's/^#AutoEnable=true/AutoEnable=true/' /etc/bluetooth/main.conf

        systemctl enable serial-getty@ttyFIQ0.service systemd-networkd
        
        apt clean
        rm -rf /var/lib/apt/lists/*
        rm -rf /var/cache/
        mkdir -p /var/cache/apt/archives/partial
CHROOT_EOF

    umount_rootfs "${ROOTFS_DIR}"

    log "Creating Ubuntu 26.04 mini rootfs tarball ..."
    sudo tar -cJpf "${rootfs_output_dir}/${UBUNTU_MINI_TARBALL}" -C "${ROOTFS_DIR}" .
}

build_dev_rootfs() {
    log "Building Ubuntu 26.04 Development Rootfs"
    sudo rm -rf "${ROOTFS_DIR}"
    mkdir -p "${ROOTFS_DIR}"
    local rootfs_output_dir="${SRC_DIR}/rootfs"

    if [[ ! -f "${rootfs_output_dir}/${UBUNTU_MINI_TARBALL}" ]]; then
        build_mini_rootfs
    fi
    sudo tar -xpf "${SRC_DIR}/rootfs/${UBUNTU_MINI_TARBALL}" -C "${ROOTFS_DIR}"

    mount_rootfs "${ROOTFS_DIR}"

    run_chroot "${ROOTFS_DIR}" -eux <<'CHROOT_EOF'
        apt update && apt upgrade -y

        apt install -y --no-install-recommends build-essential cmake pkg-config meson

        apt clean
        rm -rf /var/lib/apt/lists/*
        rm -rf /var/cache/
        mkdir -p /var/cache/apt/archives/partial
CHROOT_EOF

    umount_rootfs "${ROOTFS_DIR}"

    log "Creating Ubuntu 26.04 Development rootfs tarball ..."
    sudo tar -cJpf "${rootfs_output_dir}/${UBUNTU_DEV_TARBALL}" -C "${ROOTFS_DIR}" .
}

build_pyenv_rootfs() {
    log "Building Ubuntu 26.04 System-Wide pyenv (/opt/pyenv) + Python 3.12 Rootfs"
    sudo rm -rf "${ROOTFS_DIR}"
    mkdir -p "${ROOTFS_DIR}"
    local rootfs_output_dir="${SRC_DIR}/rootfs"

    if [[ ! -f "${rootfs_output_dir}/${UBUNTU_DEV_TARBALL}" ]]; then
        build_dev_rootfs
    fi
    sudo tar -xpf "${SRC_DIR}/rootfs/${UBUNTU_DEV_TARBALL}" -C "${ROOTFS_DIR}"

    sudo cp -r ${SRC_DIR}/pyenv ${ROOTFS_DIR}/opt
    sudo mkdir -p "${ROOTFS_DIR}"/opt/pyenv/cache
    sudo cp ${EXT_DIR}/python/${PYTHON_TARBALL} ${ROOTFS_DIR}/opt/pyenv/cache

    mount_rootfs "${ROOTFS_DIR}"

    run_chroot "${ROOTFS_DIR}" -eux <<'CHROOT_EOF'
        apt update && apt upgrade -y

        # Install Python build dependencies required by pyenv
        apt install -y --no-install-recommends \
            libssl-dev libxml2-dev libxmlsec1-dev liblzma-dev \
            libreadline-dev libsqlite3-dev libncurses-dev libffi-dev tk-dev 

        export PYENV_ROOT="/opt/pyenv"

        export PATH="${PYENV_ROOT}/bin:${PATH}"
        eval "$(pyenv init -)"

        # Install latest 3.12.x release (or set e.g. PYTHON_VER="3.12.8")
        PYTHON_VER=3.12.16
        PYTHON_CONFIGURE_OPTS="--disable-test-modules" pyenv install -s "${PYTHON_VER}"
        pyenv global "${PYTHON_VER}"

        # Expose pyenv globally for all interactive login shells (root & ubuntu)
        cat << 'PROFILE_EOF' > /etc/profile.d/pyenv.sh
export PYENV_ROOT="/opt/pyenv"
if [ -d "${PYENV_ROOT}/bin" ]; then
    export PATH="${PYENV_ROOT}/bin:${PATH}"
    eval "$(pyenv init - --no-rehash)"
fi
PROFILE_EOF
        chmod 0644 /etc/profile.d/pyenv.sh

        # Also source in /etc/bash.bashrc for non-login interactive shells (e.g. Weston terminal)
        if ! grep -q "PYENV_ROOT" /etc/bash.bashrc; then
            cat << 'BASHRC_EOF' >> /etc/bash.bashrc

export PYENV_ROOT="/opt/pyenv"
if [ -d "${PYENV_ROOT}/bin" ]; then
    export PATH="${PYENV_ROOT}/bin:${PATH}"
    eval "$(pyenv init - --no-rehash)"
fi
BASHRC_EOF
        fi

        apt clean
        rm -rf /var/lib/apt/lists/*
        rm -rf /var/cache/
        rm -rf /opt/pyenv/cache/*
        mkdir -p /var/cache/apt/archives/partial
CHROOT_EOF

    umount_rootfs "${ROOTFS_DIR}"

    log "Creating Ubuntu 26.04 pyenv rootfs tarball ..."
    sudo tar -cJpf "${rootfs_output_dir}/${UBUNTU_PYENV_TARBALL}" -C "${ROOTFS_DIR}" .
}

build_rknpu_rootfs() {
    log "Building Ubuntu 26.04 RKNPU Rootfs"
    sudo rm -rf "${ROOTFS_DIR}"
    mkdir -p "${ROOTFS_DIR}"
    local rootfs_output_dir="${SRC_DIR}/rootfs"

    if [[ ! -f "${rootfs_output_dir}/${UBUNTU_PYENV_TARBALL}" ]]; then
        build_pyenv_rootfs
    fi
    sudo tar -xpf "${SRC_DIR}/rootfs/${UBUNTU_PYENV_TARBALL}" -C "${ROOTFS_DIR}"

    sudo mkdir -p ${ROOTFS_DIR}/oem/usr/lib
    sudo cp ${EXT_DIR}/rknn-toolkit2/${RKNN_BRANCH}/rknpu2/runtime/Linux/librknn_api/aarch64/*.so ${ROOTFS_DIR}/usr/lib/
    sudo cp ${EXT_DIR}/rknn-toolkit2/${RKNN_BRANCH}/rknpu2/runtime/Linux/librknn_api/aarch64/*.so ${ROOTFS_DIR}/oem/usr/lib/
    sudo cp ${EXT_DIR}/rknn-toolkit2/${RKNN_BRANCH}/rknpu2/runtime/Linux/librknn_api/include/* ${ROOTFS_DIR}/usr/include/
    sudo cp ${EXT_DIR}/rknn-toolkit2/${RKNN_BRANCH}/rknpu2/runtime/Linux/rknn_server/aarch64/usr/bin/* ${ROOTFS_DIR}/usr/bin/
    sudo cp -r ${EXT_DIR}/rknn-toolkit2/${RKNN_BRANCH}/rknpu2/runtime/Linux/examples ${ROOTFS_DIR}/root/
    sudo cp -r ${EXT_DIR}/rknn-toolkit2/${RKNN_BRANCH}/rknn-toolkit-lite2/examples ${ROOTFS_DIR}/root/

    mount_rootfs "${ROOTFS_DIR}"

    run_chroot "${ROOTFS_DIR}" -eux <<'CHROOT_EOF'
        apt update && apt upgrade -y

        pip config set global.index-url https://pypi.tuna.tsinghua.edu.cn/simple
        pip install --upgrade pip
        pip install opencv-python-headless rknn-toolkit-lite2 onnxruntime pyyaml

        apt clean
        rm -rf /var/lib/apt/lists/*
        rm -rf /var/cache/
        rm -rf /root/.cache/
        mkdir -p /var/cache/apt/archives/partial
CHROOT_EOF

    umount_rootfs "${ROOTFS_DIR}"

    log "Creating Ubuntu 26.04 RKNPU rootfs tarball ..."
    sudo tar -cJpf "${rootfs_output_dir}/${UBUNTU_RKNPU_TARBALL}" -C "${ROOTFS_DIR}" .
}

build_weston_rootfs() {
    log "Building Ubuntu 26.04 weston Rootfs"
    sudo rm -rf "${ROOTFS_DIR}"
    mkdir -p "${ROOTFS_DIR}"
    local rootfs_output_dir="${SRC_DIR}/rootfs"

    if [[ ! -f "${rootfs_output_dir}/${UBUNTU_RKNPU_TARBALL}" ]]; then
        build_rknpu_rootfs
    fi
    sudo tar -xpf "${SRC_DIR}/rootfs/${UBUNTU_RKNPU_TARBALL}" -C "${ROOTFS_DIR}"

    mount_rootfs "${ROOTFS_DIR}"

    run_chroot "${ROOTFS_DIR}" -eux <<'CHROOT_EOF'
        apt update && apt upgrade -y

        #-------weston-------
        apt install -y --no-install-recommends weston glmark2-es2-wayland greetd gtkgreet
        #-------explorer-------
        apt install -y --no-install-recommends pcmanfm gvfs gvfs-backends at-spi2-core epiphany-browser
        #-------multimedia-------
        apt install -y --no-install-recommends alsa-utils pipewire pipewire-audio pipewire-pulse pipewire-alsa wireplumber pulseaudio-utils v4l-utils imv

        usermod -aG video,render,input _greetd

        systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service

        echo 'WEBKIT_DISABLE_DMABUF_RENDERER=1' >> /etc/environment
        
        apt clean
        rm -rf /var/lib/apt/lists/*
        rm -rf /var/cache/
        mkdir -p /var/cache/apt/archives/partial
CHROOT_EOF

    umount_rootfs "${ROOTFS_DIR}"

    log "Creating Ubuntu 26.04 weston rootfs tarball ..."
    sudo tar -cJpf "${rootfs_output_dir}/${UBUNTU_WESTON_TARBALL}" -C "${ROOTFS_DIR}" .
}

fetch_sources_for_build_mpp() {
    local mpp_sources_dir="${SRC_DIR}/mpp"
    mkdir -p "${mpp_sources_dir}"

    log "Fetching Rockchip Media Process Platform (MPP) module"
    if [[ ! -d "${mpp_sources_dir}/mpp-develop/.git" ]]; then
        git clone --depth 1 "${ROCKCHIP_MPP_REPO}" "${mpp_sources_dir}/mpp-develop"
    fi

    log "Fetching libplacebo"
    if [[ ! -d "${mpp_sources_dir}/libplacebo/.git" ]]; then
        git clone --recursive "${LIBPLACEBO_REPO}" "${mpp_sources_dir}/libplacebo"
    fi

    log "Fetching FFmpeg for Rockchip"
    if [[ ! -d "${mpp_sources_dir}/ffmpeg-rockchip/.git" ]]; then
        git clone --depth 1 "${FFMPEG_ROCKCHIP_REPO}" "${mpp_sources_dir}/ffmpeg-rockchip"
    fi

    log "Fetching mpv media player"
    if [[ ! -d "${mpp_sources_dir}/mpv/.git" ]]; then
        git clone --depth 1 "${MPV_REPO}" "${mpp_sources_dir}/mpv"
        apply_patches "${mpp_sources_dir}/mpv" "${WORK_DIR}/patches/mpv"
    fi
}

build_mpp_rootfs() {
    log "Building Ubuntu 26.04 mpp Rootfs"
    sudo rm -rf "${ROOTFS_DIR}"
    mkdir -p "${ROOTFS_DIR}"
    local rootfs_output_dir="${SRC_DIR}/rootfs"

    if [[ ! -f "${rootfs_output_dir}/${UBUNTU_WESTON_TARBALL}" ]]; then
        build_weston_rootfs
    fi
    sudo tar -xpf "${SRC_DIR}/rootfs/${UBUNTU_WESTON_TARBALL}" -C "${ROOTFS_DIR}"

    fetch_sources_for_build_mpp
    sudo cp -r "${SRC_DIR}/mpp" "${ROOTFS_DIR}"
    sudo cp "${EXT_DIR}/mediamtx/${MEDIAMTX_DEB}" "${ROOTFS_DIR}/mpp"
    sudo tar -xf "${EXT_DIR}/${LIBRGA_TARBALL}" -C "${ROOTFS_DIR}/mpp"

    mount_rootfs "${ROOTFS_DIR}"

    run_chroot "${ROOTFS_DIR}" -eux <<'CHROOT_EOF'
        apt update && apt upgrade -y

        apt install -y --no-install-recommends \
        wayland-protocols libxkbcommon-dev libwayland-egl-backend-dev \
        libgbm-dev libdisplay-info-dev libegl-dev libgles-dev \
        libasound2-dev libpulse-dev libpipewire-0.3-dev \
        libluajit-5.1-dev libmujs-dev \
        liblcms2-dev libzimg-dev libuchardet-dev libjpeg-dev \
        libxrandr-dev libxfixes-dev libxpresent-dev libass-dev libdrm-dev libwayland-dev 
        
        cd /mpp
        #---------------------------librga--------------------------
        meson setup librga librga/build --prefix=/usr --libdir=lib/aarch64-linux-gnu
        ninja -C librga/build
        ninja -C librga/build install
        ldconfig
        #---------------------------rockchip_mpp--------------------------
        cd /mpp/mpp-develop
        cd build/linux/aarch64
        ./make-Makefiles.bash
        make install
        ldconfig
        #---------------------------libplacebo--------------------------
        cd /mpp/libplacebo
        meson setup build --prefix=/usr/local -Dvulkan=disabled -Dopengl=enabled
        ninja -C build
        ninja -C build install
        ldconfig
        #---------------------------ffmpeg--------------------------
        cd /mpp/ffmpeg-rockchip/
        ./configure --prefix=/usr/local --enable-gpl --enable-version3 --enable-libdrm \
        --enable-rkmpp --enable-rkrga --enable-shared --enable-openssl
        make -j4
        make install
        ldconfig
        #---------------------------mpv--------------------------
        cd /mpp/mpv
        export PKG_CONFIG_PATH=/usr/local/lib/pkgconfig:/usr/local/lib/aarch64-linux-gnu/pkgconfig

        meson setup build \
        --prefix=/usr/local \
        --buildtype=release \
        -Dlibmpv=true \
        -Dwayland=enabled \
        -Ddrm=enabled \
        -Dgbm=enabled \
        -Degl=enabled \
        -Degl-drm=enabled \
        -Degl-wayland=enabled \
        -Dplain-gl=enabled \
        -Dgl=enabled \
        -Dvulkan=disabled \
        -Dx11=disabled

        ninja -C build -j$(nproc)
        ninja -C build install
        ldconfig

        #--------------------------------------------------------
        apt install -y /mpp/*.deb
        sudo sed -i 's/^authInternalUsers: \[\]/authInternalUsers:\n  - user: any\n    pass:\n    ips: []\n    permissions:\n      - action: publish\n      - action: read\n      - action: playback/' /etc/mediamtx/mediamtx.yml

        usermod -aG sudo,dialout,video,audio,plugdev ubuntu

        echo "MESA_LOG_FILE=/dev/null" >> /etc/environment
        echo 'mpp_log_level=1' >> /etc/environment

        apt clean
        rm -rf /mpp
        rm -rf /var/lib/apt/lists/*
        rm -rf /var/cache/
        mkdir -p /var/cache/apt/archives/partial
CHROOT_EOF

    umount_rootfs "${ROOTFS_DIR}"

    log "Creating Ubuntu 26.04 mpp rootfs tarball ..."
    sudo tar -cJpf "${rootfs_output_dir}/${UBUNTU_MPP_TARBALL}" -C "${ROOTFS_DIR}" .
}

create_rootfs_image() {
    log "Creating rootfs image: ${ROOTFS_IMG_FILE}"
    local image_output_dir="${OUT_DIR}/rootfs"
    mkdir -p "${image_output_dir}"

    if mount | grep -q "${ROOTFS_DIR}/"; then
        echo "Error: Virtual filesystems are still mounted under ${ROOTFS_DIR}" >&2
        exit 1
    fi

    # Apparent size + max alignment (file_count * 4 KiB) + max journal size
    IMAGE_SIZE_MB=$(( $(sudo du --apparent-size -sm "${ROOTFS_DIR}" | cut -f1) + $(sudo find "${ROOTFS_DIR}" | wc -l) * 4 / 1024 + 64 ))

    rm -f "${ROOTFS_IMG_FILE}"
    sudo mkfs.ext4 -F -L rootfs -d "${ROOTFS_DIR}" "${ROOTFS_IMG_FILE}" "${IMAGE_SIZE_MB}M"
    sudo chown "${USER}:${USER}" "${ROOTFS_IMG_FILE}"

    e2fsck -n "${ROOTFS_IMG_FILE}"
}


build_rootfs_image() {
    log "Building Ubuntu 26.04 Rootfs Image"
    
    local rootfs_output_dir="${SRC_DIR}/rootfs"
    if [[ ! -f "${rootfs_output_dir}/${UBUNTU_MPP_TARBALL}" ]]; then
        build_mpp_rootfs
    fi

    sudo rm -rf "${ROOTFS_DIR}"
    mkdir -p "${ROOTFS_DIR}"
    sudo tar -xpf "${SRC_DIR}/rootfs/${UBUNTU_MPP_TARBALL}" -C "${ROOTFS_DIR}"

    #-------------------------install modules & overlay--------------------------
    sudo cp -vr ${OUT_DIR}/kernel/modules/lib/modules/. ${ROOTFS_DIR}/lib/modules
    sudo cp -vr ${WORK_DIR}/patches/rootfs/overlay/* ${ROOTFS_DIR}

    mount_rootfs "${ROOTFS_DIR}"
    run_chroot "${ROOTFS_DIR}" -eux <<'CHROOT_EOF'
    #---------------------------------configure---------------------------------
    ln -svf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf


CHROOT_EOF

    umount_rootfs "${ROOTFS_DIR}"

    create_rootfs_image

}

pack_image() {
    log "Creating bootable image: ${IMG_FILE}"

    mkdir -p "${OUT_DIR}/images" "${MNT_DIR}"

    rm -f "${IMG_FILE}"
    truncate -s "${IMG_SIZE}" "${IMG_FILE}"
    sudo parted -s "${IMG_FILE}" mklabel gpt
    sudo parted -s "${IMG_FILE}" mkpart primary ext4 16MiB 528MiB
    sudo parted -s "${IMG_FILE}" set 1 boot on
    sudo parted -s "${IMG_FILE}" mkpart primary ext4 528MiB 100%
    sudo dd if="${OUT_DIR}/u-boot/u-boot-rockchip.bin" of="${IMG_FILE}" seek=64 conv=notrunc,fsync
    LOOP_DEV=$(sudo losetup --find --show --partscan "${IMG_FILE}")
    sudo partprobe "${LOOP_DEV}" || true
    sleep 1
    sudo mkfs.ext4 -F -L boot "${LOOP_DEV}p1"
    sudo mkfs.ext4 -F -L rootfs "${LOOP_DEV}p2"
    sudo mount "${LOOP_DEV}p1" "${MNT_DIR}"
    sudo mkdir -p "${MNT_DIR}/extlinux"
    sudo cp -f "${OUT_DIR}/kernel/Image" "${MNT_DIR}/"
    sudo cp -f "${OUT_DIR}/kernel/${KERNEL_DTB}" "${MNT_DIR}/"
    cat <<EXTLINUX | sudo tee "${MNT_DIR}/extlinux/extlinux.conf" >/dev/null
    default ubuntu
    timeout 20
    label ubuntu
    kernel /Image
    fdt /${KERNEL_DTB}
    append earlycon=uart8250,mmio32,0xfe660000 console=ttyS2,1500000 root=LABEL=rootfs rw rootwait
EXTLINUX
    sudo umount "${MNT_DIR}"
    sudo mount "${LOOP_DEV}p2" "${MNT_DIR}"
    sudo cp -a "${ROOTFS_DIR}/." "${MNT_DIR}/"
    sync
    sudo umount "${MNT_DIR}"
    sudo rm -rf "${MNT_DIR}"
    sudo losetup -d "${LOOP_DEV}"
    LOOP_DEV=""
}

cmd="${1:-all}"
case "${cmd}" in
all)
    echo "Usage: $0 [uboot|kernel|image|sources|mpp_sources|mpp_rootfs|rootfs_image|chroot|umount]" >&2
    exit 1
;;
sources)
    fetch_sources
;;
mpp_sources)
    fetch_sources_for_build_mpp
;;
uboot)
    fetch_sources
    build_uboot
;;
kernel)
    fetch_sources
    build_kernel
;;
image)
    build_rootfs_image
    pack_image
    echo "Output image : ${IMG_FILE}"
    echo "Flash command: sudo dd if=${IMG_FILE} of=/dev/sdX bs=4M conv=fsync status=progress"
;;
rootfs_image)
    build_rootfs_image
;;
rootfs_image_file)
    create_rootfs_image
;;
mpp_rootfs)
    build_mpp_rootfs
;;
weston_rootfs)
    build_weston_rootfs
;;
rknpu_rootfs)
    build_rknpu_rootfs
;;
pyenv_rootfs)
    build_pyenv_rootfs
;;
dev_rootfs)
    build_dev_rootfs
;;
mini_rootfs)
    build_mini_rootfs
;;
base_rootfs)
    build_base_rootfs
;;
chroot)
    mount_rootfs "${ROOTFS_DIR}"
    run_chroot
;;
umount)
    umount_rootfs "${ROOTFS_DIR}"
;;
*)
echo "Usage: $0 [uboot|kernel|image|sources|mpp_sources|mpp_rootfs|rootfs_image|chroot|umount]" >&2
exit 1
;;
esac
