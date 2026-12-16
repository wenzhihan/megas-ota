#!/bin/bash

# 脚本名称: runUpdateMcu.sh
# 功能描述: MCU OTA 拉包脚本（GitHub 作为固件源，单版本 1.0.0.4）
# 基    于: E:\mega\upgrade\github\runUpdate-mcu-versioned.sh
#
# v2 改动:
#   1. MCU 包按 MCU 版本命名: Firmware-MegaS-MCU-<1.0.0.x>.zip
#      仓库路径: packages/mcu/<1.0.0.x>/
#   2. choice=2/3 或 version 形如 1.0.0.* 时进入 MCU 模式
#      - 跳过 SOC binver 比较（SOC 版本与 MCU 版本不同体系）
#      - 解压后调用包内 deploy_mcu.sh 执行真正 A/B OTA
#   3. SOC 升级动作仍全部注释（DRY-RUN），不影响系统包链路验证
#
# 用法: sudo ./runUpdateMcu.sh [dev] [megaS] <version> <choice>
#   version: MCU 版本 1.0.0.4（当前唯一发布版本）或系统版本 9.9.x（DRY-RUN）
#   choice : 0=null / 1=soc / 2=mcu / 3=soc+mcu

LOCK_FILE="/tmp/runUpdate.lock"
TOTAL_STEPS=7

DEV_MODE=0        # dev 模式：强制使用 DOWNLOAD_URL3（jsDelivr 镜像）
MEGAS_MODE=0      # megaS 模式：使用 megaS 专用固件包名
PRINT_URL=0       # --print-url：只打印拼出的 URL 后退出（离线自检）

while [ "$#" -gt 0 ]; do
    case "$1" in
        --print-url)
            PRINT_URL=1
            shift
            ;;
        dev)
            DEV_MODE=1
            shift
            ;;
        megaS)
            MEGAS_MODE=1
            shift
            ;;
        *)
            break
            ;;
    esac
done

if [ "$#" -lt 2 ]; then
    echo "Usage: sudo $0 [dev] [megaS] <version> <choice: 0-null, 1-soc, 2-mcu, 3-soc+mcu>"
    exit 1
fi

VERSION="$1"
CHOICE="$2"

# ---------------------------------------------------------------------------
# MCU 模式判定：choice=2/3 或版本号形如 1.0.0.x
# ---------------------------------------------------------------------------
MCU_MODE=0
case "$CHOICE" in
    2|3) MCU_MODE=1 ;;
esac
case "$VERSION" in
    1.0.0.*) MCU_MODE=1 ;;
esac

# ---------------------------------------------------------------------------
# 固件源地址：直接写整条 URL，不做 owner/repo/branch 拼接
#   换仓库时只需改下面对应分支里的 3 条 URL（+ SHA 自动取 $URL.sha256）
#   MCU 版本不做白名单限制，任意 <ver> 均拼出 packages/mcu/<ver>/Firmware-MegaS-MCU-<ver>.zip
#   （是否存在由下载环节判定；仓库当前有 1.0.0.4 / 1.0.0.5）
# ---------------------------------------------------------------------------
if [ "$MCU_MODE" -eq 1 ]; then
    PKG_DIR="packages/mcu/$VERSION"
    ZIP_NAME="Firmware-MegaS-MCU-$VERSION.zip"
    DOWNLOAD_URL="https://raw.githubusercontent.com/wenzhihan/megas-ota/main/packages/mcu/$VERSION/Firmware-MegaS-MCU-$VERSION.zip"
    DOWNLOAD_URL2="https://github.com/wenzhihan/megas-ota/raw/main/packages/mcu/$VERSION/Firmware-MegaS-MCU-$VERSION.zip"
    DOWNLOAD_URL3="https://cdn.jsdelivr.net/gh/wenzhihan/megas-ota@main/packages/mcu/$VERSION/Firmware-MegaS-MCU-$VERSION.zip"
    echo "[runUpdate] Mode: MCU  version=$VERSION  (整条 URL，新仓库)"
