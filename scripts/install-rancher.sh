#!/usr/bin/env bash
# Install Rancher (Kubernetes management UI) on this server's k3s cluster,
# following the official Helm install: cert-manager, then the Rancher chart in
# the namespace cattle-system, exposed through k3s's Traefik ingress on 443.
#
# Usage:
#   sudo ./scripts/install-rancher.sh
#
# Options (environment variables):
#   RANCHER_HOSTNAME  Name browsers use (default: rancher.<server-ip>.sslip.io,
#                     which public DNS resolves to <server-ip>)
#   RANCHER_REPO      Chart channel: stable (default) or latest
#   RANCHER_VERSION   Chart version to pin, e.g. 2.16.0 (default: newest in the channel)
#   FORCE=1           Install even when little memory is available
#
# Rancher's documented minimum for its node is 4 vCPU and 16 GB RAM. It adds
# about 1.5 to 2 GB of memory use (Rancher, its webhook, Fleet, cert-manager).
# Running it again upgrades the installation in place.
set -Eeuo pipefail

log() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

if [[ -z "${KUBECONFIG:-}" && -r /etc/rancher/k3s/k3s.yaml ]]; then
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
fi
command -v kubectl >/dev/null || die "kubectl not found (install k3s first)."
kubectl cluster-info >/dev/null || die "Cannot reach the cluster; run with sudo, or set KUBECONFIG."

RANCHER_REPO="${RANCHER_REPO:-stable}"
[[ "${RANCHER_REPO}" == "stable" || "${RANCHER_REPO}" == "latest" ]] \
    || die "RANCHER_REPO must be stable or latest."
server_ip="$(hostname -I | awk '{print $1}')"
RANCHER_HOSTNAME="${RANCHER_HOSTNAME:-rancher.${server_ip}.sslip.io}"

log "Checks"
echo "Kubernetes server version: $(kubectl version -o json | sed -n 's/.*"gitVersion": *"\([^"]*\)".*/\1/p' | tail -1)"
echo "(Rancher 2.16 supports Kubernetes 1.35 to 1.37; Helm stops if the chart does not support this one.)"
available_mib=$(( $(awk '/^MemAvailable:/ {print $2}' /proc/meminfo) / 1024 ))
echo "Memory available: ${available_mib} MiB; CPUs: $(nproc)"
if (( available_mib < 2560 )) && [[ "${FORCE:-0}" != "1" ]]; then
    die "Rancher needs about 2 GB more memory and only ${available_mib} MiB is available.
Free some (for example: kubectl -n odoo18 scale deploy metabase --replicas=0), add RAM,
or run again with FORCE=1 to install anyway (pods may slow down or restart)."
fi

if ! command -v helm >/dev/null; then
    log "Installing Helm 3"
    installer="$(mktemp)"
    trap 'rm -f "${installer}"' EXIT
    curl -fsSL -o "${installer}" https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3
    bash "${installer}"
fi
helm version --short

log "Helm repositories"
helm repo add jetstack https://charts.jetstack.io --force-update >/dev/null
helm repo add "rancher-${RANCHER_REPO}" "https://releases.rancher.com/server-charts/${RANCHER_REPO}" --force-update >/dev/null
helm repo update >/dev/null

log "cert-manager (issues Rancher's TLS certificate)"
helm upgrade --install cert-manager jetstack/cert-manager \
    --namespace cert-manager --create-namespace \
    --set crds.enabled=true \
    --wait --timeout 10m
kubectl get pods -n cert-manager

log "Rancher at https://${RANCHER_HOSTNAME}"
kubectl create namespace cattle-system --dry-run=client -o yaml | kubectl apply -f -
version_args=()
[[ -n "${RANCHER_VERSION:-}" ]] && version_args=(--version "${RANCHER_VERSION}")
# One replica: there is one node. No bootstrapPassword: the chart generates
# a random one and keeps it in the Secret bootstrap-secret.
helm upgrade --install rancher "rancher-${RANCHER_REPO}/rancher" \
    --namespace cattle-system \
    "${version_args[@]}" \
    --set hostname="${RANCHER_HOSTNAME}" \
    --set replicas=1 \
    --set ingress.ingressClassName=traefik \
    --set resources.requests.cpu=250m \
    --set resources.requests.memory=1Gi
kubectl -n cattle-system rollout status deploy/rancher --timeout=1200s

if command -v ufw >/dev/null 2>&1 && ufw status | grep -q 'Status: active'; then
    log "Opening firewall ports 80 and 443 (Traefik ingress)"
    ufw allow 80/tcp
    ufw allow 443/tcp
fi

kubectl get pods -n cattle-system
log "Rancher is available at https://${RANCHER_HOSTNAME} (self-signed certificate; the browser warns once)."
log "First login password (you are asked to set a new one):"
log "  kubectl get secret -n cattle-system bootstrap-secret -o go-template='{{.data.bootstrapPassword|base64decode}}{{\"\\n\"}}'"
exit 0
