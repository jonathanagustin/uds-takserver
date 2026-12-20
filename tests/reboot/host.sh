#!/usr/bin/env bash
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
umask 077
dir="$(mktemp -d)"
pid=''
cleanup() {
  if [[ -n "${pid}" ]]; then kill "${pid}" 2>/dev/null || true; wait "${pid}" || true; fi
  rm -rf -- "${dir}"
}
trap cleanup EXIT
git archive HEAD | gzip > "${dir}/source.gz"
cp -L "$(command -v uds)" "${dir}/uds"
cp -L "$(mise which k3d)" "${dir}/k3d"
cd "${dir}"
curl -fsSL --retry 3 https://cloud-images.ubuntu.com/noble/20261215/noble-server-cloudimg-amd64.img -o disk
echo '8b30889c4dd7210ebb9a875fb57ea0a678064afcbeea2c73fc921352dacf8757  disk' | sha256sum -c -
qemu-img resize -f qcow2 disk 68G
ssh-keygen -q -t ed25519 -N '' -f key
cat > user-data <<DATA
#cloud-config
ssh_authorized_keys:
  - $(cat key.pub)
DATA
echo 'instance-id: tak-reboot' > meta-data
cloud-localds seed.img user-data meta-data
qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 12288 -display none -serial file:console \
  -drive file=disk,format=qcow2,if=virtio -drive file=seed.img,format=raw,if=virtio \
  -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2222-:22 &
pid=$!
remote() {
  ssh -p 2222 -i key -o UserKnownHostsFile=known_hosts -o StrictHostKeyChecking=accept-new \
    -o ConnectTimeout=5 -o BatchMode=yes ubuntu@127.0.0.1 "$@"
}
boot() {
  local previous="$1" id
  for _ in {1..90}; do
    kill -0 "${pid}"
    if id="$(remote cat /proc/sys/kernel/random/boot_id 2>/dev/null)" && [[ -n "${id}" && "${id}" != "${previous}" ]]; then
      echo "${id}"
      return
    fi
    sleep 3
  done
  echo 'Guest boot ID did not become available or change' >&2
  return 1
}
first="$(boot '')"
remote 'cloud-init status --wait'
tar cf - source.gz uds k3d | remote 'tar xf - && sudo install -m755 uds k3d /usr/local/bin/ && mkdir repo && tar xzf source.gz -C repo'
remote 'cd repo && sudo bash tests/reboot/guest.sh before'
remote 'sudo systemctl reboot --no-block' || true
second="$(boot "${first}")"
echo "Linux guest boot ID changed from ${first} to ${second}"
remote 'cd repo && sudo bash tests/reboot/guest.sh after'
if [[ "${QUALIFY:-false}" == true ]]; then
  probe_status=0
  remote 'cd repo && sudo bash tests/reboot/qualify.sh' || probe_status=$?
  remote 'sudo cat /root/reboot-check/cot.dump' >cot.dump
  remote 'sudo cat /root/reboot-check/marker' >marker
  remote 'sudo cat /root/reboot-check/source-uid' >source-uid
  remote 'sudo systemctl poweroff --no-block' || true
  wait "${pid}"
  pid=''
  tar xzf source.gz tests/reboot/recover.sh
  bash tests/reboot/recover.sh
  exit "${probe_status}"
fi
