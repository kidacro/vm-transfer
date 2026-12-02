#!/usr/bin/env bash
# Regression tests for vm-transfer.
#
# The suite needs bash, python3, and GNU coreutils (sha256sum and find -printf).
# It works entirely inside a temporary directory and uses the local guest-exec
# backend, so no VM, network access, or desktop session is required.
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/vm-transfer-test.XXXXXX")

cleanup() {
    chmod -R u+rwX -- "$tmp" 2>/dev/null || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT

pass=0
failed=0

ok() { printf 'ok   - %s\n' "$1"; pass=$((pass + 1)); }
not_ok() { printf 'FAIL - %s\n' "$1" >&2; failed=$((failed + 1)); }
skip() { printf 'skip - %s\n' "$1"; pass=$((pass + 1)); }

# Run a command that must succeed.
must_pass() {
    local name=$1
    shift
    if "$@" >"$tmp/output" 2>&1; then
        ok "$name"
    else
        not_ok "$name"
        sed 's/^/      /' "$tmp/output" >&2
    fi
}

# Run a command that must fail and mention the expected text.
must_fail() {
    local name=$1 needle=$2
    shift 2
    local output rc=0
    output=$("$@" 2>&1) || rc=$?
    if (( rc == 0 )); then
        not_ok "$name (command unexpectedly succeeded)"
    elif [[ $output != *"$needle"* ]]; then
        not_ok "$name (missing message: $needle)"
        printf '%s\n' "$output" | sed 's/^/      /' >&2
    else
        ok "$name"
    fi
}

# Compare a command's stdout with an exact expected string.
expect_output() {
    local name=$1 expected=$2
    shift 2
    local output rc=0
    output=$("$@" 2>&1) || rc=$?
    if (( rc == 0 )) && [[ $output == "$expected" ]]; then
        ok "$name"
    else
        not_ok "$name"
        printf '  exit: %s\n  expected:\n%s\n  actual:\n%s\n' \
            "$rc" "$expected" "$output" >&2
    fi
}

# Compare two directory trees.
same_tree() {
    local name=$1 left=$2 right=$3
    if diff -r -- "$left" "$right" >"$tmp/diff" 2>&1; then
        ok "$name"
    else
        not_ok "$name"
        sed 's/^/      /' "$tmp/diff" >&2
    fi
}

exists() {
    local name=$1 path=$2
    if [[ -e $path ]]; then ok "$name"; else not_ok "$name"; fi
}

absent() {
    local name=$1 path=$2
    if [[ ! -e $path ]]; then ok "$name"; else not_ok "$name"; fi
}

file_equals() {
    local name=$1 path=$2 expected=$3
    if [[ -f $path && $(<"$path") == "$expected" ]]; then
        ok "$name"
    else
        not_ok "$name"
    fi
}

# Write a config file; the body comes from stdin.
write_config() {
    local file=$1
    { printf 'WORKROOT=%s\n' "$tmp/work"; cat; } >"$file"
}

# Write a valid config with one local-backend target and the given destination.
write_local_config() {
    local file=$1 dest=$2
    write_config "$file" <<EOF
CHUNK=64
EXEC_BACKEND=local
vm_target 1 localbox $test_user $dest qga
EOF
}

test_user=$(id -un)
have_same_named_group=0
if getent group "$test_user" >/dev/null 2>&1; then
    have_same_named_group=1
fi

# --- Syntax -----------------------------------------------------------------

for script in vm-transfer vm-transfer-gui vm-transfer-thunar vm-transfer-dolphin; do
    must_pass "bash syntax: $script" bash -n "$root/$script"
done

for script in vm-transfer-gen-thunar vm-transfer-gen-dolphin; do
    must_pass "python syntax: $script" python3 -c \
        'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' \
        "$root/$script"
done

# --- Config parsing and validation -----------------------------------------

expect_output "example config lists every target" \
'101 web
102 media
103 backup
104 guest
105 localbox
106 vm
107 customvm' \
    "$root/vm-transfer" --config "$root/examples/vm-transfer.conf" --list

expect_output "example config reports default UI settings" \
'THUNAR_MOVE_CONFIRM=auto
THUNAR_DIALOG=auto
THUNAR_NOTIFY=auto
DOLPHIN_MOVE_CONFIRM=auto
DOLPHIN_DIALOG=auto
DOLPHIN_NOTIFY=auto' \
    "$root/vm-transfer" --config "$root/examples/vm-transfer.conf" --ui-settings

write_config "$tmp/ui.conf" <<EOF
THUNAR_MOVE_CONFIRM=require
THUNAR_DIALOG=none
THUNAR_NOTIFY=none
DOLPHIN_MOVE_CONFIRM=off
DOLPHIN_DIALOG=kdialog
DOLPHIN_NOTIFY=notify-send
vm_target 1 localbox $test_user $tmp/dest qga exec_backend=local
EOF
expect_output "config UI settings override the defaults" \
'THUNAR_MOVE_CONFIRM=require
THUNAR_DIALOG=none
THUNAR_NOTIFY=none
DOLPHIN_MOVE_CONFIRM=off
DOLPHIN_DIALOG=kdialog
DOLPHIN_NOTIFY=notify-send' \
    "$root/vm-transfer" --config "$tmp/ui.conf" --ui-settings

must_fail "missing config is rejected" "config file not found" \
    "$root/vm-transfer" --config "$tmp/does-not-exist.conf" --list

write_config "$tmp/bad-chunk.conf" <<EOF
CHUNK=0
vm_target 1 localbox $test_user $tmp/dest qga exec_backend=local
EOF
must_fail "CHUNK must be positive" "CHUNK must be a positive integer" \
    "$root/vm-transfer" --config "$tmp/bad-chunk.conf" --list

write_config "$tmp/duplicate-id.conf" <<EOF
vm_target 1 localbox $test_user $tmp/dest qga exec_backend=local
vm_target 1 other $test_user $tmp/dest qga exec_backend=local
EOF
must_fail "duplicate VM id is rejected" "duplicate VM id" \
    "$root/vm-transfer" --config "$tmp/duplicate-id.conf" --list

write_config "$tmp/duplicate-name.conf" <<EOF
vm_target 1 localbox $test_user $tmp/dest qga exec_backend=local
vm_target 2 LocalBox $test_user $tmp/dest qga exec_backend=local
EOF
must_fail "duplicate VM name is rejected" "duplicate VM name" \
    "$root/vm-transfer" --config "$tmp/duplicate-name.conf" --list

write_config "$tmp/bad-mode.conf" <<EOF
vm_target 1 localbox $test_user $tmp/dest teleport exec_backend=local
EOF
must_fail "unknown transport mode is rejected" "unknown transport mode" \
    "$root/vm-transfer" --config "$tmp/bad-mode.conf" --list

write_config "$tmp/bad-option.conf" <<EOF
vm_target 1 localbox $test_user $tmp/dest qga exec_backend=local bogus=1
EOF
must_fail "unknown target option is rejected" "unknown option 'bogus'" \
    "$root/vm-transfer" --config "$tmp/bad-option.conf" --list

write_config "$tmp/relative-dest.conf" <<EOF
vm_target 1 localbox $test_user relative/path qga exec_backend=local
EOF
must_fail "relative destination is rejected" "destination must be an absolute path" \
    "$root/vm-transfer" --config "$tmp/relative-dest.conf" --list

write_config "$tmp/qga-host.conf" <<EOF
vm_target 1 localbox $test_user $tmp/dest qga host=example exec_backend=local
EOF
must_fail "qga with a host is rejected" "qga does not use guest_stage, local_stage, or host" \
    "$root/vm-transfer" --config "$tmp/qga-host.conf" --list

write_config "$tmp/local-host.conf" <<EOF
vm_target 1 localbox $test_user $tmp/dest qga exec_backend=local exec_host=example
EOF
must_fail "local backend with a host is rejected" "local backend does not use hosts" \
    "$root/vm-transfer" --config "$tmp/local-host.conf" --list

write_config "$tmp/scp-no-host.conf" <<EOF
vm_target 1 localbox $test_user $tmp/dest scp
EOF
must_fail "scp without a host is rejected" "scp requires host or global SCP_HOST" \
    "$root/vm-transfer" --config "$tmp/scp-no-host.conf" --list

write_config "$tmp/virtiofs-stages.conf" <<EOF
vm_target 1 localbox $test_user $tmp/dest virtiofs exec_backend=local
EOF
must_fail "virtiofs without stages is rejected" "virtiofs requires guest_stage" \
    "$root/vm-transfer" --config "$tmp/virtiofs-stages.conf" --list

write_config "$tmp/bad-ui.conf" <<EOF
THUNAR_DIALOG=bogus
vm_target 1 localbox $test_user $tmp/dest qga exec_backend=local
EOF
must_fail "invalid UI setting is rejected" "THUNAR_DIALOG must be" \
    "$root/vm-transfer" --config "$tmp/bad-ui.conf" --ui-settings

write_local_config "$tmp/local.conf" "$tmp/dest"

must_fail "missing source is rejected" "source does not exist" \
    "$root/vm-transfer" --config "$tmp/local.conf" --copy localbox "$tmp/no-such-source"

must_fail "unknown VM name is rejected" "unknown VM" \
    "$root/vm-transfer" --config "$tmp/local.conf" --copy no-such-vm "$tmp"

mkdir -p -- "$tmp/work"
printf 'inside\n' >"$tmp/work/inside.txt"
must_fail "source inside WORKROOT is rejected" "source is inside the work directory" \
    "$root/vm-transfer" --config "$tmp/local.conf" --copy localbox "$tmp/work/inside.txt"

# --- Transfers --------------------------------------------------------------

if (( have_same_named_group )); then
    src=$tmp/copy-src
    mkdir -p -- "$src/sub dir"
    printf 'hello\n' >"$src/file.txt"
    printf 'chunked payload\n' >"$src/sub dir/blob.bin"
    printf '0123456789%.0s' {1..20} >"$src/large.bin"
    : >"$src/empty.txt"

    must_pass "qga copy transfers and verifies" \
        "$root/vm-transfer" --config "$tmp/local.conf" --copy localbox "$src"
    exists "copy keeps the source" "$src/file.txt"
    same_tree "copy matches the source" "$src" "$tmp/dest/copy-src"

    src=$tmp/move-src
    mkdir -p -- "$src/nested"
    printf 'move me\n' >"$src/moved.txt"
    printf 'nested\n' >"$src/nested/file.txt"
    must_pass "qga move transfers and verifies" \
        "$root/vm-transfer" --config "$tmp/local.conf" localbox "$src"
    absent "move deletes the source" "$src"
    file_equals "move destination contains the file" \
        "$tmp/dest/move-src/moved.txt" "move me"
    file_equals "move destination contains nested files" \
        "$tmp/dest/move-src/nested/file.txt" "nested"

    src=$tmp/override-src
    mkdir -p -- "$src"
    printf 'override\n' >"$src/file.txt"
    must_pass "destination override and case-insensitive name work" \
        "$root/vm-transfer" --config "$tmp/local.conf" --copy LOCALBOX "$src" "$tmp/override-dest"
    file_equals "override destination receives the file" \
        "$tmp/override-dest/override-src/file.txt" "override"
    exists "override copy keeps the source" "$src/file.txt"

    if (( EUID != 0 )); then
        write_local_config "$tmp/readonly.conf" "$tmp/readonly/dest"
        mkdir -p -- "$tmp/readonly"
        chmod 0555 "$tmp/readonly"
        src=$tmp/fail-src
        mkdir -p -- "$src"
        printf 'keep me\n' >"$src/file.txt"
        must_fail "failed transfer reports a guest-exec error" "guest exec failed" \
            "$root/vm-transfer" --config "$tmp/readonly.conf" localbox "$src"
        exists "failed transfer keeps the source" "$src/file.txt"
        chmod 0755 "$tmp/readonly"
    else
        skip "failed transfer keeps the source (running as root)"
    fi
else
    skip "transfer tests (no group named $test_user; the guest fix-up needs user:group)"
fi

# --- Menu generators --------------------------------------------------------

uca=$tmp/uca.xml
cat >"$uca" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<actions>
<action>
	<icon>utilities-terminal</icon>
	<name>Existing Action</name>
	<unique-id>1</unique-id>
	<command>true</command>
	<description>keep me</description>
</action>
</actions>
EOF

thunar=$root/vm-transfer-thunar
must_pass "Thunar generator writes actions" \
    "$root/vm-transfer-gen-thunar" --config "$root/examples/vm-transfer.conf" \
    --vm-transfer "$root/vm-transfer" --thunar "$thunar" --uca "$uca"

if grep -q 'BEGIN vm-transfer generated' "$uca" &&
   grep -q 'END vm-transfer generated' "$uca" &&
   grep -q 'Existing Action' "$uca" &&
   grep -q '<name>web (101)</name>' "$uca" &&
   grep -Fq "$thunar move web %F" "$uca" &&
   [[ $(grep -c '<action>' "$uca") -eq 15 ]]; then
    ok "Thunar output has 14 actions and keeps the existing action"
else
    not_ok "Thunar output has 14 actions and keeps the existing action"
fi

before=$(sha256sum "$uca" | cut -d' ' -f1)
must_pass "Thunar generator can rerun" \
    "$root/vm-transfer-gen-thunar" --config "$root/examples/vm-transfer.conf" \
    --vm-transfer "$root/vm-transfer" --thunar "$thunar" --uca "$uca"
after=$(sha256sum "$uca" | cut -d' ' -f1)
if [[ $before == "$after" ]]; then
    ok "Thunar generator is idempotent"
else
    not_ok "Thunar generator is idempotent"
fi

must_fail "Thunar generator rejects a missing uca.xml" "missing " \
    "$root/vm-transfer-gen-thunar" --config "$root/examples/vm-transfer.conf" \
    --vm-transfer "$root/vm-transfer" --thunar "$thunar" --uca "$tmp/missing-uca.xml"

menus=$tmp/servicemenus
dolphin=$root/vm-transfer-dolphin
must_pass "Dolphin generator writes menus" \
    "$root/vm-transfer-gen-dolphin" --config "$root/examples/vm-transfer.conf" \
    --vm-transfer "$root/vm-transfer" --dolphin "$dolphin" --servicemenus "$menus"

for name in vm-transfer-move.desktop vm-transfer-copy.desktop; do
    exists "Dolphin generator writes $name" "$menus/$name"
    if [[ -x $menus/$name ]]; then
        ok "Dolphin file $name is executable"
    else
        not_ok "Dolphin file $name is executable"
    fi
done

if grep -q 'Generated by vm-transfer-gen-dolphin' "$menus/vm-transfer-move.desktop" &&
   grep -q 'X-KDE-Protocols=file' "$menus/vm-transfer-move.desktop" &&
   grep -q '^Name=Move to VM$' "$menus/vm-transfer-move.desktop" &&
   grep -q '^Name=Copy to VM$' "$menus/vm-transfer-copy.desktop" &&
   grep -Fq "Exec=$dolphin move web %F" "$menus/vm-transfer-move.desktop" &&
   [[ $(grep -c '^\[Desktop Action ' "$menus/vm-transfer-move.desktop") -eq 7 ]]; then
    ok "Dolphin output has 7 actions per mode and local-only matching"
else
    not_ok "Dolphin output has 7 actions per mode and local-only matching"
fi

printf 'not generated\n' >"$menus/vm-transfer-move.desktop"
must_fail "Dolphin generator refuses unmanaged files" "refusing to overwrite" \
    "$root/vm-transfer-gen-dolphin" --config "$root/examples/vm-transfer.conf" \
    --vm-transfer "$root/vm-transfer" --dolphin "$dolphin" --servicemenus "$menus"
must_pass "Dolphin generator --force replaces unmanaged files" \
    "$root/vm-transfer-gen-dolphin" --config "$root/examples/vm-transfer.conf" \
    --vm-transfer "$root/vm-transfer" --dolphin "$dolphin" --servicemenus "$menus" --force
if grep -q 'Generated by vm-transfer-gen-dolphin' "$menus/vm-transfer-move.desktop"; then
    ok "Dolphin --force restores the generated header"
else
    not_ok "Dolphin --force restores the generated header"
fi

# --- File-manager wrapper ---------------------------------------------------

write_local_config "$tmp/ui-local.conf" "$tmp/ui-dest"
src=$tmp/wrapper-src
mkdir -p -- "$src"
printf 'wrapper\n' >"$src/file.txt"
must_pass "Thunar wrapper copies a file" \
    env VM_TRANSFER="$root/vm-transfer" VM_TRANSFER_CONFIG="$tmp/ui-local.conf" \
    VM_TRANSFER_DIALOG=none VM_TRANSFER_NOTIFY=none \
    "$root/vm-transfer-thunar" copy localbox "$src"
file_equals "Thunar wrapper writes the destination" \
    "$tmp/ui-dest/wrapper-src/file.txt" "wrapper"
exists "Thunar wrapper copy keeps the source" "$src/file.txt"

src=$tmp/wrapper-move-src
mkdir -p -- "$src"
printf 'do not move\n' >"$src/file.txt"
must_fail "Thunar wrapper aborts a required confirmation without a dialog" \
    "move requires confirmation" \
    env VM_TRANSFER="$root/vm-transfer" VM_TRANSFER_CONFIG="$tmp/ui-local.conf" \
    VM_TRANSFER_MOVE_CONFIRM=require VM_TRANSFER_DIALOG=none VM_TRANSFER_NOTIFY=none \
    "$root/vm-transfer-thunar" move localbox "$src"
exists "aborted wrapper move keeps the source" "$src/file.txt"

# --- Summary ----------------------------------------------------------------

printf '\n%s passed, %s failed\n' "$pass" "$failed"
(( failed == 0 )) || exit 1
