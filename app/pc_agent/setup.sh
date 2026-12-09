#!/usr/bin/env bash
# One-time setup: lets your user create virtual input devices (/dev/uinput)
# without running the agent as root. Run with sudo.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo $0" >&2
  exit 1
fi

TARGET_USER="${SUDO_USER:-}"
if [[ -z "$TARGET_USER" ]]; then
  echo "Run via sudo from your normal user so we know who to add to the 'input' group." >&2
  exit 1
fi

cat > /etc/udev/rules.d/99-wireless-remote-uinput.rules <<'EOF'
KERNEL=="uinput", GROUP="input", MODE="0660", OPTIONS+="static_node=uinput"
EOF
echo uinput > /etc/modules-load.d/wireless-remote-uinput.conf

modprobe uinput
udevadm control --reload-rules
udevadm trigger --name-match=uinput
usermod -aG input "$TARGET_USER"

echo "Done. Log out and back in (or reboot) so '$TARGET_USER' picks up the 'input' group."
