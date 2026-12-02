# vm-transfer

`vm-transfer` moves or copies a file or directory to a configured virtual
machine. It stages the source, transfers it with one of three transports,
verifies a SHA-256 manifest, and only then removes the source in move mode.
Copy mode keeps the source. A failed verification always keeps the source.

VM definitions and transport settings live in a separate shell config file, so
the scripts themselves contain no machine-specific targets or paths.

## Why?

I missed the `qvm-copy-to-vm` command and Thunar integration on Qubes and wanted 
that functionality on my current Proxmox + Gentoo system. The scp/custom 
transports allow for a copy-to-anywhere setup in a handy menu. The file 
verification also gives me reassurance over unstable links.

## Files

- `vm-transfer` — CLI mover/copier; reads the config file.
- `vm-transfer-thunar` — Thunar front end with confirmation, multi-selection,
  and result reporting.
- `vm-transfer-dolphin` — Dolphin/KDE front end with the same behavior.
- `vm-transfer-gui` — Shared implementation used by both front ends.
- `vm-transfer-gen-thunar` — Generates Thunar custom actions from `--list`.
- `vm-transfer-gen-dolphin` — Generates Dolphin service menus from `--list`.
- `examples/vm-transfer.conf` — Example config covering every transport and
  guest-exec backend.
- `examples/uca.xml` — Example Thunar actions generated from the example config.
- `examples/vm-transfer-move.desktop`, `examples/vm-transfer-copy.desktop` —
  Example Dolphin service menus generated from the example config.
- `Makefile` — Install, configuration, menu, and test shortcuts.
- `tests/run.sh` — Regression tests; no VM required.
- `LICENSE` — MIT license.

## Requirements

- bash 4+ (associative arrays)
- python3 for JSON/base64 handling in the `pve` and `libvirt` backends and for
  the menu generators
- OpenSSH access to the relevant host for remote backends and for `scp`
- QEMU guest agent enabled for `pve` and `libvirt` backends
- `virsh` available locally or on the configured libvirt host for the
  `libvirt` backend
- virtiofs mounts and staging directories for `virtiofs` targets
- Thunar 4.18+ for custom-action submenus, or Dolphin/KIO service menus
  (Plasma 6 uses `kio/servicemenus`; older Plasma uses `kservices5`)
- a dialog tool for move confirmation (`kdialog`, `zenity`, `yad`, `gxmessage`
  or `xmessage`, or a terminal), unless confirmation is disabled in the config;
  notifications via `notify-send`, `dunstify`, `gdbus` or `kdialog` are optional
- `make` (optional) for the install and test shortcuts

## Configuration

The config file is sourced by bash. Copy the example and edit it:

    mkdir -p ~/.config/vm-transfer
    cp examples/vm-transfer.conf ~/.config/vm-transfer/vm-transfer.conf

`examples/vm-transfer.conf` is a quick start guide of sorts: it explains how to
pick a transport, shows an example for every backend, and lists the
fallback order for host and backend options. After editing it, run
`vm-transfer --list` to confirm the targets parse, then try `--copy` before
the default move mode, which deletes the source after verification.

The config uses a single `vm_target` helper:

```bash
# Globals
WORKROOT=${TMPDIR:-/tmp}/vm-transfer
CHUNK=900000
PVE_HOST=root@pve
SCP_HOST=backup-host
EXEC_BACKEND=pve
# EXEC_HOST=root@default-guest-host
# LIBVIRT_TIMEOUT=300

# vm_target <id> <name> <user> <absolute-destination> <mode> [key=value ...]
vm_target 101 web vmuser /home/vmuser/Transfer virtiofs \
  guest_stage=/mnt/transfer local_stage=/mnt/local/transfer
vm_target 102 media vmuser /home/vmuser/Transfer qga \
  pve_host=root@pve
vm_target 103 backup vmuser /home/vmuser/Transfer scp \
  host=backup-host
vm_target 104 guest vmuser /home/vmuser/Transfer qga \
  exec_backend=ssh exec_host=vmuser@guest.example
vm_target 105 localbox vmuser /home/vmuser/Transfer qga \
  exec_backend=local
vm_target 106 vm vmuser /home/vmuser/Transfer qga \
  exec_backend=libvirt exec_domain=vm
vm_target 107 customvm vmuser /home/vmuser/Transfer qga \
  exec_backend=custom exec_template='ssh {host} {cmd}'
```

