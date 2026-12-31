#!/bin/sh
# Compares what BloodVM and Firecracker say, and how they exit, when the command
# line or the configuration file is wrong. Both run on Linux/KVM in a nested host.
# Firecracker crashes on some mistakes; those only have to end BloodVM cleanly.
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cat > "$work/script" <<'S'
cd /tmp; head -c 1048576 /dev/zero > disk; echo '{"a": 1}' > meta; echo x > junk; : > sock.empty
# What a program says, log included, without what tells the two apart.
says() {
  rm -f /tmp/sock /tmp/v /tmp/v2
  timeout 5 "$@" < /dev/null > /tmp/out 2>&1; status=$?
  sed -E 's/^[0-9T:.-]+ \[/[/; s/BloodVM v[0-9.]+/Firecracker v1.19.0/; s/BloodVM/Firecracker/g; /^bloodvm: guest/d; /:fc_api\]/d; /API server started/d' /tmp/out; echo "exit status $status"
}
same() {
  name=$1; shift
  says bloodvm "$@" > /tmp/ours; says firecracker "$@" > /tmp/theirs
  if cmp -s /tmp/ours /tmp/theirs; then echo "ok $name"; else echo "not ok $name"; diff /tmp/theirs /tmp/ours | sed 's/^/  /'; fi
}
clean() { name=$1; shift; says bloodvm "$@" > /tmp/ours; grep -qE 'exit status (1|153)$' /tmp/ours && grep -q '^Error: ' /tmp/ours && echo "ok $name" || { echo "not ok $name"; cat /tmp/ours; }; }

same unknown-argument --nope
same stray-argument stray
same argument-without-value --id
same repeated-argument --id a --id b
same excluded-argument --seccomp-filter x --no-seccomp
same missing-argument --no-api
same bad-level --level loud
same bad-log-path --log-path /none/x
same bad-metrics-path --metrics-path /none/x
same bad-socket --api-sock /none/x
: > /tmp/taken; same taken-socket --api-sock /tmp/taken
clean bad-id --id a_b
clean bad-number --http-api-max-payload-size x
clean no-config-file --no-api --config-file /none
clean bad-metadata --api-sock /tmp/sock --metadata /tmp/junk
printf '{' > /tmp/cut; clean cut-metadata --api-sock /tmp/sock --metadata /tmp/cut
same big-metadata --api-sock /tmp/sock --metadata /tmp/meta --mmds-size-limit 3

