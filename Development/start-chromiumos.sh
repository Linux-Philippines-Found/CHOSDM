
#!/usr/bin/env bash
set -Eeuo pipefail

IMAGE="/workspaces/cros-vm/chromiumos_test_image.bin"

if [[ ! -f "$IMAGE" ]]; then
    echo "ChromiumOS image not found: $IMAGE"
    exit 1
fi

if ! sudo test -r /dev/kvm || ! sudo test -w /dev/kvm; then
    echo "KVM is not accessible, even to root."
    exit 1
fi

echo "Starting ChromiumOS..."
echo "RAM: 4096 MB | CPUs: 2"
echo "VNC: 127.0.0.1:5900"
echo "SSH forwarding: localhost:2222"

exec sudo setpriv \
    --reuid "$(id -u)" \
    --regid "$(id -g)" \
    --groups 109 \
    -- qemu-system-x86_64 \
    -m 4096 \
    -smp 2 \
    -enable-kvm \
    -cpu host,+ssse3,+sse4.1,+sse4.2,+aes,+pclmulqdq,+popcnt \
    -device virtio-rng-pci \
    -device virtio-scsi-pci,id=scsi \
    -device scsi-hd,drive=hd,bootindex=0 \
    -drive if=none,id=hd,file="$IMAGE",format=raw,cache=unsafe \
    -device virtio-net,netdev=user0 \
    -netdev user,id=user0,hostfwd=tcp:127.0.0.1:2223-:22 \
    -vga virtio \
    -display none \
    -vnc 127.0.0.1:0 \
    -device usb-ehci,id=ehci \
    -device usb-tablet \
    -serial file:/workspaces/cros-vm/serial.log \
    -monitor stdio \
    -device virtio-keyboard-pci