else
    PKG_DIR="packages/v9.9.22"
    if [ "$MEGAS_MODE" -eq 1 ]; then
        ZIP_NAME="Firmware-MegaS-9.9.22.zip"
        DOWNLOAD_URL="https://raw.githubusercontent.com/Monport-Laser-Office/MegaS-Firmware/main/packages/v9.9.22/Firmware-MegaS-9.9.22.zip"
        DOWNLOAD_URL2="https://github.com/Monport-Laser-Office/MegaS-Firmware/raw/main/packages/v9.9.22/Firmware-MegaS-9.9.22.zip"
        DOWNLOAD_URL3="https://cdn.jsdelivr.net/gh/Monport-Laser-Office/MegaS-Firmware@main/packages/v9.9.22/Firmware-MegaS-9.9.22.zip"
    else
        ZIP_NAME="Firmware-9.9.22.zip"
        DOWNLOAD_URL="https://raw.githubusercontent.com/Monport-Laser-Office/MegaS-Firmware/main/packages/v9.9.22/Firmware-9.9.22.zip"
        DOWNLOAD_URL2="https://github.com/Monport-Laser-Office/MegaS-Firmware/raw/main/packages/v9.9.22/Firmware-9.9.22.zip"
        DOWNLOAD_URL3="https://cdn.jsdelivr.net/gh/Monport-Laser-Office/MegaS-Firmware@main/packages/v9.9.22/Firmware-9.9.22.zip"
    fi
    echo "[runUpdate] Mode: SOC(DRY-RUN)  version=$VERSION"
fi

if [ "$PRINT_URL" -eq 1 ]; then
    echo "MODE=$([ "$MCU_MODE" -eq 1 ] && echo MCU || echo SOC)"
    echo "PKG_DIR=$PKG_DIR"
    echo "ZIP_NAME=$ZIP_NAME"
    echo "URL=$DOWNLOAD_URL"
    echo "SHA_URL=$DOWNLOAD_URL.sha256"
    echo "URL2=$DOWNLOAD_URL2"
    echo "URL3=$DOWNLOAD_URL3"
    exit 0
fi

# ---------------------------------------------------------------------------
# 单次升级日志：/home/cat/mcu_ota_log/<版本>_<NTP时间>.log
#   - 目录不存在则创建，属主 cat:cat（脚本以 root 跑，避免 cat 读不了）
#   - 终端输出全部 tee 进该日志（deploy_mcu.sh 的 log() 也走 stdout，一并落盘）
#   - 文件名时间取 NTP 同步后的 date（设备 RTC 会回退，必须用系统同步时间）
# ---------------------------------------------------------------------------
LOG_DIR="/home/cat/mcu_ota_log"
if mkdir -p "$LOG_DIR" 2>/dev/null; then
    _NTP_TS=$(date '+%Y%m%d_%H%M%S')       # 系统时钟已由 ntp 同步
    _SYNC=$(timedatectl show -p SystemClockSynchronized --value 2>/dev/null || echo unknown)
    RUN_LOG="$LOG_DIR/MCU_${VERSION}_${_NTP_TS}.log"
    : > "$RUN_LOG" 2>/dev/null
    chown cat:cat "$LOG_DIR" "$RUN_LOG" 2>/dev/null || true
    chmod 755 "$LOG_DIR" 2>/dev/null || true
    chmod 644 "$RUN_LOG" 2>/dev/null || true
    exec > >(tee -a "$RUN_LOG") 2>&1
    echo "[runUpdate] 单次升级日志: $RUN_LOG"
    echo "[runUpdate] 记录时间(NTP): $(date '+%F %T %Z')  clock_sync=$_SYNC"
else
    echo "[runUpdate] WARN: 无法创建日志目录 $LOG_DIR，本次不落盘"
    RUN_LOG=""
fi

