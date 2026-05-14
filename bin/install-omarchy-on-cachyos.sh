#!/bin/bash

# Check if git is installed
if ! command -v git &> /dev/null; then
    echo "Error: git is not installed. Please install git before running this script."
    exit 1
fi

# Clone omarchyy from repo
echo "Clone Omarchy from repo..."
if ! git clone https://www.github.com/basecamp/omarchy ../omarchy; then
    echo "Error: Failed to clone Omarchy repo."
fi

echo "Successfully extracted omarchy archive."

# Check if yay is installed
if ! command -v yay &> /dev/null; then
    echo "yay is not installed. Installing yay..."

    # Install dependencies for building yay
    sudo pacman -S --needed --noconfirm git base-devel

    # Clone and build yay
    git clone https://aur.archlinux.org/yay.git /tmp/yay
    cd /tmp/yay
    makepkg -si --noconfirm
    cd -

    # Clean up
    rm -rf /tmp/yay

    if ! command -v yay &> /dev/null; then
        echo "Error: Failed to install yay."
        exit 1
    fi

    echo "yay has been successfully installed."
else
    echo "yay is already installed."
fi

# Receive the Omarchy signing key
sudo pacman-key --recv-keys F0134EE680CAC571

# Locally sign and trust the key
sudo pacman-key --lsign-key F0134EE680CAC571

# Add omarchy repository to pacman.conf (skip if already present)
if ! grep -q '^\[omarchy\]' /etc/pacman.conf; then
    echo -e "\n[omarchy]\nSigLevel = Optional TrustedOnly\nServer = https://pkgs.omarchy.org/\$arch" | sudo tee -a /etc/pacman.conf > /dev/null
else
    echo "Omarchy repository already present in pacman.conf, skipping."
fi
sudo pacman -Syu

# Back up legacy monolithic SDDM config if present. Omarchy uses snippets in
# /etc/sddm.conf.d, and keeping the old file active can override them.
if [ -f /etc/sddm.conf ]; then
    echo "Backing up /etc/sddm.conf"
    sudo mv /etc/sddm.conf "/etc/sddm.conf.omarchy-backup-$(date +%Y%m%d%H%M%S)"
fi

# Prompt user for username
echo ""
echo "Please enter your username:"
read -r OMARCHY_USER_NAME
export OMARCHY_USER_NAME

# Prompt user for email address
echo ""
echo "Please enter your email address:"
read -r OMARCHY_USER_EMAIL
export OMARCHY_USER_EMAIL

# Make adjustments to Omarchy install scripts to support CachyOS
echo ""
echo "Making adjustments to Omarchy install scripts to support CachyOS..."

# Navigate to Omarchy install scripts
cd ../omarchy

# Remove tldr installation to prevent conflict with tealdeer install.
sed -i '/tldr/d' install/omarchy-base.packages

# Update restart-needed for kernel updates to use cachyos instead of arch
sed -i "s/ | sed 's\/-arch\/\\\.arch\/'//" bin/omarchy-update-restart
sed -i "s/'{print \$2}'/'{print \$2 \"-\" \$1}' | sed 's\/-linux\/\/'/" bin/omarchy-update-restart
sed -i '/linux-cachyos/ ! s/pacman -Q linux/pacman -Q linux-cachyos/' bin/omarchy-update-restart

# Remove pacman.sh from preflight/all.sh to prevent conflict with cachyos packages
sed -i '/run_logged \$OMARCHY_INSTALL\/preflight\/pacman\.sh/d' install/preflight/all.sh

# Replace nvidia.sh with CachyOS NVIDIA open-driver logic
cp ../bin/nvidia.sh install/config/hardware/nvidia.sh
chmod +x install/config/hardware/nvidia.sh

# Let Omarchy prepare SDDM files, but defer switching the display manager until
# the CachyOS login cleanup validates that Omarchy can be selected and launched.
sed -i 's/^sudo systemctl enable sddm.service$/echo "Deferring SDDM enable until CachyOS login validation passes"/' install/login/sddm.sh

cat > install/post-install/cachyos-clean-plasma.sh <<'CLEANPLASMA'
#!/bin/bash
set -e

RECOVERY_SCRIPT=/root/omarchy-cachyos-recover-login.sh
PREVIOUS_DISPLAY_MANAGER=$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)

