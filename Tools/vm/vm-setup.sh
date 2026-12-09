#!/bin/zsh
# One-time setup of a Tart test VM: SSH key login + test-only authorization rights.
# Usage: Tools/vm/vm-setup.sh [vm-name]   (VM must be running; default login admin/admin)
source "${0:A:h}/common.sh"

if [[ ! -f "$VM_KEY" ]]; then
  ssh-keygen -q -t ed25519 -N "" -f "$VM_KEY" -C selfcontrol-vm
fi

info "installing SSH key in $VM_NAME ($VM_IP) — enter the VM password (default: admin) if asked"
ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
  "$VM_USER@$VM_IP" "mkdir -p ~/.ssh && grep -qF '$(cat "$VM_KEY.pub")' ~/.ssh/authorized_keys 2>/dev/null || echo '$(cat "$VM_KEY.pub")' >> ~/.ssh/authorized_keys; chmod 600 ~/.ssh/authorized_keys"

vm 'sudo -n true' || { fail "passwordless sudo is required in the VM"; exit 1; }

# TEST VM ONLY: a headless SSH session can't show the password/Touch ID prompt.
for right in startBlock modifyBlock; do
  vm "sudo security authorizationdb write $PREFIX.$right allow >/dev/null"
done
pass "VM ready: $(vm 'sw_vers -productVersion') $(vm 'uname -m')"