# ---------------------------------------------------------------------------
# DNS 劫持修复：部分设备把 raw.githubusercontent.com 解析到 0.0.0.0
# 固定 GitHub raw 的 IP，避免测速误判 + 下载 Connection refused
# 幂等：已存在正确条目则跳过；存在旧的 0.0.0.0 条目先移除再写入
# ---------------------------------------------------------------------------
RAW_IP="185.199.108.133"
RAW_HOST="raw.githubusercontent.com"
if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    _HOSTS_FIX_NEEDED=0
    if grep -q "^[^#]*[[:space:]]${RAW_HOST}\([[:space:]]\|$\)" /etc/hosts 2>/dev/null; then
        grep -q "^${RAW_IP}[[:space:]]\+${RAW_HOST}\([[:space:]]\|$\)" /etc/hosts 2>/dev/null || _HOSTS_FIX_NEEDED=1
    else
        _HOSTS_FIX_NEEDED=1
    fi
    if [ "$_HOSTS_FIX_NEEDED" -eq 1 ]; then
        sudo -n sh -c '
            grep -v "[[:space:]]raw.githubusercontent.com\([[:space:]]\|$\)" /etc/hosts > /etc/hosts.mcuota.new 2>/dev/null || cp /etc/hosts /etc/hosts.mcuota.new
            printf "%s\n" "185.199.108.133 raw.githubusercontent.com" >> /etc/hosts.mcuota.new
            cat /etc/hosts.mcuota.new > /etc/hosts
            rm -f /etc/hosts.mcuota.new
        ' 2>/dev/null
        if grep -q "^${RAW_IP}[[:space:]]\+${RAW_HOST}\([[:space:]]\|$\)" /etc/hosts 2>/dev/null; then
            echo "[runUpdate] DNS fix: /etc/hosts 已固定 $RAW_HOST -> $RAW_IP"
        else
            echo "[runUpdate] WARN: /etc/hosts 写入失败，下载可能因 DNS 劫持失败"
        fi
    else
        echo "[runUpdate] DNS fix: /etc/hosts 已有正确 $RAW_HOST 映射，跳过"
    fi
else
    echo "[runUpdate] WARN: 无免密 sudo，跳过 DNS fix（DNS 劫持时下载会失败）"
fi

TARGET_DIR="/home/cat/pub"
TMP_DIR="/tmp/update_tmp"
ZIP_PATH="$TMP_DIR/$ZIP_NAME"
DISCOVER_URL="http://127.0.0.1:8080/discover"
SELECTED_URL=""

echo "[runUpdate] Firmware source : $DOWNLOAD_URL"
echo "[runUpdate] Mode            : DRY-RUN (实际升级动作已注释，不会改动 $TARGET_DIR，不会重启)"

# 目录同步
sync_copy() {
    local src="$1"
    local dst="$2"
    mkdir -p "$dst"
    if command -v rsync >/dev/null 2>&1; then
        rsync -a "$src"/ "$dst"/
    else
        (cd "$src" && tar -cf - .) | (cd "$dst" && tar -xf -)
    fi
}

show_progress() {
    local step=$1
    local msg=$2
    local percent=$(( step * 100 / TOTAL_STEPS ))
    echo "Progress: ${percent}% - ${msg}"
}

create_or_replace_lock() {
    echo "$$" > "$LOCK_FILE"
}

check_running_instance_and_lock() {
    if [ -f "$LOCK_FILE" ]; then
        OLD_PID=$(cat "$LOCK_FILE" 2>/dev/null)

        if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
            echo "An update is already in progress (PID: $OLD_PID). Please wait until it finishes."
            exit 1
        else
            echo "Stale lock file found. Removing it now."
            rm -f "$LOCK_FILE"
        fi
    fi

    create_or_replace_lock
}

# ---------------------------------------------------------------------------
# 【已注释】真实升级第 1 步：停服务、杀进程
# ---------------------------------------------------------------------------
kill_old_processes() {
    echo "[DRY-RUN] 跳过 kill_old_processes()：不再执行 systemctl stop ntmega / kill Core 等"
    # echo "Stopping ntmega service..."
    # sudo systemctl stop ntmega
    # for PROC in lbGcodeFifo Core Device webCamera; do
    #     PID=$(pidof $PROC)
    #     if [ ! -z "$PID" ]; then
    #         echo "Killing process: $PROC (PID: $PID)"
    #         sudo kill -9 $PID
    #     fi
    # done
}

