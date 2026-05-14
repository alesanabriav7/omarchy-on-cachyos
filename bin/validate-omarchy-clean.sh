#!/bin/bash
set -e

FAILED=0

check_ok() {
  echo "[OK] $1"
}

check_fail() {
  echo "[FAIL] $1"
  FAILED=1
}

DISPLAY_MANAGER=$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)
if [[ "$DISPLAY_MANAGER" == "/usr/lib/systemd/system/sddm.service" ]]; then
  check_ok "display-manager.service points to sddm.service"
else
  check_fail "display-manager.service points to '${DISPLAY_MANAGER:-nothing}', not sddm.service"
fi

if systemctl is-enabled sddm.service &>/dev/null; then
  check_ok "sddm.service is enabled"
else
  check_fail "sddm.service is not enabled"
fi

if systemctl is-enabled plasmalogin.service &>/dev/null; then
  check_fail "plasmalogin.service is still enabled"
else
  check_ok "plasmalogin.service is not enabled"
fi

if [[ -f /usr/share/wayland-sessions/omarchy.desktop ]]; then
  check_ok "Omarchy Wayland session exists"
  if grep -q '^Exec=uwsm start .*Hyprland' /usr/share/wayland-sessions/omarchy.desktop; then
    check_ok "Omarchy session launches Hyprland through UWSM"
  else
    check_fail "Omarchy session does not launch Hyprland through UWSM"
  fi
else
  check_fail "Omarchy Wayland session is missing"
fi

if [[ -f /usr/share/wayland-sessions/plasma.desktop || -f /usr/share/xsessions/plasma.desktop ]]; then
  check_fail "Plasma session launcher is still present"
else
  check_ok "Plasma session launcher is absent"
fi

for command_name in Hyprland uwsm sddm; do
  if command -v "$command_name" &>/dev/null; then
    check_ok "$command_name command exists"
  else
    check_fail "$command_name command is missing"
  fi
done

for package_name in hyprland uwsm sddm xdg-desktop-portal-hyprland; do
  if pacman -Q "$package_name" &>/dev/null; then
    check_ok "$package_name package is installed"
  else
    check_fail "$package_name package is missing"
  fi
done

REMAINING_PLASMA_CORE=$(pacman -Qq 2>/dev/null | grep -E '^(plasma-login-manager|plasma-desktop|plasma-workspace|kwin|xdg-desktop-portal-kde)$' || true)
if [[ -n "$REMAINING_PLASMA_CORE" ]]; then
  check_fail "Core Plasma packages are still installed: $(echo "$REMAINING_PLASMA_CORE" | tr '\n' ' ')"
else
  check_ok "Core Plasma packages are absent"
fi

if [[ "$FAILED" -ne 0 ]]; then
  echo "[FAIL] Omarchy is not the only clean graphical environment yet."
  exit 1
fi

echo "[OK] Omarchy-only graphical state verified."
