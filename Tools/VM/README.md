# Testing in a macOS VM

Starting a block, registering the helper daemon and editing `/etc/hosts` or pf
are **system-wide**. Never test them on a Mac where you rely on a real block —
use a throwaway macOS VM. These scripts use [Tart](https://github.com/cirruslabs/tart)
(Apple Virtualization.framework, Apple Silicon only).

Test only against harmless domains such as `example.com`.

## One-time setup

```sh
export TART_HOME="/Volumes/<APFS volume>/tart"     # VM images are ~30 GB; keep them off the boot disk if needed
tart clone ghcr.io/cirruslabs/macos-tahoe-vanilla:26.6.2 sc-tahoe
tart run sc-tahoe &                                 # with a window: needed once for the approval below
Tools/VM/vm-setup.sh sc-tahoe                       # installs an SSH key (default login admin/admin)
```

## Every change

```sh
Tools/VM/vm-deploy.sh sc-tahoe                      # build Release and install into the VM's /Applications
Tools/VM/vm-test-block.sh sc-tahoe                  # end-to-end block test
Tools/VM/vm-test-block.sh sc-tahoe --reboot         # also checks the block survives a restart
Tools/VM/vm-unit-tests.sh sc-tahoe                  # unit tests, run inside the VM
```

## Approving the helper (once per VM, needs the VM window)

macOS requires the user to allow a new background helper. After the first
`vm-test-block.sh` run reports error 502:

1. In the VM window open **System Settings → General → Login Items & Extensions**.
2. Under **Allow in the Background**, turn on **SelfControl**.
3. Run `vm-test-block.sh` again.

`vm-setup.sh` also sets the VM's `startBlock`/`modifyBlock` authorization
rights to `allow`, because a headless SSH session can't show the password /
Touch ID prompt. **This is for the test VM only.**
