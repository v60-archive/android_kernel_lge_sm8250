#!/bin/bash

# Some logics of this script are copied from [scripts/build_kernel]. Thanks to UtsavBalar1231.

# Ensure the script exits on error
set -e

TOOLCHAIN_PATH=$HOME/toolchain/bin
TARGET_DEVICE=$1

if [ -z "$1" ]; then
    echo "Error: No argument provided, please specific a target device." 
    echo "Optional args: [ksu] [nethunter]"
    echo "Examples:"
    echo "Build for timelm without KernelSU:"
    echo "    bash build.sh timelm"
    echo "Build for timelm with KernelSU:"
    echo "    bash build.sh timelm ksu"
    echo "Build for evox with KernelSU and NetHunter:"
    echo "    bash build.sh evox ksu nethunter"
    exit 1
fi



if [ ! -d $TOOLCHAIN_PATH ]; then
    echo "TOOLCHAIN_PATH [$TOOLCHAIN_PATH] does not exist."
    echo "Please ensure the toolchain is there, or change TOOLCHAIN_PATH in the script to your toolchain path."
    exit 1
fi

echo "TOOLCHAIN_PATH: [$TOOLCHAIN_PATH]"
export PATH="$TOOLCHAIN_PATH:$PATH"

if ! command -v clang >/dev/null 2>&1; then
    echo "[clang] does not exist, please check your environment."
    exit 1
fi


# Enable ccache for speed up compiling 
export CCACHE_DIR="$HOME/.cache/ccache_mikernel" 
export CC="clang"
export CXX="clang++"
export PATH="/usr/lib/ccache:$PATH"
export CCACHE_COMPILERCHECK=content
export CCACHE_SLOPPINESS=time_macros,include_file_mtime,include_file_ctime
echo "CCACHE_DIR: [$CCACHE_DIR]"

# Export Build Info
export KBUILD_BUILD_USER="kiyomi"
export KBUILD_BUILD_HOST="yuki"
export KBUILD_BUILD_TIMESTAMP=$(TZ="Japan" date)

MAKE_ARGS="ARCH=arm64 \
           SUBARCH=arm64 \
           O=out \
           CC=clang \
           HOSTCC=clang \
           CLANG_TRIPLE=aarch64-linux-gnu- \
           LD=ld.lld \
           AR=llvm-ar \
           NM=llvm-nm \
           OBJCOPY=llvm-objcopy \
           OBJDUMP=llvm-objdump \
           STRIP=llvm-strip"


if [ "$1" == "j1" ]; then
    make $MAKE_ARGS -j1
    exit
fi

if [ "$1" == "continue" ]; then
    make $MAKE_ARGS -j$(nproc)
    exit
fi