same no-filter-file --seccomp-filter /none
same filter-is-a-folder --seccomp-filter /tmp
same filter-is-text --seccomp-filter /tmp/junk
same filter-too-large --seccomp-filter /tmp/disk
# filter NAME CATEGORY...: a file with an empty program for each, as seccompiler writes.
filter() {
  name=$1; shift; sizes=; zeros=
  for c; do sizes="$sizes\\$(printf %03o ${#c})"; zeros="$zeros\\000"; done
  tag=; [ $# -le 2 ] || tag='\000'
  { printf "\\$(printf %03o $#)$tag$sizes"; printf %s "$@"; printf "$tag$zeros"; } > /tmp/filter
  same "filter-$name" --seccomp-filter /tmp/filter --api-sock /none/x
}
filter complete vmm api vcpu
filter in-capitals VMM Api vCPU blk_worker
filter lacks-one vmm vcpu
filter knows-one-more vmm vcpu api net
filter empty
printf '\001' > /tmp/filter; same filter-cut-off --seccomp-filter /tmp/filter

echo '{"boot-source": {"kernel_image_path": "/guest/Image"}, "drives": [], "enclave": {}}' > /tmp/enclave.json
boot='"boot-source": {"kernel_image_path": "/guest/Image"}'
file() { name=$1; echo "$2" > /tmp/vm.json; same "file-$name" --no-api --config-file /tmp/vm.json; }
file not-json 'hello'
file empty ''
file unfinished '{"drives": ['
file nothing '{}'
file no-boot-source '{"drives": []}'
file no-kernel '{"drives": [], "boot-source": {}}'
file no-such-kernel '{"drives": [], "boot-source": {"kernel_image_path": "/none"}}'
file not-a-kernel '{"drives": [], "boot-source": {"kernel_image_path": "/tmp/disk"}}'
file unknown-field "{\"drives\": [], $boot, \"entropy\": {
  \"x\": 1}}"
file bad-machine "{\"drives\": [], $boot, \"machine-config\": {\"vcpu_count\": 0, \"mem_size_mib\": 128}}"
file half-machine "{\"drives\": [], \"machine-config\": {\"vcpu_count\": 2}, $boot}"
file bad-drive "{$boot, \"drives\": [{\"drive_id\": \"a\", \"is_root_device\": false, \"path_on_host\": \"/none\"}]}"
file two-roots "{$boot, \"drives\": [{\"drive_id\": \"a\", \"is_root_device\": true, \"path_on_host\": \"/tmp/disk\"}, {\"drive_id\": \"b\", \"is_root_device\": true, \"path_on_host\": \"/tmp/disk\"}]}"
file bad-mac "{\"drives\": [], $boot, \"network-interfaces\": [{\"iface_id\": \"a\", \"guest_mac\": \"zz\", \"host_dev_name\": \"tap0\"}]}"
file bad-level "{\"drives\": [], $boot, \"logger\": {\"level\": \"loud\"}}"
file bad-log-path "{\"drives\": [], $boot, \"logger\": {\"log_path\": \"/none/x\"}}"
file bad-metrics-path "{\"drives\": [], $boot, \"metrics\": {\"metrics_path\": \"/none/x\"}}"
file big-balloon "{\"drives\": [], $boot, \"balloon\": {\"amount_mib\": 1000, \"deflate_on_oom\": true}}"
file bad-mmds "{\"drives\": [], $boot, \"mmds-config\": {\"network_interfaces\": [\"a\"]}}"
file bad-pmem "{\"drives\": [], $boot, \"pmem\": [{\"id\": \"a\", \"path_on_host\": \"/none\"}]}"
file empty-pmem "{\"drives\": [], $boot, \"pmem\": [{\"id\": \"a\", \"path_on_host\": \"/tmp/sock.empty\"}]}"
drive='"drive_id": "a", "is_root_device": false, "path_on_host": "/tmp/disk"'
file shared-drive "{$boot, \"drives\": [{$drive, \"dmb_size_mib\": 2}]}"
file shared-vsock "{$boot, \"drives\": [], \"vsock\": {\"guest_cid\": 3, \"uds_path\": \"/tmp/v2\", \"dmb_size_mib\": 256}}"
file bad-shared-drive "{$boot, \"drives\": [{$drive, \"dmb_size_mib\": 1}]}"
file bad-passthrough "{$boot, \"drives\": [], \"device-passthrough\": [{\"id\": \"a\", \"sbdf\": \"x\"}]}"
file passthrough "{$boot, \"drives\": [], \"device-passthrough\": [{\"id\": \"a\", \"sbdf\": \"00:01.0\"}]}"
file bad-enclave "{$boot, \"drives\": [], \"enclave\": {\"debug_mode\": 1}}"
clean enclave --no-api --config-file /tmp/enclave.json
file bad-hotplug "{\"drives\": [], $boot, \"memory-hotplug\": {\"total_size_mib\": 1}}"
# Beside an API, the first words differ.
echo '{}' > /tmp/vm.json; same api-and-bad-file --api-sock /tmp/sock --config-file /tmp/vm.json

# logs NAME REQUEST... -- OPTIONS...: what goes to the log. Our API has no thread
# of its own, and no origin has the same file, or a line.
logs() {
  name=$1; shift; asks=
  while [ "$1" != -- ]; do asks="$asks
req $1"; shift; done; shift
  for vmm in bloodvm firecracker; do
    rm -f /tmp/sock /tmp/v /tmp/log; : > /tmp/log; sock=/tmp/sock
    $vmm --api-sock $sock --log-path /tmp/log "$@" < /dev/null > /tmp/out 2>&1 & pid=$!
    usleep 200000; . /guest/api-client; eval "$asks" > /dev/null; kill $pid; wait $pid 2>/dev/null
    sed -E 's/^[0-9T:.-]+ \[/[/; s/BloodVM v[0-9.]+/Firecracker v1.19.0/; s/:fc_api/:main/; s/(:[a-zA-Z_/]+\.(rs|blood):([0-9]+|\?))\]/:FILE:LINE]/; /API server started|Total previous API/d' /tmp/log > /tmp/$vmm.log
  done
  if cmp -s /tmp/bloodvm.log /tmp/firecracker.log; then echo "ok log-$name ($(wc -l < /tmp/bloodvm.log) lines)"; else echo "not ok log-$name"; diff /tmp/firecracker.log /tmp/bloodvm.log | sed 's/^/  /'; fi
}
good='PUT /entropy "{}"' bad='PUT /entropy "{"'
logs plain "$good" "$bad" --
logs shown "$good" "$bad" -- --show-level --show-log-origin
logs errors "$good" "$bad" -- --show-level --level Error
logs off "$good" "$bad" -- --level Off
logs warnings "PUT /vsock '{\"vsock_id\": \"a\", \"guest_cid\": 3, \"uds_path\": \"/tmp/v\"}'" "$bad" -- --show-level --level Warning
for module in firecracker firecracker::api_server firecracker::api_server_adapter firecracker::api_server::parsed vmm api_server ''; do
  logs "module-$module" "$good" "$bad" -- --module "$module"
done
logs level-resets "$good" "PUT /logger '{\"show_level\": true}'" "$good" "$bad" -- --level Error
logs module-stays "PUT /logger '{\"module\": \"firecracker::api_server::\"}'" "PUT /logger '{\"level\": \"Error\"}'" "$good" "$bad" -- --show-level
echo finished
S
tools/nested/run.sh "$work/script" 100 guest/api-client=tests/guest/api-client > "$work/out"
grep -vE '^ok' "$work/out" || true
echo "$(grep -c '^ok' "$work/out") ok"
grep -q '^finished' "$work/out" && ! grep -q '^not ok' "$work/out" && echo PASS || { echo FAIL; exit 1; }