restore_previous_login() {
  echo "[!] Restoring previous display manager before exiting."
  if [[ "$PREVIOUS_DISPLAY_MANAGER" == *plasmalogin.service && -f /usr/lib/systemd/system/plasmalogin.service ]]; then
    sudo systemctl disable sddm.service 2>/dev/null || true
    sudo systemctl enable plasmalogin.service
  elif [[ -f /usr/lib/systemd/system/sddm.service ]]; then
    sudo systemctl enable sddm.service
  fi
  sudo systemctl daemon-reload
}

fail_before_cleanup() {
  echo "[!] $1"
  restore_previous_login
  echo "[!] Plasma was not removed. Fix the issue above and rerun the installer."
  exit 1
}

echo "[*] Installing recovery helper at $RECOVERY_SCRIPT..."
cat <<'EOF' | sudo tee "$RECOVERY_SCRIPT" >/dev/null
#!/bin/bash
set -e

echo "[*] Re-enabling a known graphical login manager..."
if [[ -f /usr/lib/systemd/system/plasmalogin.service ]]; then
  systemctl disable sddm.service 2>/dev/null || true
  systemctl enable plasmalogin.service
  echo "[*] plasmalogin.service enabled."
elif [[ -f /usr/lib/systemd/system/sddm.service ]]; then
  systemctl enable sddm.service
  echo "[*] sddm.service enabled."
else
  echo "[!] No known display manager service is installed."
  exit 1
fi

systemctl daemon-reload
echo "[*] Reboot when ready."
EOF
sudo chmod +x "$RECOVERY_SCRIPT"

sudo mkdir -p /etc/sddm.conf.d /usr/share/wayland-sessions
if [[ -f /usr/local/share/wayland-sessions/omarchy.desktop ]]; then
  sudo cp /usr/local/share/wayland-sessions/omarchy.desktop /usr/share/wayland-sessions/omarchy.desktop
fi

cat <<EOF | sudo tee /etc/sddm.conf.d/99-omarchy-session.conf >/dev/null
[Autologin]
User=$USER
Session=omarchy

[General]
DisplayServer=wayland

[Theme]
Current=omarchy

[Wayland]
CompositorCommand=start-hyprland -- --config /usr/share/sddm/hyprland.lua
SessionDir=/usr/share/wayland-sessions
EOF

echo "[*] Validating Omarchy before removing Plasma..."
PRECHECK_FAILED=0

for command_name in Hyprland uwsm sddm; do
  if ! command -v "$command_name" &>/dev/null; then
    echo "[!] Missing command: $command_name"
    PRECHECK_FAILED=1
  fi
done

for package_name in hyprland uwsm sddm xdg-desktop-portal-hyprland; do
  if ! pacman -Q "$package_name" &>/dev/null; then
    echo "[!] Missing package: $package_name"
    PRECHECK_FAILED=1
  fi
done

if [[ ! -f /usr/share/wayland-sessions/omarchy.desktop ]]; then
  echo "[!] Missing /usr/share/wayland-sessions/omarchy.desktop"
  PRECHECK_FAILED=1
elif ! grep -q '^Exec=uwsm start .*Hyprland' /usr/share/wayland-sessions/omarchy.desktop; then
  echo "[!] Omarchy session file does not launch Hyprland through UWSM."
  PRECHECK_FAILED=1
fi

if [[ ! -f /usr/share/sddm/hyprland.lua ]]; then
  echo "[!] Missing /usr/share/sddm/hyprland.lua"
  PRECHECK_FAILED=1
fi

if [[ "$PRECHECK_FAILED" -ne 0 ]]; then
  fail_before_cleanup "Omarchy pre-clean validation failed."
fi

echo "[*] Omarchy pre-clean validation passed. Switching display manager to SDDM..."
sudo systemctl disable plasmalogin.service 2>/dev/null || true
sudo rm -f /etc/systemd/system/display-manager.service
sudo systemctl enable sddm.service
sudo systemctl daemon-reload

