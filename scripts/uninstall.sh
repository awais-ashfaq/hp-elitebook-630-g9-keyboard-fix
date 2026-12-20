#!/usr/bin/env bash
set -euo pipefail
export PATH="${PATH}:/usr/sbin:/sbin"

# Uninstall HP EliteBook 630 G9 keyboard fix (restores default snd_ctl_led / HDA LED behavior).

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

removed_any=0

if [[ -f "${MODPROBE_DEST}" ]]; then
    echo "==> Removing ${MODPROBE_DEST}..."
    $SUDO rm -f "${MODPROBE_DEST}"
    removed_any=1
else
    echo "==> ${MODPROBE_DEST} not present (skipping)"
fi

if [[ -f "${UDEV_DEST}" ]]; then
    echo "==> Removing ${UDEV_DEST}..."
    $SUDO rm -f "${UDEV_DEST}"
    removed_any=1
else
    echo "==> ${UDEV_DEST} not present (skipping)"
fi

echo "==> Reloading udev rules..."
if command -v udevadm >/dev/null 2>&1; then
    $SUDO udevadm control --reload-rules
fi

echo ""
echo "==> Verification status:"
if [[ ! -f "${MODPROBE_DEST}" ]]; then
    echo "  [OK] ${MODPROBE_DEST} removed"
else
    echo "  [FAIL] ${MODPROBE_DEST} still exists"
fi

if [[ ! -f "${UDEV_DEST}" ]]; then
    echo "  [OK] ${UDEV_DEST} removed"
else
    echo "  [FAIL] ${UDEV_DEST} still exists"
fi

echo ""
if [[ "${removed_any}" -eq 1 ]]; then
    echo "Done. Reboot (or run 'sudo modprobe snd_ctl_led') to restore default HDA LED behavior."
else
    echo "Nothing to remove; system was already clean."
fi
