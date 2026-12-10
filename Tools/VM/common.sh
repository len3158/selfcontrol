#!/bin/zsh
# Shared helpers for the VM test scripts. Source, don't run.
set -euo pipefail

VM_NAME="${1:-sc-tahoe}"
VM_USER="${VM_USER:-admin}"
VM_KEY="${VM_KEY:-$HOME/.ssh/selfcontrol-vm}"
PREFIX="${SC_BUNDLE_PREFIX:-com.len3158.selfcontrol}"

: "${TART_HOME:?set TART_HOME to the folder holding your Tart VMs}"

VM_IP="$(tart ip "$VM_NAME" --wait 120)"
SSH_OPTS=(-i "$VM_KEY" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o IdentitiesOnly=yes -o ConnectTimeout=10)

vm() { ssh "${SSH_OPTS[@]}" "$VM_USER@$VM_IP" "$@"; }
vm_copy() { scp -q "${SSH_OPTS[@]}" "$1" "$VM_USER@$VM_IP:$2"; }

pass() { print -P "%F{green}PASS%f $*"; }
fail() { print -P "%F{red}FAIL%f $*"; FAILURES=$((FAILURES+1)); }
info() { print -P "%F{blue}----%f $*"; }
FAILURES=0

# True when this Mac (the VM's network path) itself blocks direct DNS, e.g. because Heimdall's
# permanent block runs on the host. VM checks of direct DNS then say nothing about the VM.
host_blocks_direct_dns() { ! dig +time=3 +tries=1 +short A example.org @1.1.1.1 2>/dev/null | grep -qE '^[0-9.]+$'; }