`CHUNK` controls how much data each `qga` streaming call carries. The
`libvirt` backend caps its chunks at 90,000 bytes because `virsh` passes each
guest-agent command as one shell argument; larger `CHUNK` values are reduced
automatically for those targets. Other backends use `CHUNK` unchanged.

### Transport modes

| Mode       | Required options             | Purpose |
|------------|------------------------------|---------|
| `virtiofs` | `guest_stage`, `local_stage` | Stage locally, then copy from a guest-side mount |
| `qga`      | none                         | Stream file contents through the selected guest-exec backend |
| `scp`      | `host` or global `SCP_HOST`  | Copy over SSH to a remote host |

Destinations and staging paths must be absolute. IDs must be unique
non-negative integers, and names may contain letters, digits, dot, underscore,
and dash.

### Guest-exec backends

`virtiofs` and `qga` run commands through a configurable backend. The default
is `pve`.

| Backend   | Options | Behavior |
|-----------|---------|----------|
| `pve`     | `pve_host`, `exec_host`, `PVE_HOST`, `EXEC_HOST` | SSH to a Proxmox-like host and run `qm guest exec` |
| `ssh`     | `exec_host` or global `EXEC_HOST` | Run commands directly on the guest over SSH |
| `libvirt` | optional `exec_host`, `exec_domain` | Use `virsh qemu-agent-command` with QEMU `guest-exec` / `guest-exec-status` |
| `local`   | none | Run commands on the machine running `vm-transfer` |
| `custom`  | `exec_template`, optional `exec_host` | Render a trusted shell template and execute it |

`exec_domain` defaults to the target name. `LIBVIRT_TIMEOUT` sets the number of
0.1-second status polls, defaulting to 300 (30 seconds).

Custom templates support these placeholders:

- `{id}` — VM ID
- `{name}` — target name
- `{host}` — effective `exec_host`
- `{domain}` — effective libvirt domain
- `{stdin}` — `1` for stdin-transfer calls, `0` otherwise
- `{cmd}` — shell-quoted argv line, suitable for `ssh {host} {cmd}`
- `{cmd_arg}` — the same line quoted as one shell argument, suitable for
  `sh -c {cmd_arg}`

For `virtiofs`, `guest_stage` must be an absolute path visible to the selected
backend. With the `local` or `ssh` backend this may be the same path as
`local_stage`.

### Config discovery

The first available source is used:

1. `--config PATH` on the CLI or generator
2. `VM_TRANSFER_CONFIG`
3. `${XDG_CONFIG_HOME:-$HOME/.config}/vm-transfer/vm-transfer.conf`
4. `/etc/vm-transfer.conf`

If no config is found, the CLI exits with an error pointing to the example.
Run `vm-transfer --list` after editing to confirm the targets parse correctly.

### File-manager UI settings

`vm-transfer-thunar` reads `THUNAR_*` settings and `vm-transfer-dolphin` reads
`DOLPHIN_*` settings from the config through `vm-transfer --ui-settings`. The
generic environment overrides `VM_TRANSFER_MOVE_CONFIRM`, `VM_TRANSFER_DIALOG`
and `VM_TRANSFER_NOTIFY` apply to either front end for one run.