echo "[*] Removing Plasma/KDE desktop packages..."
PLASMA_PACKAGES=$(
  {
    pacman -Qgq plasma kde-applications kde-system 2>/dev/null || true
    pacman -Qq 2>/dev/null | grep -E '^(plasma-login-manager|cachyos-kde-settings|cachyos-iridescent-kde|cachyos-emerald-kde-theme-git|cachyos-nord-kde-theme-git|xdg-desktop-portal-kde)$' || true
  } | sort -u
)

if [[ -n "$PLASMA_PACKAGES" ]]; then
  sudo pacman -Rns --noconfirm $PLASMA_PACKAGES || {
    echo "[!] Full Plasma removal had dependency conflicts; retrying the core login/session packages."
    CORE_PLASMA_PACKAGES=$(pacman -Qq 2>/dev/null | grep -E '^(plasma-login-manager|plasma-desktop|plasma-workspace|kwin|kscreen|kscreenlocker|kglobalacceld|powerdevil|polkit-kde-agent|xdg-desktop-portal-kde|cachyos-kde-settings|cachyos-iridescent-kde)$' || true)
    if [[ -n "$CORE_PLASMA_PACKAGES" ]]; then
      sudo pacman -Rns --noconfirm $CORE_PLASMA_PACKAGES || true
    fi
  }
fi

echo "[*] Removing stale Plasma session launchers..."
sudo rm -f /usr/share/wayland-sessions/plasma.desktop /usr/share/xsessions/plasma.desktop
sudo systemctl daemon-reload

echo "[*] Verifying Omarchy-only login state..."
FAILED_CLEANUP=0

if systemctl is-enabled plasmalogin.service &>/dev/null; then
  echo "[!] plasmalogin.service is still enabled."
  FAILED_CLEANUP=1
fi

if [[ ! -f /usr/share/wayland-sessions/omarchy.desktop ]]; then
  echo "[!] Omarchy Wayland session is missing from /usr/share/wayland-sessions."
  FAILED_CLEANUP=1
fi

if [[ -f /usr/share/wayland-sessions/plasma.desktop || -f /usr/share/xsessions/plasma.desktop ]]; then
  echo "[!] Plasma session launcher is still present."
  FAILED_CLEANUP=1
fi

REMAINING_PLASMA_CORE=$(pacman -Qq 2>/dev/null | grep -E '^(plasma-login-manager|plasma-desktop|plasma-workspace|kwin|xdg-desktop-portal-kde)$' || true)
if [[ -n "$REMAINING_PLASMA_CORE" ]]; then
  echo "[!] Core Plasma packages are still installed:"
  echo "$REMAINING_PLASMA_CORE"
  FAILED_CLEANUP=1
fi

if ! systemctl is-enabled sddm.service &>/dev/null; then
  echo "[!] sddm.service is not enabled."
  FAILED_CLEANUP=1
fi

if [[ "$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)" != "/usr/lib/systemd/system/sddm.service" ]]; then
  echo "[!] display-manager.service does not point to sddm.service."
  FAILED_CLEANUP=1
fi

if ! pacman -Q xdg-desktop-portal-hyprland &>/dev/null; then
  echo "[!] xdg-desktop-portal-hyprland is missing."
  FAILED_CLEANUP=1
fi

if [[ "$FAILED_CLEANUP" -ne 0 ]]; then
  echo "[!] Omarchy login cleanup did not finish cleanly."
  echo "[!] Recovery helper available: sudo $RECOVERY_SCRIPT"
  exit 1
fi

echo "[*] Omarchy-only login state verified."
CLEANPLASMA
chmod +x install/post-install/cachyos-clean-plasma.sh
grep -q 'cachyos-clean-plasma.sh' install/post-install/all.sh || echo 'run_logged $OMARCHY_INSTALL/post-install/cachyos-clean-plasma.sh' >> install/post-install/all.sh

# Fix omarchy-ai-skill.sh symlink to be idempotent on re-runs
sed -i 's/ln -s/ln -sf/' install/config/omarchy-ai-skill.sh

# Remove plymouth.sh source line from install.sh
sed -i '/run_logged \$OMARCHY_INSTALL\/login\/plymouth\.sh/d' install/login/all.sh

# Remove limine-snapper.sh source line from install.sh
sed -i '/run_logged \$OMARCHY_INSTALL\/login\/limine-snapper\.sh/d' install/login/all.sh