measure_url_time_retry() {
    local url="$1"
    local retry=3
    local best_time=""
    local attempt_time=""

    for ((i=1; i<=retry; i++)); do
        if [ "$i" -eq 1 ]; then
            connect_timeout=3
            max_time=7
        elif [ "$i" -eq 2 ]; then
            connect_timeout=5
            max_time=10
        else
            connect_timeout=6
            max_time=12
        fi

        attempt_time=$(curl -L -r 0-1023 -o /dev/null \
            --connect-timeout "$connect_timeout" \
            --max-time "$max_time" \
            --silent --show-error --fail -w "%{time_total}" "$url" 2>/dev/null)

        if [ -n "$attempt_time" ]; then
            if [ -z "$best_time" ] || awk "BEGIN {exit !($attempt_time < $best_time)}"; then
                best_time="$attempt_time"
            fi
        fi

        sleep 1
    done

    echo "$best_time"
}

compare_download_speed() {
    local best_url=""
    local best_time=""
    local current_time=""
    local url=""

    for url in "$DOWNLOAD_URL" "$DOWNLOAD_URL2"; do
        echo "Checking URL: $url"
        current_time=$(measure_url_time_retry "$url")

        if [ -n "$current_time" ]; then
            echo "URL is downloadable, best time = ${current_time}s"
            if [ -z "$best_time" ] || awk "BEGIN {exit !($current_time < $best_time)}"; then
                best_time="$current_time"
                best_url="$url"
            fi
        else
            echo "URL is NOT downloadable"
        fi
    done

    if [ -n "$best_url" ]; then
        SELECTED_URL="$best_url"
        echo "Selected fastest URL: $SELECTED_URL (time=${best_time}s)"
        return 0
    fi

    echo "Progress: -2 - All download sources are invalid after retries."
    cleanup_and_exit 1
}

# ---------------------------------------------------------------------------
# 【已注释】真实升级主体：备份 Core -> 覆盖 /home/cat/pub -> chmod -> ./Core -v
# 现在只做载荷体检，不动设备。
# ---------------------------------------------------------------------------
run_soc_update() {
    if [ -z "${PAYLOAD_ROOT:-}" ] || [ ! -d "$PAYLOAD_ROOT" ]; then
        echo "Progress: -2 - Payload root not found. (PAYLOAD_ROOT=$PAYLOAD_ROOT)"
        return 1
    fi

    echo "================= DRY-RUN 载荷体检 ================="
    echo "payload root : $PAYLOAD_ROOT"
    echo "payload files:"
    find "$PAYLOAD_ROOT" -maxdepth 2 -type f -printf '   %-40p %8s B\n' 2>/dev/null || \
        ls -l "$PAYLOAD_ROOT"
    echo "---------------------------------------------------"
    echo "目标目录 $TARGET_DIR 现状（不会改动）:"
    if [ -f "$TARGET_DIR/Core" ]; then
        echo "   Core 存在  md5=$(md5sum "$TARGET_DIR/Core" 2>/dev/null | awk '{print $1}')"
    else
        echo "   Core 不存在"
    fi
    echo "---------------------------------------------------"
    echo "真实升级时本应执行、现已被注释的动作:"
    echo "   [1] kill_old_processes        (systemctl stop ntmega; kill lbGcodeFifo/Core/Device/webCamera)"
    echo "   [2] mv $TARGET_DIR/Core -> Core.bak"
    echo "   [3] sync_copy \$PAYLOAD_ROOT -> $TARGET_DIR   (覆盖 Core 与全部运行时文件)"
    echo "   [4] chmod +x $TARGET_DIR/Core"
    echo "   [5] ./Core -v"
    echo "   [6] reboot"
    echo "==================================================="

    # ---- 以下为原始真实升级逻辑，全部注释保留 ----
    # local STAGE_DIR="$TMP_DIR/stage"
    # rm -rf "$STAGE_DIR"
    # mkdir -p "$STAGE_DIR"
    #
    # sync_copy "$PAYLOAD_ROOT" "$STAGE_DIR"
    #
    # if [ -f "$STAGE_DIR/newCore" ]; then
    #     mv -f "$STAGE_DIR/newCore" "$STAGE_DIR/Core"
    # fi
    #
    # if [ ! -f "$STAGE_DIR/Core" ]; then
    #     echo "Progress: -2 - Neither newCore nor Core found in payload."
    #     return 1
    # fi
    #
    # kill_old_processes
    #
    # if [ -f "$TARGET_DIR/Core" ]; then
    #     sudo mv -f "$TARGET_DIR/Core" "$TARGET_DIR/Core.bak"
    # fi
    #
    # sync_copy "$STAGE_DIR" "$TARGET_DIR"
    #
    # sudo chmod +x "$TARGET_DIR/Core"
    #
    # ( cd "$TARGET_DIR" && \
    #   env LD_LIBRARY_PATH=$TARGET_DIR:$LD_LIBRARY_PATH \
    #       QT_QPA_PLATFORM_PLUGIN_PATH=$TARGET_DIR/plugins \
    #       QT_DEBUG_PLUGINS=0 \
    #       ./Core -v ) || true

    return 0
}

