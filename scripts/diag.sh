#!/bin/bash
# ============================================================
# PandoraGuard - Diagnostic Script
# Detects which tools & launch methods work on this device.
# Run this ONCE before setting up the main guard.
#
# Usage:
#   bash diag.sh
#
# Output:
#   /sdcard/pandoraguard/diag_report.txt
# ============================================================

PKG="com.roblox.clientv"
ACTIVITY="com.roblox.client.ActivityNativeMain"
REPORT_DIR="/sdcard/pandoraguard"
REPORT="$REPORT_DIR/diag_report.txt"

mkdir -p "$REPORT_DIR"
> "$REPORT"

log() {
    local msg="[$(date '+%H:%M:%S')] $1"
    echo "$msg"
    echo "$msg" >> "$REPORT"
}

sep() {
    log "------------------------------------"
}

log "============================================"
log " PandoraGuard Diagnostic"
log " Device: $(getprop ro.product.model 2>/dev/null || echo unknown)"
log " Android: $(getprop ro.build.version.release 2>/dev/null || echo unknown)"
log "============================================"

# ============================================================
# 1. ROOT CHECK
# ============================================================
sep
log "[ ROOT ]"
ROOT_OK=false
ROOT_OUT=$(su -c "echo ROOT_OK" 2>&1)
if echo "$ROOT_OUT" | grep -q "ROOT_OK"; then
    log "Root access: YES"
    ROOT_OK=true
else
    log "Root access: NO — many features will not work"
fi

# ============================================================
# 2. TOOL AVAILABILITY
# ============================================================
sep
log "[ TOOLS ]"

check_tool() {
    local name=$1
    if su -c "command -v $name" &>/dev/null 2>&1; then
        log "$name: found (PATH)"
        return 0
    elif [ -f "/system/bin/$name" ]; then
        log "$name: found (/system/bin/)"
        return 0
    else
        log "$name: NOT found"
        return 1
    fi
}

HAS_DUMPSYS=false
HAS_AM=false
HAS_SETTINGS=false
HAS_PIDOF=false
HAS_WM=false

check_tool dumpsys && HAS_DUMPSYS=true
check_tool am      && HAS_AM=true
check_tool settings && HAS_SETTINGS=true
check_tool pidof   && HAS_PIDOF=true
check_tool wm      && HAS_WM=true

# ============================================================
# 3. PACKAGE CONFIRMATION
# ============================================================
sep
log "[ PACKAGE ]"
PKG_PATH=$(su -c "pm path $PKG" 2>/dev/null)
if [ -n "$PKG_PATH" ]; then
    log "Package found: $PKG_PATH"
else
    log "Package NOT found: $PKG"
    log "ERROR: Wrong package name. Check your Roblox/Delta app."
fi

# ============================================================
# 4. PROCESS STATE DETECTION
# ============================================================
sep
log "[ PROCESS DETECTION ]"

detect_pid() {
    local pid=""

    # Method A: pidof
    pid=$(su -c "pidof $PKG" 2>/dev/null | tr -d '[:space:]')
    if [ -n "$pid" ]; then
        log "pidof: works (PID=$pid)"
        echo "$pid"
        return
    fi

    # Method B: pgrep
    pid=$(su -c "pgrep -f $PKG" 2>/dev/null | head -1 | tr -d '[:space:]')
    if [ -n "$pid" ]; then
        log "pgrep: works (PID=$pid)"
        echo "$pid"
        return
    fi

    # Method C: ps grep
    pid=$(su -c "ps -A" 2>/dev/null | grep "$PKG" | awk '{print $1}' | head -1)
    if [ -n "$pid" ]; then
        log "ps -A: works (PID=$pid)"
        echo "$pid"
        return
    fi

    log "All PID methods: FAILED"
}

CURRENT_PID=$(detect_pid)
if [ -n "$CURRENT_PID" ]; then
    log "Roblox is currently RUNNING (PID: $CURRENT_PID)"
else
    log "Roblox is currently NOT running"
fi

# ============================================================
# 5. FOREGROUND DETECTION
# ============================================================
sep
log "[ FOREGROUND DETECTION ]"

FG_METHOD="none"

# Method A: dumpsys window mCurrentFocus
FG_A=$(su -c "/system/bin/dumpsys window 2>/dev/null | grep mCurrentFocus" 2>/dev/null)
if echo "$FG_A" | grep -q "$PKG"; then
    log "Method A (dumpsys mCurrentFocus): works — Roblox IS foreground"
    FG_METHOD="dumpsys_focus"
