# The steps of tests/memory.sh, run in the nested host.
# Those with huge pages come first, while there is room for them.
mkdir -p /tmp/w; cd /tmp/w
fail() { echo "not ok $1"; for f in check.out vm.log vm.err; do echo "== $f"; tail -n 20 $f; done; }
check() { name=$1; shift; if "$@" > check.out 2>&1; then echo "ok $name"; else fail "$name"; return 1; fi; }
# nc stops when its input ends, so that stays open until the answer is there.
request() {
  : > reply
  { printf '%s %s HTTP/1.1\r\nContent-Length: %s\r\n\r\n%s' "$1" "$2" "${#3}" "${3:-}"
    n=0; until grep -q '^HTTP' reply || [ $n = 500 ]; do usleep 20000; n=$((n + 1)); done; usleep 10000; } | timeout 20 nc local:vm.sock > reply
  tr -d '\r' < reply; echo
}
is() { want=$1; shift; request "$@" > answer; cat answer; grep -q "^HTTP/1.1 $want" answer; }
refused() { why=$1; shift; is 400 "$@" && grep -qF "$why" answer; }
# start [PROGRAM] ARGUMENTS: one microVM at a time. The guest's console is vm.log.
start() {
  rm -f vm.sock vm.in; mkfifo vm.in; exec 3<> vm.in
  "$@" < vm.in > vm.log 2> vm.err & vm=$!
  n=0; until [ -S vm.sock ] || [ $n = 200 ]; do usleep 10000; n=$((n + 1)); done
}
stop() { kill -9 $vm 2> /dev/null; wait $vm 2> /dev/null; }
did() { grep -ac '^did ' vm.log; }
# Waits until the guest has answered $1 times.
answered() { n=0; until [ "$(did)" -ge $1 ]; do usleep 20000; n=$((n + 1)); [ $n -lt 1000 ] || { echo "no answer"; return 1; }; done; }
# tell COMMAND: the guest carries it out and must succeed.
tell() { next=$(($(did) + 1)); echo "$1" >&3; answered $next && [ "$(tr -d '\r' < vm.log | grep -a '^did ' | tail -n 1)" = 'did 0' ]; }
# config MEMORY_MIB [MACHINE_FIELDS]
config() {
  cat > vm.json <<J
{"boot-source": {"kernel_image_path": "/guest/Image", "initrd_path": "/guest/test-initrd", "boot_args": "console=ttyS0 reboot=k panic=1 i8042.dumbkbd quiet memhp_default_state=online_movable"},
 "drives": [], "machine-config": {"vcpu_count": 1, "mem_size_mib": $1${2:-}},
 "balloon": {"amount_mib": 0, "deflate_on_oom": false, "stats_polling_interval_s": 1, "free_page_reporting": ${reporting:-false}}, "memory-hotplug": {"total_size_mib": 256}}
J
}
boot() { start $1 --api-sock vm.sock --config-file vm.json; answered 1; }
# save STATE MEMORY
save() { is 204 PATCH /vm '{"state": "Paused"}' && is 204 PUT /snapshot/create "{\"snapshot_path\": \"$1\", \"mem_file_path\": \"$2\"}"; }
# load STATE BACKEND PATH [MORE]
load() { is 204 PUT /snapshot/load "{\"snapshot_path\": \"$1\", \"mem_backend\": {\"backend_type\": \"$2\", \"backend_path\": \"$3\"}, \"resume_vm\": true${4:-}}"; }
# balloon MIB: resizes it and waits until the guest has followed.
balloon() {
  is 204 PATCH /balloon "{\"amount_mib\": $1}"
  n=0; until request GET /balloon/statistics | grep -q "\"actual_mib\":$1,"; do usleep 50000; n=$((n + 1)); [ $n -lt 100 ] || return 1; done
}
kib() { du -k $1 | cut -f1; }
private() { awk '/^Private_Dirty:/ { print $2 }' /proc/$vm/smaps_rollup; }
at_most() { echo "$1, at most $2"; [ "$1" -le "$2" ]; }
at_least() { echo "$1, at least $2"; [ "$1" -ge "$2" ]; }

# What the monitor does for a guest, on memory of each kind.
step_probe() {
  echo 4 > /proc/sys/vm/nr_hugepages; probe discard /tmp/w/probe; echo "probe: $?"; rm -f probe
  echo 0 > /proc/sys/vm/nr_hugepages
}