run_mcu_update() {
    if [ -z "${PAYLOAD_ROOT:-}" ] || [ ! -d "$PAYLOAD_ROOT" ]; then
        echo "Progress: -2 - Payload root not found for MCU update."
        return 1
    fi
    [ -f "$PAYLOAD_ROOT/deploy_mcu.sh" ] || {
        echo "Progress: -2 - MCU payload missing deploy_mcu.sh"
        return 1
    }
    echo "================= MCU OTA ($VERSION) ================="
    find "$PAYLOAD_ROOT" -maxdepth 1 -type f -printf '   %-40p %8s B\n' 2>/dev/null
    echo "-------------------------------------------------------"
    echo "Progress: 95% - Running deploy_mcu.sh (A/B slot OTA)..."
    # 后台执行，stdout 持续输出进度；失败返回非 0
    sudo -n sh "$PAYLOAD_ROOT/deploy_mcu.sh" "$PAYLOAD_ROOT" 2>&1
    RC=$?
    if [ "$RC" -eq 0 ]; then
        echo "Progress: 100% - MCU OTA v$VERSION OK"
        return 0
    fi
    echo "Progress: -2 - MCU OTA failed rc=$RC"
    return 1
}

cleanup_and_exit() {
    local code=$1
    local reboot_flag=$2
    local children
    children=$(pgrep -P $$)
    for child in $children; do
        echo "Killing child PID $child"
        kill -9 $child 2>/dev/null
    done
    rm -f "$LOCK_FILE"
    # -----------------------------------------------------------------------
    # 重启系统（成功/失败都重启，覆盖所有 cleanup_and_exit 出口）
    #   目的：部分镜像升级后 Core/Device 无法拉起，靠整机重启恢复。
    # ⚠️ 2026-12-16 实测：reboot -f 在本机触发内核 Oops
    #    (sys_reboot+0x194, Oops: 96000047)，概率性重启失败、uptime 不归零。
    #    改回普通 reboot 走完整 shutdown，稳定可靠。
    # -----------------------------------------------------------------------
    if [ "${MCU_MODE:-0}" -eq 1 ]; then
        echo "[runUpdate] cleanup code=$code，重启系统 (reboot)..."
        sudo -n reboot
    fi
    if [ "$code" -eq 0 ] && [ "$reboot_flag" = "reboot" ]; then
        echo "[DRY-RUN] 本应 reboot，已由强制重启处理"
        exit 0
    else
        exit "$code"
    fi
}

# Step 0 - 启动锁机制
check_running_instance_and_lock

# Step 1 - 获取并比较当前版本
show_progress 1 "Getting current device version"
CURRENT_VER=$(curl -s "$DISCOVER_URL" | grep -oP '"binver"\s*:\s*"\K[^"]+')
if [ "$MCU_MODE" -eq 1 ]; then
    echo "[runUpdate] MCU 模式：跳过 SOC binver 比较（当前 binver=${CURRENT_VER:-<none>}，目标 MCU v$VERSION）"