| Setting | Values | Default |
|---------|--------|---------|
| `THUNAR_MOVE_CONFIRM`, `DOLPHIN_MOVE_CONFIRM` | `require`, `auto`, `off` | `auto` |
| `THUNAR_DIALOG`, `DOLPHIN_DIALOG` | `auto`, `zenity`, `yad`, `kdialog`, `gxmessage`, `xmessage`, `tty`, `none` | `auto` |
| `THUNAR_NOTIFY`, `DOLPHIN_NOTIFY` | `auto`, `notify-send`, `dunstify`, `gdbus`, `kdialog`, `none` | `auto` |

Auto-detection tries Thunar dialogs as `zenity`, `yad`, `kdialog`, `gxmessage`,
`xmessage`, then a terminal. Dolphin prefers `kdialog` first, then `zenity`,
`yad`, `gxmessage`, `xmessage`, then a terminal. Both try notifications as
`notify-send`, `dunstify`, a direct `gdbus` call, then `kdialog`. Notifications
are best-effort and never block a transfer. Copy mode never asks for
confirmation.

| `*_MOVE_CONFIRM` | Dialog tool | Move behavior |
|------------------|-------------|---------------|
| `require` | available | Confirm; only an explicit Yes proceeds |
| `require` | missing | Abort without transferring |
| `auto` | available | Confirm; only an explicit Yes proceeds |
| `auto` | missing | Proceed without a prompt, with a warning on stderr and in `${XDG_STATE_HOME:-$HOME/.local/state}/vm-transfer/thunar.log` or `dolphin.log` |
| `off` | either | No confirmation at all; only a warning is logged |

`THUNAR_DIALOG=none` or `DOLPHIN_DIALOG=none` forces the "missing tool" path.
`off` should only be used if you accept that a right-click Move deletes sources
without asking.

## Install

### Installing with make

The `Makefile` wraps the manual steps below for a per-user install:

    make install          # scripts into ~/.local/bin
    make install-config   # example config, kept if one already exists
    # edit ~/.config/vm-transfer/vm-transfer.conf
    make menus            # generate Thunar and Dolphin entries

`make setup` runs `install` and `install-config`. Override the defaults when
they do not fit:

    make install PREFIX="$HOME/bin"
    make menus CONFIG_DIR="$HOME/.config/vm-transfer" \
      THUNAR_UCA="$HOME/.config/Thunar/uca.xml" \
      SERVICEMENUS="$HOME/.local/share/kio/servicemenus"

`make menus` skips the Thunar actions when `uca.xml` does not exist yet (start
Thunar once to create it) and always writes the Dolphin service menus.
`make test` is a shortcut for the test suite, described below.

### Manual installation

1. Copy the scripts into a directory on `PATH` and make them executable:

        install -m 0755 vm-transfer vm-transfer-gui vm-transfer-thunar \
          vm-transfer-dolphin vm-transfer-gen-thunar vm-transfer-gen-dolphin ~/bin/

   Replace `~/bin` with your preferred install directory. The wrappers look for
   `vm-transfer-gui` beside themselves.

2. Create the config file as described above.

3. Generate the menu entries for the file manager you use:

        vm-transfer-gen-thunar     # Thunar
        vm-transfer-gen-dolphin    # Dolphin / KDE service menus

   `vm-transfer-gen-thunar` replaces only its marked block in
   `~/.config/Thunar/uca.xml` and leaves other custom actions alone.
   `vm-transfer-gen-dolphin` writes two executable service-menu files,
   `vm-transfer-move.desktop` and `vm-transfer-copy.desktop`, into
   `~/.local/share/kio/servicemenus/` and leaves other service menus alone.

The generators accept these overrides when the defaults are not suitable:

    vm-transfer-gen-thunar \
      --config /path/to/vm-transfer.conf \
      --vm-transfer /path/to/vm-transfer \
      --thunar /path/to/vm-transfer-thunar \
      --uca /path/to/uca.xml

    vm-transfer-gen-dolphin \
      --config /path/to/vm-transfer.conf \
      --vm-transfer /path/to/vm-transfer \
      --dolphin /path/to/vm-transfer-dolphin \
      --servicemenus /path/to/kio/servicemenus