# A guest that gives back memory of its snapshot leaves nothing of it.
step_discard() {
  for vmm in bloodvm firecracker; do
    config 256
    check $vmm-boot boot $vmm
    check $vmm-fill tell 'marked /tmp/fill 120'
    check $vmm-save save state memory; stop
    before=$(pages memory)
    echo "$vmm: $before marked pages in $(kib memory) KiB"
    start $vmm --api-sock vm.sock
    check $vmm-load load state File memory
    check $vmm-delete tell 'rm /tmp/fill'
    maps=$(wc -l < /proc/$vm/maps)
    check $vmm-balloon balloon 180
    echo "$vmm: mappings $maps, then $(wc -l < /proc/$vm/maps); $(private) KiB private"
    check $vmm-save-again save state2 memory2
    echo "$vmm: $(pages memory2) marked pages in $(kib memory2) KiB"
    check $vmm-forgets at_most $(pages memory2) $((before / 10))
    # Firecracker's files have no holes.
    [ $vmm = firecracker ] || check $vmm-shrinks at_most $(kib memory2) $(($(kib memory) - 100000))
    check $vmm-resume is 204 PATCH /vm '{"state": "Resumed"}'
    check $vmm-deflate balloon 0
    check $vmm-refill tell 'marked /tmp/fill 120 && [ $(grep -c MARKED /tmp/fill) = 30720 ]'
    stop; rm -f state* memory*
  done
}

# handler MEMORY: waits on uffd.sock to fill in a guest's pages.
handler() {
  rm -f uffd.sock; uffd_handler uffd.sock $1 > handler.out 2>&1 & handler=$!
  until [ -S uffd.sock ]; do usleep 10000; done
}
# The number before the words $1 in what the handler says at its end.
heard() { wait $handler; sed -n "s/.* \\([0-9]*\\) $1.*/\\1/p" handler.out; }
# plug MIB: resizes hotplugged memory and waits for the guest.
plug() {
  is 204 PATCH /hotplug/memory "{\"requested_size_mib\": $1}"
  n=0; until request GET /hotplug/memory | grep -q "\"plugged_size_mib\":$1,"; do usleep 50000; n=$((n + 1)); [ $n -lt 100 ] || return 1; done
}
# huge MIB: gives the host this much in pages of 2 MiB.
huge() { echo 3 > /proc/sys/vm/drop_caches; echo 1 > /proc/sys/vm/compact_memory; echo $(($1 / 2)) > /proc/sys/vm/nr_hugepages; [ $(cat /proc/sys/vm/nr_hugepages) = $(($1 / 2)) ]; }
hugetlb() { awk '/_Hugetlb:/ { n += $2 } END { print n }' /proc/$vm/smaps_rollup; }

