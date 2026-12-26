#!/bin/sh
# Checks the system call filters on Linux/KVM inside a nested host: a guest runs
# under the built-in ones, and a forbidden call kills the process. If a change
# needs a new call, "stopped by forbidden system call N" names it here.
# Needs PROGRAMS="bloodvm seccompiler probe" tools/build-linux.sh aarch64.
set -eu
cd "$(dirname -- "$0")/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cat > "$work/extra.sh" <<'S'
echo "type now"
read -r line < /dev/console
check console-input test "$line" = hello
S
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir proc=@dir sys=@dir tmp=@dir \
  dev/console=@node:5:1 bin/busybox=.assets/nested/bb/bin/busybox.static init=tests/guest/init extra.sh="$work/extra.sh"
python3 -I tests/config.py "$work" /guest/Image /guest/test-initrd 4 /guest |
  sed 's/"path_on_host"/"cache_type": "Writeback", &/' > "$work/vm.json"
# Forbids fsync, which the guest's disk check needs.
cat > "$work/no-fsync.json" <<'J'
{"vmm": {"default_action": "allow", "filter_action": "trap", "filter": []},
 "api": {"default_action": "allow", "filter_action": "trap", "filter": []},
 "vcpu": {"default_action": "allow", "filter_action": "trap", "filter": [{"syscall": "fsync", "comment": "for the test"}]}}
J
cat > "$work/script" <<'S'
expect() { name=$1; shift; if "$@"; then echo "ok $name"; else echo "not ok $name"; fi; }
run() { rm -f /guest/v.sock; (sleep 3; echo hello; sleep 9) | timeout 12 bloodvm --no-api --config-file /guest/vm.json "$@" > /tmp/log 2>&1; echo $? > /tmp/code; }
threads() { cat /proc/$(pidof bloodvm)/task/*/status | grep "^$1:" | sort | uniq -c | tr -s ' \t' ' '; }

run & sleep 2
expect every-thread-filtered test "$(threads Seccomp)" = " 5 Seccomp: 2"
expect no-new-privileges test "$(threads NoNewPrivs)" = " 5 NoNewPrivs: 1"
wait
expect default-exit test "$(cat /tmp/code)" = 0
expect default-guest-passes sh -c "grep -q 'ok console-input' /tmp/log && grep -q 'guest done' /tmp/log && ! grep -q 'not ok' /tmp/log"
grep -aE 'not ok|forbidden' /tmp/log

seccompiler --target-arch aarch64 --input-file /guest/no-fsync.json --output-file /tmp/filter
run --seccomp-filter /tmp/filter
expect forbidden-call-kills test "$(cat /tmp/code)" = 148
expect forbidden-call-named grep -q 'forbidden system call 82' /tmp/log
run --seccomp-filter /guest/no-fsync.json
expect uncompiled-filter-refused grep -q "wasn't written by seccompiler" /tmp/log
run --seccomp-filter /tmp/filter --no-seccomp
expect flags-exclude-each-other test "$(cat /tmp/code)" = 153
run --no-seccomp & sleep 2
expect no-seccomp test "$(threads Seccomp)" = " 5 Seccomp: 0"
wait

for thread in vmm vcpu; do
  for call in execve clone openat socket ptrace mmap unshare ioctl tkill io_uring_setup; do
    # The main thread may open files, which `PATCH /drives` needs.
    [ $thread$call = vmmopenat ] && continue
    probe $thread $call 2> /dev/null
    expect "$thread-forbids-$call" test $? = 148
  done
  probe $thread sched_yield 2> /dev/null
  expect "$thread-allows-sched_yield" test $? = 0
  probe $thread memory 2> /dev/null
  expect "$thread-allows-memory" test $? = 0
  probe $thread crash 2> /tmp/crash
  # Blood then opens its own program for a backtrace, which the filter forbids.
  expect "$thread-lets-a-crash-say-where" grep -q 'bounds_check in .*main.blood' /tmp/crash
done
echo finished
S
tools/nested/run.sh "$work/script" 60 bin/seccompiler=.build/seccompiler-aarch64 bin/probe=.build/probe-aarch64 \
  guest/test-initrd="$work/initrd" guest/vm.json="$work/vm.json" guest/disk.img="$work/disk.img" guest/pmem.img="$work/pmem.img" guest/no-fsync.json="$work/no-fsync.json" > "$work/out"
grep -aE '^(ok|not ok|finished)|forbidden' "$work/out" || true
grep -q '^finished' "$work/out" && ! grep -q '^not ok' "$work/out" && echo PASS || { echo FAIL; exit 1; }