# Remove alt-bootloaders.sh source line from install.sh
sed -i '/run_logged \$OMARCHY_INSTALL\/login\/alt-bootloaders\.sh/d' install/login/all.sh

# Remove pacman.sh from post-install/all.sh to prevent conflict with cachyos packages
sed -i '/run_logged \$OMARCHY_INSTALL\/post-install\/pacman\.sh/d' install/post-install/all.sh

# Disable wpa_supplicant and configure NetworkManager to use iwd backend.
# CachyOS enables wpa_supplicant by default, which conflicts with omarchy's iwd,
# causing WiFi to appear connected but have no IP or connectivity.
cat >> install/config/hardware/network.sh << 'NETEOF'

# Disable wpa_supplicant to prevent conflict with iwd
sudo systemctl disable --now wpa_supplicant.service 2>/dev/null

# Configure NetworkManager to use iwd as its WiFi backend
if ! grep -q "wifi.backend=iwd" /etc/NetworkManager/NetworkManager.conf 2>/dev/null; then
  sudo tee -a /etc/NetworkManager/NetworkManager.conf > /dev/null << EOF

[device]
wifi.backend=iwd
EOF
fi
NETEOF

# Pin walker to the omarchy repo so CachyOS doesn't override it with an
# incompatible version that breaks compatibility with elephant.
sed -i '1a\
# Pin walker to omarchy repo to prevent CachyOS version conflict\
if ! grep -q "^IgnorePkg.*walker" /etc/pacman.conf 2>/dev/null; then\
  if grep -q "^IgnorePkg" /etc/pacman.conf; then\
    sudo sed -i '"'"'s/^IgnorePkg = \\(.*\\)/IgnorePkg = \\1 walker/'"'"' /etc/pacman.conf\
  else\
    sudo sed -i '"'"'/^\\[options\\]/a IgnorePkg = walker'"'"' /etc/pacman.conf\
  fi\
fi\
' install/config/walker-elephant.sh

# Update mise activation to support both bash and fish
sed -i 's/omarchy-cmd-present mise && eval "\$(mise activate bash)"/if [ "\$SHELL" = "\/bin\/bash" ] \&\& command -v mise \&> \/dev\/null; then\n  eval "\$(mise activate bash)"\nelif [ "\$SHELL" = "\/bin\/fish" ] \&\& command -v mise \&> \/dev\/null; then\n  mise activate fish | source\nfi/' config/uwsm/env

# Copy omarchy installation files to ~/.local/share/omarchy
mkdir -p ~/.local/share/omarchy
cp -r . ~/.local/share/omarchy
cd ~/.local/share/omarchy

# Pause and prompt for acknowledgment to begin installation
echo ""
echo "The following adjustments have been completed."
echo " 1. Added Omarchy repo to pacman.conf"
echo " 2. Removed tldr from packages.sh to avoid conflict with tealdeer on CachyOS."
echo " 3. Disabled further Omarchy changes to pacman.conf, preserving CachyOS settings."
echo " 4. Replaced nvidia.sh with NVIDIA open-driver logic for CachyOS."
echo " 5. Forces Omarchy SDDM and removes CachyOS Plasma Login Manager/KDE desktop packages."
echo " 6. Removed limine-snapper.sh from install.sh to avoid conflict with CachyOS boot loader installation."
echo " 7. Removed alt-bootloaders.sh from install.sh to avoid conflict with CachyOS boot loader installation."
echo " 8. Backs up legacy /etc/sddm.conf to avoid conflict with Omarchy UWSM session autologin."
echo " 9. Disabled wpa_supplicant and configured NetworkManager to use iwd backend."
echo "10. Pinned walker to omarchy repo to prevent CachyOS version conflict."
echo ""
echo "IMPORTANT: If you installed CachyOS without a deskop environment, you will not have a display manager installed." 
echo "If this is the case, you will need to run the following command after this installation script is complete:"
echo " 1.) ~/.local/share/omarchy/install/login/plymouth.sh"  
echo ""
echo "The aboves script will modify your boot to start Omarchy's Hyprland desktop automatically." 
echo ""
echo "Press Enter to begin the installation of Omarchy..."
read -r

# Run the modified install.sh script 
chmod +x install.sh
./install.sh