# Another process fills in the memory of a restored guest. It must hear of all the
# memory the guest gives back: what it doesn't hear of would get old contents.
# faults NAME BACKEND PAGES_BEFORE PAGES_AFTER [huge]: with these kinds of pages.
faults() {
  backend=$2; set -- $1 $3 $4 ${5:-}
  for vmm in bloodvm firecracker; do
    who=$vmm-$1
    config 256 ", \"huge_pages\": \"$2\""
    check $who-boot boot $vmm
    check $who-plug plug 128
    check $who-fill tell 'marked /tmp/fill 120'
    check $who-save save state memory; stop
    before=$(pages memory)
    start $vmm --api-sock vm.sock
    [ "$3" != 2M ] || check $who-not-from-a-file refused 'Failed to load guest memory: Error creating guest memory from file: Cannot restore hugetlbfs backed snapshot by mapping the memory file. Please use the `Uffd` or `SharedMemfd` backend.' \
      PUT /snapshot/load '{"snapshot_path": "state", "huge_pages": "2M", "mem_backend": {"backend_type": "File", "backend_path": "memory"}}'
    stop; handler memory
    start $vmm --api-sock vm.sock
    check $who-load load state $backend uffd.sock ", \"huge_pages\": \"$3\""
    check $who-contents tell '[ $(grep -c MARKED /tmp/fill) = 30720 ]'
    if [ $backend = SharedMemfd ]; then
      check $who-descriptors grep "2 descriptors, shared file [0-9]" handler.out
      check $who-shared at_least $(pages $(shared_file)) 30720
    fi
    echo "$who: $(hugetlb) KiB in huge pages"
    if [ "${4:-}" ]; then check $who-huge at_least $(hugetlb) 120000; else check $who-small test $(hugetlb) = 0; fi
    check $who-delete tell 'rm /tmp/fill'
    check $who-unplug plug 0
    check $who-balloon balloon 100
    check $who-save-again save state2 memory2
    echo "$who: $(pages memory2) of $before marked pages left"
    check $who-forgets at_most $(pages memory2) $((before / 5))
    check $who-resume is 204 PATCH /vm '{"state": "Resumed"}'
    check $who-deflate balloon 0
    check $who-refill tell 'marked /tmp/fill 120 && [ $(grep -c MARKED /tmp/fill) = 30720 ]'
    stop
    # All of the unplugged memory. A balloon takes small pages, which free no huge one.
    check $who-hears at_least "$(heard 'small pages removed')" $((32768 + ${4:+0 *} 25600))
    cat handler.out; rm -f state* memory*
  done
}
has_uffd() { [ -e /proc/sys/vm/unprivileged_userfaultfd ] || { echo "no userfaultfd on this host: left out $1"; return 1; }; }
# unheard BACKEND WORDS: nobody listens on the socket.
unheard() {
  for vmm in bloodvm firecracker; do
    start $vmm --api-sock vm.sock; rm -f uffd.sock
    check $vmm-$1-unheard refused "Failed to load guest memory: Error creating guest memory from $2: Failed to connect to UDS Unix stream: No such file or directory (os error 2)" \
      PUT /snapshot/load "{\"snapshot_path\": \"state-$vmm\", \"mem_backend\": {\"backend_type\": \"$1\", \"backend_path\": \"uffd.sock\"}}"
    stop
  done
}
step_uffd() {
  has_uffd uffd || return 0
  for vmm in bloodvm firecracker; do config 128; check $vmm-small boot $vmm; check $vmm-small-save save state-$vmm memory; stop; done
  unheard Uffd uffd; unheard SharedMemfd "a shared memfd"
  faults uffd Uffd None Snapshot; faults uffd-shared SharedMemfd None Snapshot
}
step_uffd2m() {
  has_uffd uffd2m || return 0
  check huge-pages huge 700 || return 0
  faults uffd-2M Uffd 2M Snapshot huge; faults uffd-to-2M Uffd None 2M huge; faults uffd-from-2M Uffd 2M None
  faults uffd-shared-2M SharedMemfd 2M Snapshot huge
  huge 0
}

# The descriptor in the handler for the memory it shares with the monitor.
shared_file() { echo /proc/$handler/fd/$(sed -n 's/.* shared file \([0-9]*\)$/\1/p' handler.out); }
in_file() { echo $(($(stat -L -c %b $(shared_file)) / 2)); }
# A guest whose memory another process has, too, from its start.
# shares NAME PAGES PAGE_SIZE [huge]
shares() {
  with='"mem_backend":{"backend_path":"uffd.sock","backend_type":"SharedMemfd"}'
  for vmm in bloodvm firecracker; do
    who=$vmm-$1
    config 256 ", \"huge_pages\": \"$2\", $with"
    : > none; handler none
    check $who-boot boot $vmm
    check $who-config sh -c "echo '$(request GET /machine-config)' | grep -F '$with'"
    check $who-message grep "pages of $3 bytes, 1 descriptors, shared file [0-9]" handler.out
    check $who-plug plug 128
    check $who-fill tell 'marked /tmp/fill 120'
    check $who-sees at_least $(pages $(shared_file)) 30720
    [ -z "${4:-}" ] || check $who-huge at_least $(hugetlb) 120000
    check $who-save save state memory
    check $who-same cmp memory $(shared_file)
    check $who-resume is 204 PATCH /vm '{"state": "Resumed"}'
    check $who-delete tell 'rm /tmp/fill'
    before=$(in_file)
    check $who-unplug plug 0
    check $who-balloon balloon 100
    echo "$who: $before KiB in the file, then $(in_file)"
    check $who-forgets at_most $(pages $(shared_file)) 8000
    [ "${4:-}" ] || check $who-frees at_most $(in_file) $((before - 100000))
    check $who-deflate balloon 0
    check $who-refill tell 'marked /tmp/fill 100 && [ $(grep -c MARKED /tmp/fill) = 25600 ]'
    stop; cat handler.out; rm -f state* memory*
  done
}
step_shared() {
  shares shared None 4096
  for vmm in bloodvm firecracker; do
    start $vmm --api-sock vm.sock; rm -f uffd.sock
    machine='"vcpu_count": 1, "mem_size_mib": 256, "mem_backend"'
    for type in File Uffd; do
      check $vmm-no-$type refused 'Machine config error: Only the `SharedMemfd` backend type is valid for `mem_backend` in the machine configuration.' \
        PUT /machine-config "{$machine: {\"backend_type\": \"$type\", \"backend_path\": \"x\"}}"
    done
    check $vmm-backend is 204 PUT /machine-config "{$machine: {\"backend_type\": \"SharedMemfd\", \"backend_path\": \"uffd.sock\"}}"
    check $vmm-kernel is 204 PUT /boot-source '{"kernel_image_path": "/guest/Image", "initrd_path": "/guest/test-initrd", "boot_args": "console=ttyS0 reboot=k panic=1 quiet"}'
    check $vmm-nobody refused 'Cannot hand guest memory to the memory backend: Failed to connect to UDS Unix stream: No such file or directory (os error 2)' \
      PUT /actions '{"action_type": "InstanceStart"}'
    # Firecracker has read the initrd to its end by now and can't read it again.
    [ $vmm = bloodvm ] || { stop; continue; }
    : > none; handler none
    check $vmm-again is 204 PUT /actions '{"action_type": "InstanceStart"}'
    check $vmm-runs answered 1
    check $vmm-shares grep "1 descriptors, shared file [0-9]" handler.out
    stop; wait $handler
  done
}
step_shared2m() { check huge-pages huge 700 || return 0; shares shared-2M 2M 2097152 huge; huge 0; }