elif [ -n "$CURRENT_VER" ]; then
    echo "Current version: $CURRENT_VER, Target version: $VERSION"

    compare_versions() {
        IFS='.' read -ra v1 <<< "$1"
        IFS='.' read -ra v2 <<< "$2"
        local len=${#v1[@]}
        [ ${#v2[@]} -gt $len ] && len=${#v2[@]}
        for ((i=0; i<len; i++)); do
            local a=${v1[i]:-0}
            local b=${v2[i]:-0}
            if ((10#$a < 10#$b)); then return 0; elif ((10#$a > 10#$b)); then return 1; fi
        done
        return 1
    }

    compare_versions "$CURRENT_VER" "$VERSION"
    if [ $? -ne 0 ]; then
        echo "Current version is equal to or higher than target, no update needed."
        cleanup_and_exit 0
    else
        echo "Current version is lower than target, proceeding with update..."
    fi
else
    echo "Failed to retrieve current version, proceeding with update..."
fi

# Step 2 - 准备临时目录
show_progress 2 "Preparing temporary directory $TMP_DIR..."
sudo rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

# Step 3 - 选择下载源
if [ "$DEV_MODE" -eq 1 ]; then
    echo "Dev mode enabled: using DOWNLOAD_URL3 (jsDelivr) for download."
    SELECTED_URL="$DOWNLOAD_URL3"
else
    compare_download_speed
fi

# Step 4 - 下载 ZIP 包（28%~79%）
DOWNLOAD_START_PERCENT=28
DOWNLOAD_END_PERCENT=79
MAX_WAIT=60

echo "Progress: ${DOWNLOAD_START_PERCENT}% - Starting download for firmware version $VERSION from $SELECTED_URL..."
sudo wget -L --no-check-certificate --progress=dot:giga --timeout=1800 --connect-timeout=120 --tries=5 -O "$ZIP_PATH" "$SELECTED_URL" > "$TMP_DIR/wget.log" 2>&1 &
WGET_PID=$!

i=0
while kill -0 $WGET_PID 2>/dev/null; do
    CURRENT_PERCENT=$(( DOWNLOAD_START_PERCENT + i * (DOWNLOAD_END_PERCENT - DOWNLOAD_START_PERCENT) / MAX_WAIT ))
    [ "$CURRENT_PERCENT" -gt "$DOWNLOAD_END_PERCENT" ] && CURRENT_PERCENT=$DOWNLOAD_END_PERCENT
    echo "Progress: ${CURRENT_PERCENT}% - Downloading firmware..."
    sleep 1
    ((i++))
done

wait $WGET_PID
if [ $? -ne 0 ]; then
    echo "Progress: -2 - Download failed or timed out. Check $TMP_DIR/wget.log for details."
    cleanup_and_exit 1
fi

ZIP_SIZE=$(stat -c %s "$ZIP_PATH" 2>/dev/null || echo 0)
echo "Progress: ${DOWNLOAD_END_PERCENT}% - Download completed. (${ZIP_SIZE} bytes)"

# Step 4.5 - 校验 sha256（仓库每个包都带 .sha256）
echo "Verifying sha256 against $SELECTED_URL.sha256 ..."
EXPECT_SHA=$(curl -sL --max-time 30 "$SELECTED_URL.sha256" | awk '{print $1}' | tr -d '\r\n')
ACTUAL_SHA=$(sha256sum "$ZIP_PATH" | awk '{print $1}')
echo "   expect: ${EXPECT_SHA:-<none>}"
echo "   actual: $ACTUAL_SHA"
if [ -z "$EXPECT_SHA" ]; then
    echo "WARNING: .sha256 not available on server, skip integrity check."
elif [ "$EXPECT_SHA" != "$ACTUAL_SHA" ]; then
    echo "Progress: -2 - sha256 mismatch, abort."
    cleanup_and_exit 1
else
    echo "sha256 OK."
fi

# Step 5 - 解压 ZIP（80%~89%）
EXTRACT_START_PERCENT=80
EXTRACT_END_PERCENT=89
EXTRACT_DURATION=5
UNZIP_DIR="$TMP_DIR/unzip"

echo "Progress: ${EXTRACT_START_PERCENT}% - Extracting files to temporary directory"
rm -rf "$UNZIP_DIR"
mkdir -p "$UNZIP_DIR"

unzip -o "$ZIP_PATH" -d "$UNZIP_DIR" > "$TMP_DIR/unzip.log" 2>&1 &
UNZIP_PID=$!

i=0
while kill -0 "$UNZIP_PID" 2>/dev/null; do
    CURRENT_PERCENT=$(( EXTRACT_START_PERCENT + i * (EXTRACT_END_PERCENT - EXTRACT_START_PERCENT) / EXTRACT_DURATION ))
    [ "$CURRENT_PERCENT" -gt "$EXTRACT_END_PERCENT" ] && CURRENT_PERCENT=$EXTRACT_END_PERCENT
    echo "Progress: ${CURRENT_PERCENT}% - Extracting..."
    sleep 1
    ((i++))
done

wait "$UNZIP_PID" || { echo "Progress: -2 - Extraction failed, exiting update"; cleanup_and_exit 1; }

# 自动识别载荷根目录
if [ "$(find "$UNZIP_DIR" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 1 ] && \
   [ "$(find "$UNZIP_DIR" -mindepth 1 -maxdepth 1 | wc -l)" -eq 1 ]; then
    PAYLOAD_ROOT="$(find "$UNZIP_DIR" -mindepth 1 -maxdepth 1 -type d)"
else
    PAYLOAD_ROOT="$UNZIP_DIR"
fi

echo "Progress: ${EXTRACT_END_PERCENT}% - Extraction complete (payload root: $PAYLOAD_ROOT)."

# Step 6 & Step 7 - 预留更新进度（90%~99%）
UPDATE_START_PERCENT=90
UPDATE_END_PERCENT=99
UPDATE_DURATION=3

if [ "$MCU_MODE" -eq 1 ]; then
    echo "Progress: ${UPDATE_START_PERCENT}% - Preparing MCU OTA v$VERSION..."
    run_mcu_update
    RC=$?
else
    echo "Progress: ${UPDATE_START_PERCENT}% - Preparing to apply update (DRY-RUN)..."
    i=0
    while [ $i -le $UPDATE_DURATION ]; do
        CURRENT_PERCENT=$(( UPDATE_START_PERCENT + i * (UPDATE_END_PERCENT - UPDATE_START_PERCENT) / UPDATE_DURATION ))
        [ "$CURRENT_PERCENT" -gt "$UPDATE_END_PERCENT" ] && CURRENT_PERCENT=$UPDATE_END_PERCENT
        echo "Progress: ${CURRENT_PERCENT}% - DRY-RUN, nothing will be written to $TARGET_DIR..."
        sleep 1
        ((i++))
    done
    echo "[runUpdate] DRY-RUN start: only inspect payload, real update is commented out."
    case "$CHOICE" in
        0|1|2|3) run_soc_update ;;
        *) echo "Unknown choice: $CHOICE, default to SOC update"; run_soc_update ;;
    esac
    RC=$?
fi

if [ "$RC" -ne 0 ]; then
    echo "Progress: -2 - Update procedure failed, exiting."
    cleanup_and_exit 1
fi

if [ "$MCU_MODE" -eq 1 ]; then
    echo "Progress: 100% - MCU OTA v$VERSION finished."
else
    echo "Progress: 100% - DRY-RUN finished. Device left untouched (no Core replacement, no reboot)."
fi

# ---------------------------------------------------------------------------
# 【已注释】真实升级收尾：修权限 + 重启
# ---------------------------------------------------------------------------
# if [ -d "$TARGET_DIR" ]; then
#     echo "Fixing owner and permissions under $TARGET_DIR ..."
#     sudo chown -R cat:cat "$TARGET_DIR" || true
#     sudo chmod +x "$TARGET_DIR"/* 2>/dev/null || true
# fi
#
# cleanup_and_exit 0 reboot

cleanup_and_exit 0 noreboot