if [ ! -f "arch/arm64/configs/${TARGET_DEVICE}_defconfig" ]; then
    echo "No target device [${TARGET_DEVICE}] found."
    echo "Avaliable defconfigs, please choose one target from below down:"
    ls arch/arm64/configs/*_defconfig
    exit 1
fi


# Check clang is existing.
echo "[clang --version]:"
clang --version



KSU_ENABLE=0
NETHUNTER_ENABLE=0
for arg in "${@:2}"; do
    case "$arg" in
        ksu)
            KSU_ENABLE=1
            ;;
        nethunter)
            NETHUNTER_ENABLE=1
            ;;
        *)
            echo "Warning: Unknown argument [$arg], ignoring."
            ;;
    esac
done

if [ $KSU_ENABLE -eq 1 ]; then
    KSU_ZIP_STR=ReSukiSU-SuSFS
else
    KSU_ZIP_STR=NoKernelSU
fi

if [ $NETHUNTER_ENABLE -eq 1 ]; then
    KSU_ZIP_STR="${KSU_ZIP_STR}-NetHunter"
fi


echo "TARGET_DEVICE: $TARGET_DEVICE"
echo "KSU_ENABLE: $KSU_ENABLE | NETHUNTER_ENABLE: $NETHUNTER_ENABLE"

if [ $KSU_ENABLE -eq 1 ]; then
    echo "KSU is enabled"
    curl -LSs "https://raw.githubusercontent.com/Baka-SU/BakaSU/main/kernel/setup.sh" | bash
    curl https://raw.githubusercontent.com/maxsteeel/nomount/refs/heads/dev/kernel/setup.sh | bash
else
    echo "KSU is disabled"
fi

# Clear Previous Build
#rm -rf out/
rm -rf anykernel/

echo "Clone AnyKernel3 for packing kernel (repo: https://github.com/kiy017/AnyKernel3)"
git clone https://github.com/kiy017/AnyKernel3.git -b master --single-branch --depth=1 anykernel

# ------------- Building Kernel -------------

echo "Building Kernel......"
make $MAKE_ARGS ${TARGET_DEVICE}_defconfig

if [ $NETHUNTER_ENABLE -eq 1 ]; then
    if [ -f "arch/arm64/configs/nethunter.config" ]; then
        NETHUNTER_CFG="arch/arm64/configs/nethunter.config"
    elif [ -f "nethunter.config" ]; then
        NETHUNTER_CFG="nethunter.config"
    else
        echo "Error: nethunter.config not found (checked arch/arm64/configs/nethunter.config and ./nethunter.config)."
        exit 1
    fi
    echo "Merging NetHunter config [$NETHUNTER_CFG] with ${TARGET_DEVICE}_defconfig..."
    ARCH=arm64 KCONFIG_CONFIG=out/.config scripts/kconfig/merge_config.sh -m -O out out/.config "$NETHUNTER_CFG"
fi

if [ $KSU_ENABLE -eq 1 ]; then
    scripts/config --file out/.config \
    -e KSU \
    -e THREAD_INFO_IN_TASK \
    -e KSU_SUSFS \
    -e KSU_SUSFS_SUS_PATH \
    -e KSU_SUSFS_SUS_MOUNT \
    -e KSU_SUSFS_SUS_KSTAT \
    -e KSU_SUSFS_SUS_KSTAT_REDIRECT \
    -e KSU_SUSFS_SPOOF_UNAME \
    -e KSU_SUSFS_ENABLE_LOG \
    -e KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
    -e KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
    -e KSU_SUSFS_OPEN_REDIRECT \
    -e KSU_SUSFS_SUS_MAP \
    -e KSU_SUSFS_PRIORITY_UID_FILTER \
    -e KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT \
    -e KSU_MULTI_MANAGER_SUPPORT \
    -e KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT \
    -e KPM \
    -e TMPFS_XATTR \
    -e TMPFS_POSIX_ACL \
    -e NOMOUNT
else
    scripts/config --file out/.config -d KSU
fi

scripts/config --file out/.config \
    -e REKERNEL \
    -e REKERNEL_NETWORK

make $MAKE_ARGS olddefconfig
make $MAKE_ARGS -j$(nproc)

# Check if kernel image exists
if [ -f "out/arch/arm64/boot/Image" ]; then
    echo "The file [out/arch/arm64/boot/Image] exists. Kernel Build successfully."
else
    echo "The file [out/arch/arm64/boot/Image] does not exist. Seems Kernel build failed."
    exit 1
fi

# Patch Kernel For KPM Support

if [ $KSU_ENABLE -eq 1 ]; then
    cd out/arch/arm64/boot/
    wget https://github.com/SukiSU-Ultra/SukiSU_KernelPatch_patch/releases/download/0.13.0/patch_linux
    chmod +x patch_linux
    ./patch_linux
    rm Image
    mv oImage Image
    cd -
fi
echo " KPM patch successful"
echo "Generating [out/arch/arm64/boot/dtb]......"
find out/arch/arm64/boot/dts -name '*.dtb' -exec cat {} + >out/arch/arm64/boot/dtb

rm -rf anykernel/kernels/

# Genrate Image-dtb
if [ ! -f "out/arch/arm64/boot/Image.gz" ] && [ -f "out/arch/arm64/boot/Image" ]; then
    echo "Merging Image.gz and compiled DTBs into integrated image..."
    cat out/arch/arm64/boot/Image $(find out/arch/arm64/boot/dts/ -name "*.dtb") > out/arch/arm64/boot/Image-dtb
    echo "Generated integrated Image-dtb binary!"
fi

# Fix and copy modules
if grep -q "CONFIG_MODULES=y" "out/.config"; then
    echo "Compiling and installing modules..."
    MODULES_OUT="$(pwd)/out/modules_out"
    rm -rf "$MODULES_OUT"
    
#Specify Modules path
    make $MAKE_ARGS INSTALL_MOD_PATH="$MODULES_OUT" INSTALL_MOD_STRIP=1 modules_install

    if [ -d "$MODULES_OUT/lib/modules" ]; then
        TARGET_KV_DIR=$(find "$MODULES_OUT/lib/modules" -mindepth 1 -maxdepth 1 -type d | head -n 1)
        KVER=$(basename "$TARGET_KV_DIR")

        # Package only non-ramdisk (NetHunter) loadable modules flat in the root of nethunter-modules.zip
        if [ $NETHUNTER_ENABLE -eq 1 ]; then
            echo "Packaging NetHunter loadable modules (flat root, excluding ramdisk modules) into nethunter-modules.zip..."
            NH_MOD_STAGE="$MODULES_OUT/nethunter_modules_stage"
            rm -rf "$NH_MOD_STAGE" nethunter-modules.zip
            mkdir -p "$NH_MOD_STAGE"

            # Copy all non-ramdisk .ko modules flat into the zip root
            find "$TARGET_KV_DIR/kernel" -name "*.ko" \
                ! -path "*techpack/audio*" \
                ! -path "*qcacld-3.0*" \
                ! -name "cxd22xx.ko" \
                ! -name "gspca_main.ko" \
                ! -name "rmnet_perf.ko" \
                ! -name "rmnet_shs.ko" \
                ! -name "wmc_drv.ko" \
                ! -name "tcp_bic.ko" \
                ! -name "tcp_westwood.ko" \
                ! -name "tcp_htcp.ko" | while read -r nh_mod; do
                cp "$nh_mod" "$NH_MOD_STAGE/$(basename "$nh_mod")"
            done
            find "$NH_MOD_STAGE" -name "*.ko" -type f -exec chmod 644 {} +

            # Build flat modules.dep in the zip root for only the modules present in NH_MOD_STAGE
            : > "$NH_MOD_STAGE/modules.dep"
            if [ -f "$TARGET_KV_DIR/modules.dep" ]; then
                while IFS= read -r dep_line; do
                    mod_target=$(basename "${dep_line%%:*}")
                    if [ -f "$NH_MOD_STAGE/$mod_target" ]; then
                        dep_rhs="${dep_line#*:}"
                        flat_deps=""
                        for dep in $dep_rhs; do
                            flat_deps="$flat_deps $(basename "$dep")"
                        done
                        echo "${mod_target}:${flat_deps}" >> "$NH_MOD_STAGE/modules.dep"
                    fi
                done < "$TARGET_KV_DIR/modules.dep"
            fi
            chmod 644 "$NH_MOD_STAGE/modules.dep"

            NH_MOD_ZIP="$(pwd)/nethunter-modules.zip"
            (cd "$NH_MOD_STAGE" && zip -q -r9 "$NH_MOD_ZIP" ./*)
            rm -rf "$NH_MOD_STAGE"
            echo "Created [./nethunter-modules.zip]"
        fi

        echo "Translating kernel build footprints to exact stock firmware signatures..."
        FLAT_STAGE="$MODULES_OUT/flat_modules"
        mkdir -p "$FLAT_STAGE"

        # Rename audio Modules
        find "$TARGET_KV_DIR/kernel/techpack/audio" -name "*.ko" 2>/dev/null | while read -r audio_mod; do
            base_name=$(basename "$audio_mod" ".ko")
            if [ "$base_name" = "machine_dlkm" ]; then
                cp "$audio_mod" "$FLAT_STAGE/audio_machine_kona.ko"
            else
                # Strip _dlkm suffix if present and prepend audio_
                clean_name=$(echo "$base_name" | sed 's/_dlkm//')
                cp "$audio_mod" "$FLAT_STAGE/audio_${clean_name}.ko"
            fi
        done

        # Reaname Wifi Module
        if [ -f "$TARGET_KV_DIR/kernel/drivers/staging/qcacld-3.0/wlan.ko" ]; then
            cp "$TARGET_KV_DIR/kernel/drivers/staging/qcacld-3.0/wlan.ko" "$FLAT_STAGE/qca_cld3_qca6390.ko"
        fi

        # Gather remaining stock system driver binaries for ramdisk
        # (When NetHunter is enabled, keep only the exact stock misc modules in ramdisk so extra NH modules stay unloadable in nethunter-modules.zip)
        if [ $NETHUNTER_ENABLE -eq 1 ]; then
            for stock_mod in cxd22xx.ko gspca_main.ko rmnet_perf.ko rmnet_shs.ko wmc_drv.ko tcp_bic.ko tcp_westwood.ko tcp_htcp.ko; do
                found_mod=$(find "$TARGET_KV_DIR/kernel" -name "$stock_mod" | head -n 1)
                if [ -n "$found_mod" ]; then
                    cp "$found_mod" "$FLAT_STAGE/$stock_mod"
                fi
            done
        else
            find "$TARGET_KV_DIR/kernel" -name "*.ko" ! -path "*qcacld-3.0*" ! -path "*techpack/audio*" | while read -r misc_mod; do
                base_name=$(basename "$misc_mod")
                cp "$misc_mod" "$FLAT_STAGE/$base_name"
            done
        fi

        # Clean out original upstream nested kernel directory structures
        rm -rf "$TARGET_KV_DIR/kernel"
        rm -f "$TARGET_KV_DIR"/source "$TARGET_KV_DIR"/build

        # Swap corrected, flattened files directly into module execution root
        mv "$FLAT_STAGE"/* "$TARGET_KV_DIR/"
        rm -rf "$FLAT_STAGE"

        # Set file permissions 
        find "$TARGET_KV_DIR" -name "*.ko" -type f -exec chmod 644 {} +

        # Generate modules.dep for ramdisk (/lib/modules)
        echo "Injecting ramdisk modules.dep layout..."
        cat << 'EOF' > "$TARGET_KV_DIR/modules.dep"
/lib/modules/audio_adsp_loader.ko: /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_stub.ko:
/lib/modules/audio_tx_macro.ko: /lib/modules/audio_swr_ctrl.ko /lib/modules/audio_swr.ko /lib/modules/audio_wcd_core.ko /lib/modules/audio_bolero_cdc.ko /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/tcp_westwood.ko:
/lib/modules/tcp_bic.ko:
/lib/modules/audio_wcd9xxx.ko: /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_q6_notifier.ko: /lib/modules/audio_q6_pdr.ko
/lib/modules/audio_wcd_core.ko:
/lib/modules/audio_wsa883x.ko: /lib/modules/audio_swr.ko /lib/modules/audio_wcd_core.ko
/lib/modules/audio_snd_event.ko:
/lib/modules/cxd22xx.ko:
/lib/modules/audio_machine_kona.ko: /lib/modules/audio_wcd938x.ko /lib/modules/audio_mbhc.ko /lib/modules/audio_es9218.ko /lib/modules/audio_wcd9xxx.ko /lib/modules/audio_wsa881x.ko /lib/modules/audio_wsa883x.ko /lib/modules/audio_swr.ko /lib/modules/audio_wcd_core.ko /lib/modules/audio_bolero_cdc.ko /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_rx_macro.ko: /lib/modules/audio_swr_ctrl.ko /lib/modules/audio_swr.ko /lib/modules/audio_wcd_core.ko /lib/modules/audio_bolero_cdc.ko /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_wcd938x.ko: /lib/modules/audio_mbhc.ko /lib/modules/audio_es9218.ko /lib/modules/audio_wcd9xxx.ko /lib/modules/audio_swr.ko /lib/modules/audio_wcd_core.ko /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_swr_ctrl.ko: /lib/modules/audio_swr.ko /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_tfa9878.ko: /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_va_macro.ko: /lib/modules/audio_swr_ctrl.ko /lib/modules/audio_swr.ko /lib/modules/audio_wcd_core.ko /lib/modules/audio_bolero_cdc.ko /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_usf.ko: /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/wmc_drv.ko:
/lib/modules/audio_bolero_cdc.ko: /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/rmnet_perf.ko:
/lib/modules/audio_wsa_macro.ko: /lib/modules/audio_swr_ctrl.ko /lib/modules/audio_swr.ko /lib/modules/audio_wcd_core.ko /lib/modules/audio_bolero_cdc.ko /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_wcd938x_slave.ko: /lib/modules/audio_swr.ko
/lib/modules/audio_apr.ko: /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/tcp_htcp.ko:
/lib/modules/audio_native.ko: /lib/modules/audio_platform.ko /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_platform.ko: /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_q6_pdr.ko:
/lib/modules/audio_hdmi.ko:
/lib/modules/audio_q6.ko: /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/audio_swr.ko:
/lib/modules/qca_cld3_qca6390.ko:
/lib/modules/audio_es9218.ko:
/lib/modules/audio_pinctrl_lpi.ko: /lib/modules/audio_q6.ko /lib/modules/audio_apr.ko /lib/modules/audio_q6_notifier.ko /lib/modules/audio_q6_pdr.ko /lib/modules/audio_snd_event.ko
/lib/modules/gspca_main.ko:
/lib/modules/audio_wsa881x.ko: /lib/modules/audio_swr.ko /lib/modules/audio_wcd_core.ko
/lib/modules/rmnet_shs.ko:
/lib/modules/audio_mbhc.ko: /lib/modules/audio_es9218.ko
/lib/modules/audio_pinctrl_wcd.ko:
EOF

        # Generate modules.load for first-stage init
        find "$TARGET_KV_DIR" -maxdepth 1 -name "*.ko" -printf "%f\n" | sort > "$TARGET_KV_DIR/modules.load"

        touch "$TARGET_KV_DIR/modules.alias" "$TARGET_KV_DIR/modules.softdep"
        
        # Integrate Modules into AnyKernel Ramdisk (/lib/modules/)
        echo "Integrating modules into AnyKernel ramdisk (/lib/modules/)..."
        rm -rf anykernel/modules anykernel/ramdisk/lib/modules
        mkdir -p anykernel/ramdisk/lib/modules
        cp -r "$TARGET_KV_DIR"/* anykernel/ramdisk/lib/modules/
        chmod 755 anykernel/ramdisk anykernel/ramdisk/lib anykernel/ramdisk/lib/modules
        chmod 644 anykernel/ramdisk/lib/modules/*

        # Configure AnyKernel3 to install modules via ramdisk instead of /vendor
        sed -i 's/^do\.modules=1/do.modules=0/' anykernel/anykernel.sh
        if ! grep -q '\$ramdisk/lib/modules' anykernel/anykernel.sh; then
            sed -i '/chmod -R 750 \$ramdisk\/\*;/a chmod 755 $ramdisk/lib $ramdisk/lib/modules;\nchmod 644 $ramdisk/lib/modules/*;' anykernel/anykernel.sh
        fi
        echo "Modules Integrated into Ramdisk Successfully"
    fi
fi

cp out/arch/arm64/boot/Image-dtb anykernel/
cp out/arch/arm64/boot/dtb anykernel/


cd anykernel 

ZIP_FILENAME=kiyo_${TARGET_DEVICE}_${KSU_ZIP_STR}_$(date +'%Y%m%d_%H%M%S')_anykernel3.zip

zip -r9 $ZIP_FILENAME ./* -x .git .gitignore out/ ./*.zip

mv $ZIP_FILENAME ../

cd ..

echo "Kernel Build Finished"
echo "Done. The flashable zip is: [./$ZIP_FILENAME]"