# backend IMAGE [OPTIONS]: serves a disk on disk.sock.
backend() { rm -f disk.sock; vhost_blk disk.sock "$@" > disk.out 2>&1 & disk=$!; until [ -S disk.sock ]; do usleep 10000; done; }
no_backend() { kill -9 $disk; wait $disk 2> /dev/null; }
sum() { cksum < $1 | cut -d ' ' -f 1; }
same_disk() { tell "echo 3 > /proc/sys/vm/drop_caches; [ \$(cksum < /dev/vda | cut -d ' ' -f 1) = $(sum disk.img) ]"; }
drive() { echo "{\"drive_id\": \"data\", \"is_root_device\": false, \"cache_type\": \"Writeback\", \"socket\": \"disk.sock\"$1}"; }
within() { limit=$1; shift; from=$(date +%s); "$@" || return 1; took=$(($(date +%s) - from)); echo "$took s"; [ $took -le $limit ]; }
no_drive='Drive config error: Unable to create the virtio block device:'
no_patch='Drive config error: Unable to patch the block device:'
# A drive whose requests never reach the monitor.
step_vhost() {
  for vmm in bloodvm firecracker; do
    dd if=/dev/urandom of=disk.img bs=1M count=32 2> /dev/null
    backend disk.img
    config 256; sed -i "s|\"drives\": \[\]|\"drives\": [$(drive '')]|" vm.json
    check $vmm-vhost-boot boot $vmm
    request GET /vm/config | tail -n 1 | sed 's/.*"drives":\(\[[^]]*\]\).*/\1/' > config.$vmm; cat config.$vmm
    check $vmm-vhost-size tell '[ $(cat /sys/block/vda/size) = 65536 ]'
    check $vmm-vhost-reads same_disk
    check $vmm-vhost-writes tell 'dd if=/dev/urandom of=/dev/vda bs=1M seek=8 count=8 conv=fsync'
    check $vmm-vhost-written same_disk
    check $vmm-vhost-many tell 'for i in 1 2 3 4; do dd if=/dev/vda of=/dev/null bs=4k skip=$((i * 1024)) count=1024 iflag=direct & done; wait'
    # The page cache goes to memory that wasn't there when the backend began.
    check $vmm-vhost-plug plug 256
    check $vmm-vhost-plugged-reads same_disk
    check $vmm-vhost-unplug plug 0
    check $vmm-vhost-balloon balloon 100
    check $vmm-vhost-deflate balloon 0
    check $vmm-vhost-still-reads same_disk
    truncate -s 48M disk.img
    check $vmm-vhost-grows is 204 PATCH /drives/data '{"drive_id": "data"}'
    check $vmm-vhost-grown tell 'usleep 200000; [ $(cat /sys/block/vda/size) = 98304 ]'
    check $vmm-vhost-no-path refused "$no_patch Block: Running method expected different backend. Please verify the request arguments." PATCH /drives/data '{"drive_id": "data", "path_on_host": "disk.img"}'
    check $vmm-vhost-pause is 204 PATCH /vm '{"state": "Paused"}'
    check $vmm-vhost-no-snapshot refused 'Create snapshot error: Cannot save the microVM state: Operation not allowed: Devices without snapshot support are present: vhost-user-block(id: data)' \
      PUT /snapshot/create '{"snapshot_path": "state", "mem_file_path": "memory"}'
    check $vmm-vhost-resume is 204 PATCH /vm '{"state": "Resumed"}'
    if [ $vmm = bloodvm ]; then
      # Firecracker's device can't be reset.
      check $vmm-vhost-rebind tell 'cd /sys/bus/virtio/drivers/virtio_blk; d=$(echo virtio*); echo $d > unbind && echo $d > bind; cd /'
      check $vmm-vhost-stopped grep stopped disk.out
      check $vmm-vhost-reads-again same_disk
    fi
    no_backend; cat disk.out
    check $vmm-vhost-dead refused "$no_patch Block: Vhost user backend error: Vhost error: vhost-user: socket is broken: Broken pipe (os error 32) Please verify the request arguments." PATCH /drives/data '{"drive_id": "data"}'
    tell 'dd if=/dev/vda of=/dev/null bs=4k count=1 iflag=direct & usleep 100000'
    check $vmm-vhost-outlives tell 'marked /tmp/fill 10'
    # A new one gets no second chance.
    backend disk.img
    check $vmm-vhost-stays-dead refused "$no_patch Block: Vhost user backend error: Vhost error:" PATCH /drives/data '{"drive_id": "data"}'
    stop; no_backend

    start $vmm --api-sock vm.sock; rm -f disk.sock
    check $vmm-vhost-nobody refused "$no_drive Vhost user backend error: Vhost-user error: Failed to connect to UDS Unix stream: No such file or directory (os error 2)" PUT /drives/data "$(drive '')"
    for extra in '"path_on_host": "disk.img"' '"is_read_only": true' '"rate_limiter": {"ops": {"size": 1, "refill_time": 1}}' '"num_queues": 1' '"discard": true'; do
      check $vmm-vhost-alone refused "$no_drive Invalid block config." PUT /drives/data "$(drive ", $extra")"
    done
    backend disk.img rude
    check $vmm-vhost-rude refused "$no_drive Vhost user backend error: Vhost-user error: Get features failed: vhost-user: socket is broken: Connection reset by peer (os error 104)" PUT /drives/data "$(drive '')"
    no_backend
    if [ $vmm = bloodvm ]; then
      # Firecracker waits for ever.
      backend disk.img silent
      check $vmm-vhost-silent within 5 refused "$no_drive Vhost user backend error: Vhost-user error: Get features failed: Connection timed out (os error 110)" PUT /drives/data "$(drive '')"
      no_backend
    fi
    # The backend decides who may write. Later drives with the same ID replace it.
    backend disk.img ro
    check $vmm-vhost-root is 204 PUT /drives/data "$(drive '' | sed 's/"is_root_device": false/"is_root_device": true/')"
    check $vmm-vhost-replaced is 204 PUT /drives/data '{"drive_id": "data", "is_root_device": true, "path_on_host": "disk.img"}'
    check $vmm-vhost-hangs-up sh -c 'usleep 100000; grep "the monitor is gone" disk.out'
    check $vmm-vhost-root-again is 204 PUT /drives/data "$(drive '' | sed 's/"is_root_device": false/"is_root_device": true/')"
    check $vmm-vhost-kernel is 204 PUT /boot-source '{"kernel_image_path": "/guest/Image", "initrd_path": "/guest/test-initrd", "boot_args": "console=ttyS0 reboot=k panic=1 quiet"}'
    check $vmm-vhost-start is 204 PUT /actions '{"action_type": "InstanceStart"}'
    check $vmm-vhost-runs answered 1
    check $vmm-vhost-read-only tell '[ $(cat /sys/block/vda/ro) = 1 ] && grep -q "root=/dev/vda ro" /proc/cmdline'
    check $vmm-vhost-reads-only same_disk
    stop; no_backend; rm -f disk.img
  done
  check vhost-config cmp config.bloodvm config.firecracker
}

[ -n "$steps" ] || steps="shared2m uffd2m probe discard shared uffd vhost"
for one in $steps; do step_$one; done
echo finished