elif [ -n "$FG_A" ]; then
    log "Method A (dumpsys mCurrentFocus): works — Roblox NOT foreground"
    log "  Current focus: $FG_A"
    FG_METHOD="dumpsys_focus"
else
    log "Method A (dumpsys mCurrentFocus): empty/failed"
fi

# Method B: dumpsys activity top
FG_B=$(su -c "/system/bin/dumpsys activity top 2>/dev/null | grep -m1 'ACTIVITY'" 2>/dev/null)
if [ -n "$FG_B" ]; then
    log "Method B (dumpsys activity top): works"
    log "  Top activity: $FG_B"
    [ "$FG_METHOD" = "none" ] && FG_METHOD="dumpsys_top"
else
    log "Method B (dumpsys activity top): empty/failed"
fi

# Method C: am stack list
FG_C=$(su -c "am stack list 2>/dev/null" 2>/dev/null)
if [ -n "$FG_C" ]; then
    log "Method C (am stack list): works"
    [ "$FG_METHOD" = "none" ] && FG_METHOD="am_stack"
else
    log "Method C (am stack list): empty/failed"
fi

log "Best foreground detection method: $FG_METHOD"

# ============================================================
# 6. FREEFORM SUPPORT
# ============================================================
sep
log "[ FREEFORM SUPPORT ]"

FREEFORM_VAL=$(su -c "settings get global enable_freeform_support" 2>/dev/null)
log "enable_freeform_support = '${FREEFORM_VAL:-not readable}'"

if [ "$FREEFORM_VAL" != "1" ]; then
    log "Trying to enable freeform support..."
    su -c "settings put global enable_freeform_support 1" 2>/dev/null
    FREEFORM_VAL2=$(su -c "settings get global enable_freeform_support" 2>/dev/null)
    log "After write: enable_freeform_support = '${FREEFORM_VAL2}'"
fi

# ============================================================
# 7. LAUNCH METHOD TESTS
# ============================================================
sep
log "[ LAUNCH METHOD TESTS ]"
log "WARNING: This will force-stop and relaunch Roblox multiple times."
log "Make sure Roblox is NOT in a critical moment."

if [ -n "$CURRENT_PID" ]; then
    log "Force-stopping Roblox before tests..."
    su -c "am force-stop $PKG"
    sleep 3
fi

test_launch() {
    local method_name=$1
    local cmd=$2

    log ""
    log "Testing: $method_name"
    log "Command: $cmd"

    su -c "$cmd" 2>&1 | tee -a "$REPORT"
    sleep 6

    local pid=$(su -c "pidof $PKG" 2>/dev/null | tr -d '[:space:]')
    if [ -n "$pid" ]; then
        log "Result: ALIVE (PID=$pid) — method WORKS"
        echo "WORKS"
    else
        log "Result: Process died — method FAILED"
        echo "FAILED"
    fi

    su -c "am force-stop $PKG" 2>/dev/null
    sleep 3
}

# Test 1: Plain launch
R1=$(test_launch \
    "Plain launch" \
    "am start -n $PKG/$ACTIVITY")

# Test 2: Freeform (windowingMode 5)
R2=$(test_launch \
    "Freeform windowingMode 5" \
    "am start --windowingMode 5 -n $PKG/$ACTIVITY")

# Test 3: Fullscreen (windowingMode 1)
R3=$(test_launch \
    "Fullscreen windowingMode 1" \
    "am start --windowingMode 1 -n $PKG/$ACTIVITY")

# Test 4: Deep link via VIEW intent
R4=$(test_launch \
    "Deep link VIEW intent" \
    "am start -a android.intent.action.VIEW -d 'roblox://placeId=0' -n $PKG/$ACTIVITY")

# ============================================================
# 8. SUMMARY
# ============================================================
sep
log "[ SUMMARY ]"
log "Root: $ROOT_OK"
log "Foreground detection method: $FG_METHOD"
log ""
log "Launch results:"
log "  Plain launch       : $R1"
log "  Freeform (mode 5)  : $R2"
log "  Fullscreen (mode 1): $R3"
log "  Deep link VIEW     : $R4"
log ""

# Recommend best launch method
BEST_LAUNCH="none"
if [ "$R1" = "WORKS" ]; then BEST_LAUNCH="plain"; fi
if [ "$R3" = "WORKS" ]; then BEST_LAUNCH="fullscreen"; fi
if [ "$R2" = "WORKS" ]; then BEST_LAUNCH="freeform"; fi

log "Recommended launch method: $BEST_LAUNCH"
log ""
log "Full report saved to: $REPORT"
log "============================================"
log " Share this file with the developer."
log "============================================"
