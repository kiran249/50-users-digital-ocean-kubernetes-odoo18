#!/usr/bin/env bash
# Installs Docker Engine and Docker Compose from Docker's own repository.
# Used on uat-harbor-01, uat-rancher-01, uat-jenkins-01 and uat-monitor-01.
#   /opt/odoo-uat/config/common/install-docker.sh
set -Eeuo pipefail
[[ ${EUID} -eq 0 ]] || { echo "Run as root."; exit 1; }

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
# shellcheck disable=SC1091
codename="$(. /etc/os-release && echo "${VERSION_CODENAME}")"
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${codename} stable" \
    > /etc/apt/sources.list.d/docker.list
apt-get update -y
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker
docker version --format 'Docker {{.Server.Version}} is running.'
