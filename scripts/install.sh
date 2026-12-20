#!/usr/bin/env bash
set -euo pipefail
export PATH="${PATH}:/usr/sbin:/sbin"

# Install persistent fix for HP EliteBook 630 G9 keyboard quirk (p -> q, 0 -> 1)
# caused by snd_ctl_led driving Realtek ALC236 GPIO mute/micmute LEDs.

MODPROBE_DEST="/etc/modprobe.d/disable-snd-ctl-led.conf"
UDEV_DEST="/etc/udev/rules.d/99-disable-hda-kbd-leds.rules"

SUDO=""
if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    if ! command -v sudo >/dev/null 2>&1; then
        echo "Error: root privileges are required and 'sudo' was not found." >&2
        exit 1
    fi
    SUDO="sudo"
fi

SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
CONFIG_DIR="${SCRIPT_DIR:+${SCRIPT_DIR}/../config}"

echo "==> Installing modprobe rule to ${MODPROBE_DEST}..."
$SUDO install -d -m 755 /etc/modprobe.d
if [[ -n "${CONFIG_DIR}" && -f "${CONFIG_DIR}/disable-snd-ctl-led.conf" ]]; then
    $SUDO install -m 644 "${CONFIG_DIR}/disable-snd-ctl-led.conf" "${MODPROBE_DEST}"
else
    $SUDO tee "${MODPROBE_DEST}" >/dev/null <<'EOF'
# Disable snd_ctl_led on HP EliteBook 630 G9
# Prevents ALSA from energizing Realtek ALC236 GPIO mute/micmute keyboard LEDs
# (IO[0]/IO[1]), which electrically couple into the keyboard matrix scan and
# corrupt 'p' -> 'q' and '0' -> '1'.
blacklist snd_ctl_led
install snd_ctl_led /bin/true
EOF
    $SUDO chmod 644 "${MODPROBE_DEST}"
fi

echo "==> Installing udev rule to ${UDEV_DEST}..."
$SUDO install -d -m 755 /etc/udev/rules.d
if [[ -n "${CONFIG_DIR}" && -f "${CONFIG_DIR}/99-disable-hda-kbd-leds.rules" ]]; then
    $SUDO install -m 644 "${CONFIG_DIR}/99-disable-hda-kbd-leds.rules" "${UDEV_DEST}"
else
    $SUDO tee "${UDEV_DEST}" >/dev/null <<'EOF'
# Force Realtek ALC236 HDA mute/micmute keyboard LEDs off on HP EliteBook 630 G9
# Prevents electrical coupling from the LED line into the keyboard flex/EC matrix.
ACTION=="add|change", SUBSYSTEM=="leds", KERNEL=="hda::mute", ATTR{trigger}="none", ATTR{brightness}="0"
ACTION=="add|change", SUBSYSTEM=="leds", KERNEL=="hda::micmute", ATTR{trigger}="none", ATTR{brightness}="0"
EOF
    $SUDO chmod 644 "${UDEV_DEST}"
fi

echo "==> Reloading udev rules..."
if command -v udevadm >/dev/null 2>&1; then
    $SUDO udevadm control --reload-rules
else
    echo "Warning: 'udevadm' not found; udev rules will take effect on next boot." >&2
fi

echo "==> Unloading snd_ctl_led (if currently loaded)..."
if grep -q '^snd_ctl_led ' /proc/modules 2>/dev/null; then
    if ! $SUDO modprobe -r snd_ctl_led 2>/dev/null && ! $SUDO rmmod snd_ctl_led 2>/dev/null; then
        echo "Warning: could not unload snd_ctl_led live; reboot to apply modprobe blacklist." >&2
    fi
fi

echo "==> Forcing HDA mute/micmute keyboard LEDs off..."
for led in /sys/class/leds/hda::mute /sys/class/leds/hda::micmute; do
    if [[ -d "${led}" ]]; then
        [[ -f "${led}/trigger" ]] && echo none | $SUDO tee "${led}/trigger" >/dev/null 2>&1 || true
        [[ -f "${led}/brightness" ]] && echo 0 | $SUDO tee "${led}/brightness" >/dev/null 2>&1 || true
    fi
done

echo ""
echo "==> Verification status:"
if [[ -f "${MODPROBE_DEST}" ]]; then
    echo "  [OK] ${MODPROBE_DEST} installed"
else
    echo "  [FAIL] ${MODPROBE_DEST} missing"
fi

if [[ -f "${UDEV_DEST}" ]]; then
    echo "  [OK] ${UDEV_DEST} installed"
else
    echo "  [FAIL] ${UDEV_DEST} missing"
fi

if grep -q '^snd_ctl_led ' /proc/modules 2>/dev/null; then
    echo "  [WARN] snd_ctl_led is still loaded (reboot required)"
else
    echo "  [OK] snd_ctl_led is not loaded"
fi

found_led=0
for led in /sys/class/leds/hda::mute /sys/class/leds/hda::micmute; do
    if [[ -d "${led}" ]]; then
        found_led=1
        brightness="$(cat "${led}/brightness" 2>/dev/null || echo unknown)"
        trigger="$(grep -o '\[[^]]*\]' "${led}/trigger" 2>/dev/null || echo unknown)"
        if [[ "${brightness}" == "0" ]]; then
            echo "  [OK] $(basename "${led}"): brightness=${brightness}, trigger=${trigger}"
        else
            echo "  [WARN] $(basename "${led}"): brightness=${brightness}, trigger=${trigger}"
        fi
    fi
done
if [[ "${found_led}" -eq 0 ]]; then
    echo "  [INFO] No /sys/class/leds/hda::*mute devices currently present"
fi

echo ""
echo "Done. Test typing 'p' and '0' now (no reboot needed if snd_ctl_led unloaded cleanly)."
echo "Note: If the physical F8 yellow LED remains lit while brightness=0, that is a harmless"
echo "hardware standby latch and will not affect keyboard input once snd_ctl_led is disabled."
