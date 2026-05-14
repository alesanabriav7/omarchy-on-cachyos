#!/bin/bash
set -e

GPU_ID=$(lspci -nn -d 10de: | grep -E "VGA|3D" | head -n1 | grep -oP '(?<=\[10de:)[0-9a-fA-F]{4}(?=\])' || true)

if [[ -z "$GPU_ID" ]]; then
    echo "No NVIDIA GPU found. Skipping."
    exit 0
fi

echo "[*] Found NVIDIA ID: $GPU_ID"

echo "[*] Removing CachyOS/580xx NVIDIA packages that conflict with the official open DKMS module..."
CONFLICTING_PACKAGES=$(pacman -Qq 2>/dev/null | grep -E '^(linux-cachyos.*-nvidia(-open)?|nvidia-580xx-dkms|nvidia-dkms|nvidia)$' || true)
if [[ -n "$CONFLICTING_PACKAGES" ]]; then
    sudo pacman -Rns --noconfirm $CONFLICTING_PACKAGES
fi

echo "[*] Installing kernel headers for installed CachyOS kernels..."
mapfile -t CACHYOS_KERNELS < <(pacman -Qq 2>/dev/null | grep -E '^linux-cachyos($|-)' | grep -Ev '(-headers|-nvidia|-zfs)$' || true)
for kernel in "${CACHYOS_KERNELS[@]}"; do
    header_package="${kernel}-headers"
    if pacman -Si "$header_package" &>/dev/null; then
        sudo pacman -S --needed --noconfirm "$header_package"
    else
        echo "[!] Header package not found for $kernel; DKMS may fail for this kernel."
    fi
done

echo "[*] Installing official NVIDIA open kernel modules..."
sudo pacman -S --needed --noconfirm \
    nvidia-open-dkms \
    nvidia-utils \
    lib32-nvidia-utils \
    nvidia-settings \
    egl-wayland \
    libva-nvidia-driver \
    libva-utils

echo "[*] Enabling NVIDIA DRM modeset..."
sudo mkdir -p /etc/modprobe.d
echo 'options nvidia_drm modeset=1 fbdev=1' | sudo tee /etc/modprobe.d/nvidia.conf >/dev/null

echo "[*] Updating initramfs..."
sudo mkinitcpio -P

echo "[*] Adding NVIDIA environment variables for UWSM..."
mkdir -p "$HOME/.config/uwsm"
touch "$HOME/.config/uwsm/env"
if ! grep -q '^# NVIDIA open driver$' "$HOME/.config/uwsm/env"; then
    cat >>"$HOME/.config/uwsm/env" <<'EOF'

# NVIDIA open driver
export LIBVA_DRIVER_NAME=nvidia
export GBM_BACKEND=nvidia-drm
export __GLX_VENDOR_LIBRARY_NAME=nvidia
export NVD_BACKEND=direct
export MOZ_DISABLE_RDD_SANDBOX=1
EOF
fi
