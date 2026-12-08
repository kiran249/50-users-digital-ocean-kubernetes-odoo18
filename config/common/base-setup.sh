#!/usr/bin/env bash
# Base setup run once on EVERY droplet (docs/03-prepare-servers.md, step 3.4).
#   sudo HOSTNAME_SET=uat-k8s-cp01 ./base-setup.sh
# Does: hostname, time zone, updates, basic tools, node-exporter on the
# private address (for Prometheus), the internal CA (if present next to
# this script as uat-ca.crt), and mounts the block storage volume if one is
# attached (DATA_MOUNT=/path).
set -Eeuo pipefail

HOSTNAME_SET="${HOSTNAME_SET:?set HOSTNAME_SET to this droplet name, e.g. uat-k8s-cp01}"
TIMEZONE="${TIMEZONE:-Etc/UTC}"
DATA_MOUNT="${DATA_MOUNT:-}"
here="$(cd "$(dirname "$0")" && pwd)"

[[ ${EUID} -eq 0 ]] || { echo "Run as root."; exit 1; }

echo "==> Waiting for cloud-init (first boot)"
cloud-init status --wait >/dev/null 2>&1 || true

echo "==> Hostname ${HOSTNAME_SET}, time zone ${TIMEZONE}"
hostnamectl set-hostname "${HOSTNAME_SET}"
timedatectl set-timezone "${TIMEZONE}"

echo "==> Updates and base packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get -y upgrade
apt-get install -y ca-certificates curl gnupg jq rsync chrony unattended-upgrades \
    prometheus-node-exporter htop iotop net-tools
printf 'Unattended-Upgrade::Automatic-Reboot "false";\n' > /etc/apt/apt.conf.d/52-no-auto-reboot

echo "==> Journald limited to 1 GB"
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=1G\n' > /etc/systemd/journald.conf.d/size.conf
systemctl restart systemd-journald

echo "==> node-exporter on the private address only"
private_ip="$(getent hosts "${HOSTNAME_SET}" | awk '{print $1; exit}')"
[[ -n "${private_ip}" && "${private_ip}" != 127.* ]] || { echo "${HOSTNAME_SET} must resolve to its private IP: do docs/03-prepare-servers.md step 3.3 first."; exit 1; }
printf 'ARGS="--web.listen-address=%s:9100 --collector.systemd --collector.textfile.directory=/var/lib/prometheus/node-exporter"\n' "${private_ip}" \
    > /etc/default/prometheus-node-exporter
mkdir -p /var/lib/prometheus/node-exporter
systemctl enable prometheus-node-exporter
systemctl restart prometheus-node-exporter

if [[ -f "${here}/uat-ca.crt" ]]; then
    echo "==> Trusting the internal CA"
    install -m 0644 "${here}/uat-ca.crt" /usr/local/share/ca-certificates/uat-ca.crt
    update-ca-certificates
fi

if [[ -n "${DATA_MOUNT}" ]]; then
    echo "==> Mounting the block storage volume at ${DATA_MOUNT}"
    dev="$(find /dev/disk/by-id -name 'scsi-0DO_Volume_*' 2>/dev/null | sort | head -n 1)"
    [[ -n "${dev}" ]] || { echo "No volume attached to this droplet."; exit 1; }
    # DigitalOcean formats the volume when "Automatically format & mount" is
    # chosen; format only if it has no filesystem at all.
    blkid "${dev}" >/dev/null 2>&1 || mkfs.ext4 -F "${dev}"
    mkdir -p "${DATA_MOUNT}"
    # Remove DigitalOcean's own /mnt/<volume> auto-mount, use ours instead.
    sed -i '\|/dev/disk/by-id/scsi-0DO_Volume_|d' /etc/fstab
    findmnt -rno TARGET "$(readlink -f "${dev}")" | while read -r target; do
        umount "${target}"
    done
    echo "${dev} ${DATA_MOUNT} ext4 defaults,nofail,discard,noatime 0 2" >> /etc/fstab
    systemctl daemon-reload
    mount "${DATA_MOUNT}"
    df -h "${DATA_MOUNT}"
fi

echo "==> Done on ${HOSTNAME_SET}"
