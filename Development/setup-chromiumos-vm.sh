
#!/usr/bin/env bash
set -Eeuo pipefail

# Override with CROS_VERSION=... if selecting another build.
CROS_VERSION="${CROS_VERSION:-R144-16481.0.0}"
WORKDIR="${CROS_DIR:-/workspaces/cros-vm}"
BUCKET="https://storage.googleapis.com/chromiumos-image-archive/amd64-generic-vm-public"
ARCHIVE="$WORKDIR/chromiumos_test_image.tar.xz"
IMAGE="$WORKDIR/chromiumos_test_image.bin"

echo "=== CHOSDM ChromiumOS VM Setup ==="
echo "Build: $CROS_VERSION"
echo "Directory: $WORKDIR"

if [[ $EUID -eq 0 ]]; then
    echo "Run this script as your normal Codespace user, not root."
    exit 1
fi

command -v sudo >/dev/null || {
    echo "sudo is required."
    exit 1
}

echo
echo "[1/5] Checking available disk space..."

mkdir -p "$WORKDIR"

FREE_KB=$(df -Pk "$WORKDIR" | awk 'NR==2 {print $4}')
REQUIRED_KB=$((14 * 1024 * 1024))

if (( FREE_KB < REQUIRED_KB )); then
    echo "Not enough free space."
    echo "At least 14 GiB is recommended before downloading."
    exit 1
fi

echo "Disk space check passed."

echo
echo "[2/5] Installing QEMU and utilities..."

sudo apt-get update
sudo apt-get install -y \
    qemu-system-x86 \
    qemu-utils \
    ovmf \
    xz-utils \
    curl

echo
echo "[3/5] Checking KVM..."

if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    echo "KVM device is accessible!"
else
    echo "WARNING: /dev/kvm exists but is not accessible."
    echo "The image can still be downloaded, but KVM permissions"
    echo "must be fixed before hardware-accelerated VM launch."
fi

echo
echo "[4/5] Downloading ChromiumOS test image..."

if [[ -s "$IMAGE" ]]; then
    echo "Existing image found; skipping download."
else
    curl -fL --retry 3 \
        "$BUCKET/$CROS_VERSION/chromiumos_test_image.tar.xz" \
        -o "$ARCHIVE"

    echo "Checking archive integrity..."
    tar -tJf "$ARCHIVE" >/dev/null

    echo "Extracting image..."
    tar -xJf "$ARCHIVE" -C "$WORKDIR"

    rm -f "$ARCHIVE"
fi

if [[ ! -s "$IMAGE" ]]; then
    echo "ERROR: Expected ChromiumOS image was not found:"
    echo "$IMAGE"
    echo "Inspect the archive contents and update the extraction path."
    exit 1
fi

echo
echo "[5/5] Inspecting downloaded image..."

qemu-img info "$IMAGE"

echo
echo "=== SETUP COMPLETE ==="
echo "Image: $IMAGE"
echo
echo "Next steps:"
echo "1. Fix KVM permissions if necessary."
echo "2. Configure the VM with 4 GB RAM and 2 CPUs."
echo "3. Set up VNC/noVNC."
echo
echo "The original image has been preserved."