The same values can be supplied with `VM_TRANSFER_CONFIG`, `VM_TRANSFER`,
`VM_TRANSFER_THUNAR`, `UCA`, `VM_TRANSFER_DOLPHIN`, and
`VM_TRANSFER_SERVICEMENUS`. The generated commands use the resolved paths to the
wrappers, so regenerate the menus if those paths change. For older Plasma
installations, point `--servicemenus` at `~/.local/share/kservices5/ServiceMenus`.

## Testing

Run the regression suite from the project directory:

    bash tests/run.sh

or:

    make test

The suite creates a temporary directory and uses the `local` guest-exec backend,
so it does not need a VM, network access, or a desktop session. It checks script
syntax, config validation, copy and move behavior, failure handling, source
retention, and both menu generators. It needs bash, python3, and GNU coreutils
(`sha256sum`, `find -printf`). The exit status is zero only when every test
passes.

## CLI usage

    vm-transfer --list
    vm-transfer [--config PATH] --ui-settings
    vm-transfer [--config PATH] <vmid|name> <source> [destination-directory]
    vm-transfer [--config PATH] --copy <vmid|name> <source> [destination-directory]

`--list` prints `id name` pairs for the menu generators. `--ui-settings` prints
both the `THUNAR_*` and `DOLPHIN_*` settings for the GUI wrappers.
Names are matched case-insensitively. Move is the default: after a successful
SHA-256 manifest comparison, the source is deleted. `--copy` performs the same
transfer and verification but keeps the source.

## Transfers

- `virtiofs` copies the staged source into `local_stage`, then uses the
  selected guest-exec backend to copy it from `guest_stage` into the
  destination.
- `qga` streams file contents through the selected guest-exec backend.
- `pve` backend uses `qm guest exec`; the other backends run the same commands
  through their own mechanism.
- `scp` copies the staged source over SSH to `SCP_HOST` (or a target-specific
  `host`).

All transports run a fix-up command in the destination and compare a sorted
SHA-256 manifest before the source is removed.

## Thunar integration

Right-clicking a file, folder, or mixed selection opens two submenus:

- **Move to VM** confirms the operation according to `THUNAR_MOVE_CONFIRM`,
  then deletes each source after verification.
- **Copy to VM** verifies and keeps each source; it never prompts.

Multi-selection is processed one path at a time. Individual failures do not
stop the rest; the wrapper reports counts through the available notifier and
shows failed paths with the available dialog tool (or on stderr if none is
installed). See [File-manager UI settings](#file-manager-ui-settings) for the
fallback order and the no-confirm option.

After changing the target list, rerun `vm-transfer-gen-thunar`. If the Thunar Custom
Actions GUI rewrites `uca.xml`, rerun it once to restore the
generated block.

## Dolphin integration

Right-clicking local files, folders, or a mixed selection opens the same two
submenus as in Thunar:

- **Move to VM** confirms according to `DOLPHIN_MOVE_CONFIRM`, then deletes each
  source after verification.
- **Copy to VM** verifies and keeps each source; it never prompts.

`vm-transfer-gen-dolphin` generates one service menu per mode. KDE requires
user-installed service menus to be executable, so the generator marks both
files executable. Only local `file://` URLs are matched. Multi-selection uses
`%F` and is processed one path at a time with the same reporting behavior as
Thunar.

After changing the target list, rerun `vm-transfer-gen-dolphin`. It overwrites only its
two generated desktop files; if one already exists with a different header,
the generator refuses to replace it unless `--force` is given.

## Caution

Move is destructive. The scripts deliberately refuse sources inside their
staging trees, but they do not prompt in CLI mode. The Thunar and Dolphin move
actions prompt according to their settings; the copy actions do not. The
config file and custom templates are executed as shell code, so only use
trusted configuration.

## License

MIT. See `LICENSE`.
