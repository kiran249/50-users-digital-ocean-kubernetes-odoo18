# Odoo 18 UAT on DigitalOcean: 50 concurrent users, step by step

This repository sets up an Odoo 18 **UAT** environment for 50 concurrent users on
13 DigitalOcean droplets. Every server is created by hand in the DigitalOcean
control panel and configured with copy-paste commands. There is no Terraform
and no Ansible: each step says which droplet to log in to and what to run.

The finished environment has:

- **Kubernetes:** RKE2 with 3 control planes and 2 workers. It runs Odoo
  (2 pods), Metabase, Keycloak (single sign-on) and WSO2 API Manager.
- **PostgreSQL 16** on its own droplet.
- **Edge:** WireGuard VPN for administrators, and an HAProxy load balancer
  for the public websites, with Let's Encrypt certificates.
- **Tools:** Rancher (cluster UI), Jenkins (build and deploy custom Odoo
  modules), Harbor (private image registry).
- **Monitoring:** Prometheus, Grafana, Alertmanager.
- **Backups:** a backup droplet that keeps nightly copies of the database,
  the filestore and the servers.

---

## Contents

1. [Architecture](#1-architecture)
2. [Before you start](#2-before-you-start)
3. [Create the droplets in DigitalOcean](#3-create-the-droplets-in-digitalocean)
4. [Base setup of every droplet](#4-base-setup-of-every-droplet)
5. [VPN (UAT-VPN-01) and the internal CA](#5-vpn-uat-vpn-01-and-the-internal-ca)
6. [Load balancer (UAT-LB-01)](#6-load-balancer-uat-lb-01)
7. [PostgreSQL (UAT-PGSQL-01)](#7-postgresql-uat-pgsql-01)
8. [Harbor registry (UAT-HARBOR-01)](#8-harbor-registry-uat-harbor-01)
9. [Kubernetes with RKE2 (CP01-03, WK01-02)](#9-kubernetes-with-rke2-cp01-03-wk01-02)
10. [Cluster add-ons: Traefik, cert-manager, Longhorn](#10-cluster-add-ons-traefik-cert-manager-longhorn)
11. [Rancher (UAT-RANCHER-01)](#11-rancher-uat-rancher-01)
12. [Applications: Odoo, Metabase, Keycloak, WSO2](#12-applications-odoo-metabase-keycloak-wso2)
13. [Jenkins (UAT-JENKINS-01) and the first Odoo database](#13-jenkins-uat-jenkins-01-and-the-first-odoo-database)
14. [Monitoring (UAT-MONITOR-01)](#14-monitoring-uat-monitor-01)
15. [Backups (UAT-BACKUP-01)](#15-backups-uat-backup-01)
16. [Final checklist](#16-final-checklist)
17. [Daily use: the Jenkins pipeline](#17-daily-use-the-jenkins-pipeline)
18. [Restore an earlier build (rollback)](#18-restore-an-earlier-build-rollback)
19. [Disaster recovery from UAT-BACKUP-01](#19-disaster-recovery-from-uat-backup-01)
20. [Components in detail](#20-components-in-detail)
21. [Troubleshooting and notes](#21-troubleshooting-and-notes)

---

## 1. Architecture

```
                         Internet
                  ┌─────────┴──────────┐
     UDP 51820 + SSH (admins)     TCP 80/443 (users)
                  │                    │
          ┌───────▼──────┐     ┌───────▼──────┐
          │  UAT-VPN-01  │     │  UAT-LB-01   │  HAProxy
          │  WireGuard   │     │  :80 → https │
          │  dnsmasq     │     │  :443 → TCP passthrough, PROXY protocol
          └───────┬──────┘     └───────┬──────┘
   ───────────────┴──── VPC 10.110.0.0/20 (private network) ──────────────────────
          │                    │ :6443 / :9345 (Kubernetes API, RKE2 join)
          │        ┌───────────▼──────────────┐
          │        │ UAT-K8S-CP01/02/03       │  RKE2 servers + etcd
          │        └───────────┬──────────────┘
          │        ┌───────────▼──────────────┐  NodePort 30080/30443
          │        │ UAT-K8S-WK01 / WK02      │  Traefik → Odoo ×2, Metabase,
          │        │ 200 GB volume each       │  Keycloak, WSO2 (Longhorn storage)
          │        └───────────┬──────────────┘
          │                    │ 5432
          │        ┌───────────▼──────────────┐
          │        │ UAT-PGSQL-01  PostgreSQL │  200 GB volume
          │        └──────────────────────────┘
          │   UAT-RANCHER-01   UAT-JENKINS-01   UAT-HARBOR-01 (250 GB)
          │   UAT-MONITOR-01 (100 GB)           UAT-BACKUP-01 (500 GB)
```

### Servers

| # | Server | Droplet | vCPU | RAM | Disk | Volume | $/month | What runs on it |
|---|--------|---------|-----:|----:|-----:|-------:|--------:|-----------------|
| 1 | UAT-VPN-01 | Basic Regular | 1 | 2 GB | 50 GB | – | 12 | WireGuard VPN, dnsmasq, SSH jump host |
| 2 | UAT-LB-01 | Basic Regular | 2 | 4 GB | 80 GB | – | 24 | HAProxy: public 80/443, Kubernetes API |
| 3 | UAT-K8S-CP01 | Basic Regular | 2 | 4 GB | 80 GB | – | 24 | RKE2 server (control plane + etcd) |
| 4 | UAT-K8S-CP02 | Basic Regular | 2 | 4 GB | 80 GB | – | 24 | RKE2 server (see note) |
| 5 | UAT-K8S-CP03 | Basic Regular | 2 | 4 GB | 80 GB | – | 24 | RKE2 server |
| 6 | UAT-K8S-WK01 | General Purpose | 4 | 16 GB | 50 GB | 200 GB | 146 | RKE2 agent: apps, Longhorn |
| 7 | UAT-K8S-WK02 | General Purpose | 4 | 16 GB | 50 GB | 200 GB | 146 | RKE2 agent: apps, Longhorn |
| 8 | UAT-PGSQL-01 | General Purpose | 4 | 16 GB | 50 GB | 200 GB | 146 | PostgreSQL 16, postgres-exporter |
| 9 | UAT-RANCHER-01 | Basic Regular | 4 | 8 GB | 160 GB | – | 48 | Rancher (Docker) |
| 10 | UAT-JENKINS-01 | Basic Regular | 4 | 8 GB | 160 GB | – | 48 | Jenkins, Docker builds, kubectl |
| 11 | UAT-HARBOR-01 | Basic Regular | 2 | 4 GB | 80 GB | 250 GB | 49 | Harbor registry |
| 12 | UAT-MONITOR-01 | Basic Regular | 4 | 8 GB | 160 GB | 100 GB | 58 | Prometheus, Alertmanager, Grafana, blackbox |
| 13 | UAT-BACKUP-01 | Basic Regular | 2 | 4 GB | 80 GB | 500 GB | 74 | Nightly backups |
| | **Total** | **13 droplets** | **37** | **98 GB** | **1,160 GB** | **1,450 GB** | **$823** | |

**Control planes (CP02 is marked "optional").** etcd needs a majority of
its members to keep working. With 3 control planes, one can fail and the
cluster keeps running. With 2, either failure stops the cluster, which is
worse than 1. So use **3**, or use **1** and save $48 a month (no
control-plane redundancy). With 1, skip every step for cp02 and cp03 and
delete their lines in `config/lb/haproxy.cfg`,
`config/monitoring/prometheus/targets/nodes.yml` and
`config/backup/uat-backup.env`.

**Sizing for 50 concurrent users.** Odoo runs as 2 pods with 5 workers
each, so 10 HTTP workers in total. The usual rule of thumb is one worker
per 6 concurrent users. Each pod also has 1 cron thread and the websocket
(gevent) process. PostgreSQL gets 4 vCPU and 16 GB to itself, tuned in
`config/postgres/90-odoo-uat.conf`. Each worker droplet has room for one
Odoo pod (3 GB requested, 8 GB limit) plus Metabase, Keycloak or WSO2.

### Names and addresses

| Name | Where | Who uses it |
|------|-------|-------------|
| `https://odoo.uat.example.com` | Load balancer → Traefik → Odoo | Users |
| `https://sso.uat.example.com` | Load balancer → Keycloak | Users (login) |
| `https://bi.uat.example.com` | Load balancer → Metabase | Users (reports) |
| `https://apim.uat.example.com` | Load balancer → WSO2 portals | API publishers/consumers |
| `https://api.uat.example.com` | Load balancer → WSO2 gateway | API clients |
| `https://rancher.uat.internal` | UAT-RANCHER-01 | Admins, over the VPN |
| `http://jenkins.uat.internal:8080` | UAT-JENKINS-01 | Admins, over the VPN |
| `https://harbor.uat.internal` | UAT-HARBOR-01 | Admins (VPN), Jenkins, Kubernetes |
| `http://grafana.uat.internal:3000` | UAT-MONITOR-01 | Admins, over the VPN |
| `db.uat.internal:5432` | UAT-PGSQL-01 | Apps, Jenkins, backups |
| `k8s-api.uat.internal:6443` | UAT-LB-01 → control planes | kubectl, Jenkins, Prometheus |

`uat.example.com` stands for **your** domain everywhere in this guide and
in the repository. Step 12.1 replaces it in the files. The `*.uat.internal`
names come from `/etc/hosts` on every droplet, and from dnsmasq on the VPN
for your laptop.

### Network rules

Only two droplets accept traffic from the internet:

- **UAT-VPN-01:** UDP 51820 (WireGuard) from anywhere, and TCP 22 (SSH)
  only from your office or home IP.
- **UAT-LB-01:** TCP 80 and 443 from anywhere.

Every droplet accepts any traffic from the VPC (`10.110.0.0/20`).
Administrators reach the internal tools through WireGuard.

### Repository layout

```
config/common/      /etc/hosts block for all droplets, base-setup.sh
config/vpn/         WireGuard server and client templates, dnsmasq
config/lb/          haproxy.cfg
config/postgres/    tuning, pg_hba.conf, roles and databases (SQL)
config/rke2/        RKE2 configs (first server, joining servers, workers), registries.yaml,
                    manifests/ (Traefik, cert-manager, Longhorn, installed by RKE2)
config/monitoring/  docker-compose.yml, Prometheus (targets, alerts), Alertmanager, blackbox,
                    Grafana provisioning and dashboard
config/backup/      uat-backup.sh, its settings and cron entry
k8s/                Kubernetes manifests: Odoo, Metabase, Keycloak (+ realm), WSO2, ingresses,
                    certificate issuers, external PostgreSQL, monitoring/backup access
custom-addons/      Odoo modules (just_todo, tbip_one2many_searchable, dummy_test_module,
                    tbip_metabase_api, tbip_keycloak_sso)
docker/Dockerfile   Custom Odoo image (odoo:18.0 + custom-addons)
ci/                 Steps the Jenkinsfile runs (build, push, backup, install/upgrade, rollout, restore)
Jenkinsfile         Pipeline: INSTALL / UPGRADE modules, or RESTORE an earlier build
```

---

## 2. Before you start

You need:

- A DigitalOcean account that can create 13 droplets. New accounts have a
  lower droplet limit: ask support to raise it.
- A domain whose DNS you can edit. You will add 5 records.
- A laptop with an SSH client (macOS, Linux, or Windows with Git Bash or
  WSL), the WireGuard app, and `git`.
- An SSH key pair. If you don't have one, create it with
  `ssh-keygen -t ed25519`.

### Password sheet

Create these values before you start and keep them in a password manager.
Hex strings are used because they need no escaping anywhere.

```bash
openssl rand -hex 24
```

| Name in this guide | Used for |
|--------------------|----------|
| `<RKE2_TOKEN>` | Joining nodes to the Kubernetes cluster |
| `<PG_ODOO_PASSWORD>` | PostgreSQL role `odoo` |
| `<PG_METABASE_PASSWORD>` | PostgreSQL role `metabase` |
| `<PG_KEYCLOAK_PASSWORD>` | PostgreSQL role `keycloak` |
| `<PG_WSO2_PASSWORD>` | PostgreSQL role `wso2am` |
| `<PG_MONITORING_PASSWORD>` | PostgreSQL role `monitoring` (statistics only) |
| `<PG_BACKUP_PASSWORD>` | PostgreSQL role `backup` (read-only) |
| `<ODOO_MASTER_PASSWORD>` | Odoo's master (database manager) password |
| `<METABASE_ENCRYPTION_KEY>` | Encrypts Metabase's saved connections. **Never change it later** |
| `<KEYCLOAK_ADMIN_PASSWORD>` | Keycloak bootstrap admin |
| `<GRAFANA_CLIENT_SECRET>` | Keycloak client `grafana` |
| `<WSO2_CLIENT_SECRET>` | Keycloak client `wso2-apim` |
| `<WSO2_ADMIN_PASSWORD>` | WSO2 `admin` |
| `<RANCHER_BOOTSTRAP_PASSWORD>` | Rancher's first login |
| `<GRAFANA_ADMIN_PASSWORD>` | Grafana `admin` |
| `<HARBOR_ADMIN_PASSWORD>`, `<HARBOR_DB_PASSWORD>` | Harbor |
| `<HARBOR_CI_PASSWORD>`, `<HARBOR_PULL_PASSWORD>` | Harbor users `ci` (Jenkins) and `k8s-pull` (cluster) |

Harbor requires upper-case and lower-case letters and digits, so for the
four Harbor passwords append `Aa1` to the hex string, e.g.
`$(openssl rand -hex 12)Aa1`.

### Conventions

- `root@uat-xxx:~#` blocks run on that droplet as root.
- `laptop$` blocks run on your computer.
- The repository is cloned to `/opt/odoo-uat` on each droplet in step 4.2.
- Replace every `<...>` placeholder with your real value.

---

## 3. Create the droplets in DigitalOcean

All of this is done in the control panel at https://cloud.digitalocean.com.
Pick **one region** (e.g. `BLR1`, `FRA1`, `NYC3`, `SGP1`) and use it for
everything.

### 3.1 Project

**Projects → New Project**, name `Odoo UAT`, purpose *Web Application*,
environment *Staging*. Create everything below inside it.

### 3.2 VPC (private network)

**Networking → VPC → Create VPC network**:

- Region: your region
- IP range: **Configure my own**, `10.110.0.0/20`
- Name: `uat-vpc`

If you choose another range, replace `10.110.0.0/20` in
`config/postgres/pg_hba.conf`, `config/rke2/manifests/traefik.yaml` and
`config/vpn/*`. The range must not overlap `10.8.0.0/24` (VPN),
`10.42.0.0/16` or `10.43.0.0/16` (Kubernetes).

### 3.3 SSH key

**Settings → Security → SSH Keys → Add SSH Key**: paste your public key
(`~/.ssh/id_ed25519.pub`), name it `uat-admin`.

### 3.4 Droplets

Create each droplet with **Create → Droplets**, using the same settings for
all of them:

- Region: your region. VPC: `uat-vpc`.
- Image: **Ubuntu 24.04 (LTS) x64**.
- Authentication: **SSH Key** `uat-admin`.
- Additional options: tick **Monitoring** (DigitalOcean's free metrics
  agent). Leave IPv6 off.
- Tags: `uat`, plus the role tag below. The firewalls in 3.6 use the tags.
- Hostname: the name below, in lower case.

| Hostname | Plan | Size | Volume (Add volume during creation) | Tags |
|----------|------|------|------------------------------------|------|
| `uat-vpn-01` | Basic, Regular | 1 vCPU / 2 GB / 50 GB ($12) | – | `uat`, `uat-vpn` |
| `uat-lb-01` | Basic, Regular | 2 vCPU / 4 GB / 80 GB ($24) | – | `uat`, `uat-lb` |
| `uat-k8s-cp01` | Basic, Regular | 2 vCPU / 4 GB / 80 GB ($24) | – | `uat`, `uat-k8s` |
| `uat-k8s-cp02` | Basic, Regular | 2 vCPU / 4 GB / 80 GB ($24) | – | `uat`, `uat-k8s` |
| `uat-k8s-cp03` | Basic, Regular | 2 vCPU / 4 GB / 80 GB ($24) | – | `uat`, `uat-k8s` |
| `uat-k8s-wk01` | General Purpose | 4 vCPU / 16 GB / 50 GB ($126) | 200 GB, `uat-k8s-wk01-data` | `uat`, `uat-k8s` |
| `uat-k8s-wk02` | General Purpose | 4 vCPU / 16 GB / 50 GB ($126) | 200 GB, `uat-k8s-wk02-data` | `uat`, `uat-k8s` |
| `uat-pgsql-01` | General Purpose | 4 vCPU / 16 GB / 50 GB ($126) | 200 GB, `uat-pgsql-01-data` | `uat`, `uat-db` |
| `uat-rancher-01` | Basic, Regular | 4 vCPU / 8 GB / 160 GB ($48) | – | `uat`, `uat-tools` |
| `uat-jenkins-01` | Basic, Regular | 4 vCPU / 8 GB / 160 GB ($48) | – | `uat`, `uat-tools` |
| `uat-harbor-01` | Basic, Regular | 2 vCPU / 4 GB / 80 GB ($24) | 250 GB, `uat-harbor-01-data` | `uat`, `uat-tools` |
| `uat-monitor-01` | Basic, Regular | 4 vCPU / 8 GB / 160 GB ($48) | 100 GB, `uat-monitor-01-data` | `uat`, `uat-tools` |
| `uat-backup-01` | Basic, Regular | 2 vCPU / 4 GB / 80 GB ($24) | 500 GB, `uat-backup-01-data` | `uat`, `uat-tools` |

For each volume, choose **Automatically Format & Mount** with **Ext4**.
Step 4.4 moves it from `/mnt/...` to its final mount point. A volume can
also be added later under **Volumes → Create Volume**, attached to the
droplet.

Optional: **Backups** (DigitalOcean weekly images) adds 20% to each
droplet's price and is not in the cost table. Step 15 backs up the data
itself.

When all droplets exist, write down each droplet's **private IP** (droplet
page → *Networking*). You need them in step 4.3.

### 3.5 Reserved IPs (stable public addresses)

**Networking → Reserved IPs**: create two, one assigned to `uat-vpn-01`
and one to `uat-lb-01`. A reserved IP stays the same if a droplet is
rebuilt, so your DNS records and VPN client files keep working. Write
them down as `<VPN_RESERVED_IP>` and `<LB_RESERVED_IP>`.

### 3.6 Cloud firewalls

**Networking → Firewalls → Create Firewall**, three of them:

1. **`uat-internal`**, applied to tag `uat`:
   - Inbound: *All TCP*, *All UDP* and *ICMP* from `10.110.0.0/20`.
   - Delete the default SSH-from-anywhere rule.
   - Outbound: keep the defaults (all traffic allowed).
2. **`uat-vpn-public`**, applied to tag `uat-vpn`:
   - Inbound: *SSH* (TCP 22) from your office/home public IP only
     (e.g. `203.0.113.10/32`).
   - Inbound: *Custom* UDP 51820 from *All IPv4* and *All IPv6*.
3. **`uat-lb-public`**, applied to tag `uat-lb`:
   - Inbound: *HTTP* (TCP 80) and *HTTPS* (TCP 443) from *All IPv4* and
     *All IPv6*.

A droplet gets the rules of every firewall that matches one of its tags.
Nothing else is reachable from the internet. Check this later from your
laptop: `ssh root@<any other droplet's public IP>` must time out.

### 3.7 Public DNS records

At your DNS provider (or **Networking → Domains** if the domain is in
DigitalOcean), create five **A** records pointing to `<LB_RESERVED_IP>`:

```
odoo.uat.example.com   A  <LB_RESERVED_IP>
sso.uat.example.com    A  <LB_RESERVED_IP>
bi.uat.example.com     A  <LB_RESERVED_IP>
apim.uat.example.com   A  <LB_RESERVED_IP>
api.uat.example.com    A  <LB_RESERVED_IP>
```

Let's Encrypt (step 12) checks these names, so create them now. They have
time to propagate while you work through the next steps.

---

## 4. Base setup of every droplet

### 4.1 SSH access through the VPN droplet

Only `uat-vpn-01` accepts SSH from the internet. Every other droplet is
reached by jumping through it. On your laptop, add this to `~/.ssh/config`,
with the private IPs from 3.4:

```
Host uat-vpn-01
    HostName <VPN_RESERVED_IP>
    User root
    ForwardAgent no

Host uat-lb-01
    HostName 10.110.0.3
Host uat-k8s-cp01
    HostName 10.110.0.4
Host uat-k8s-cp02
    HostName 10.110.0.5
Host uat-k8s-cp03
    HostName 10.110.0.6
Host uat-k8s-wk01
    HostName 10.110.0.7
Host uat-k8s-wk02
    HostName 10.110.0.8
Host uat-pgsql-01
    HostName 10.110.0.9
Host uat-rancher-01
    HostName 10.110.0.10
Host uat-jenkins-01
    HostName 10.110.0.11
Host uat-harbor-01
    HostName 10.110.0.12
Host uat-monitor-01
    HostName 10.110.0.13
Host uat-backup-01
    HostName 10.110.0.14

Host uat-* !uat-vpn-01
    User root
    ProxyJump uat-vpn-01
```

Test it:

```bash
ssh uat-vpn-01 hostname
```
```bash
ssh uat-pgsql-01 hostname
```

Answer `yes` to each new host key. Later, once WireGuard is up (step 5),
you can also SSH directly to the private IPs.

### 4.2 Clone this repository on every droplet

The config files are read from the repository, so clone it on each
droplet. This loop runs from your laptop:

```bash
for h in uat-vpn-01 uat-lb-01 uat-k8s-cp01 uat-k8s-cp02 uat-k8s-cp03 uat-k8s-wk01 uat-k8s-wk02 \
         uat-pgsql-01 uat-rancher-01 uat-jenkins-01 uat-harbor-01 uat-monitor-01 uat-backup-01; do
  ssh "$h" 'apt-get update -qq && apt-get install -y -qq git >/dev/null &&
            git clone -q https://github.com/kiran249/50-users-digital-ocean-kubernetes-odoo18.git /opt/odoo-uat &&
            echo "$(hostname): ok"'
done
```

If the repository is private, use
`https://<github-user>:<token>@github.com/...` with a read-only
fine-grained token, or copy it with `scp -r`.

### 4.3 The `/etc/hosts` block

On your laptop, open `config/common/hosts` in your copy of the repository
and replace the `10.110.0.x` addresses with the real private IPs. Then
append it to `/etc/hosts` on every droplet:

```bash
for h in uat-vpn-01 uat-lb-01 uat-k8s-cp01 uat-k8s-cp02 uat-k8s-cp03 uat-k8s-wk01 uat-k8s-wk02 \
         uat-pgsql-01 uat-rancher-01 uat-jenkins-01 uat-harbor-01 uat-monitor-01 uat-backup-01; do
  scp config/common/hosts "$h":/tmp/uat-hosts &&
  ssh "$h" 'sed -i "/BEGIN uat droplets/,/END uat droplets/d" /etc/hosts && cat /tmp/uat-hosts >> /etc/hosts && getent hosts db.uat.internal'
done
```

Every line must print `db.uat.internal` with the PostgreSQL droplet's
private IP. Run the same loop again whenever an address changes.

### 4.4 Base setup script

`config/common/base-setup.sh` does the following:

- sets the hostname and time zone,
- installs updates and basic tools,
- turns on automatic security updates (without automatic reboots),
- runs node-exporter on the private address, for Prometheus,
- mounts the block volume at its final place, if the droplet has one.

Run it on each droplet. `DATA_MOUNT` is given only where the droplet has a
volume:

| Droplet | Command |
|---------|---------|
| uat-vpn-01, uat-lb-01, uat-k8s-cp01/02/03, uat-rancher-01, uat-jenkins-01 | `HOSTNAME_SET=<name> /opt/odoo-uat/config/common/base-setup.sh` |
| uat-k8s-wk01, uat-k8s-wk02 | `HOSTNAME_SET=<name> DATA_MOUNT=/var/lib/longhorn /opt/odoo-uat/config/common/base-setup.sh` |
| uat-pgsql-01 | `HOSTNAME_SET=uat-pgsql-01 DATA_MOUNT=/var/lib/postgresql /opt/odoo-uat/config/common/base-setup.sh` |
| uat-harbor-01 | `HOSTNAME_SET=uat-harbor-01 DATA_MOUNT=/data /opt/odoo-uat/config/common/base-setup.sh` |
| uat-monitor-01 | `HOSTNAME_SET=uat-monitor-01 DATA_MOUNT=/srv/monitoring /opt/odoo-uat/config/common/base-setup.sh` |
| uat-backup-01 | `HOSTNAME_SET=uat-backup-01 DATA_MOUNT=/backup /opt/odoo-uat/config/common/base-setup.sh` |

For example:

```bash
ssh uat-pgsql-01 'HOSTNAME_SET=uat-pgsql-01 DATA_MOUNT=/var/lib/postgresql TIMEZONE=Asia/Kolkata /opt/odoo-uat/config/common/base-setup.sh'
```

`TIMEZONE` is optional and defaults to UTC. Use the same value on every
droplet. Afterwards, reboot each droplet once to load the new kernel:
`ssh <droplet> reboot`. Check that each volume comes back mounted with
`ssh uat-pgsql-01 df -h /var/lib/postgresql`.

---

## 5. VPN (UAT-VPN-01) and the internal CA

WireGuard gives administrators access to the private network: Rancher,
Jenkins, Harbor, Grafana, kubectl. dnsmasq answers the `*.uat.internal`
names for VPN clients.

### 5.1 Install

```bash
root@uat-vpn-01:~# apt-get install -y wireguard wireguard-tools iptables
```

```bash
root@uat-vpn-01:~# sysctl -w net.ipv4.ip_forward=1 && echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/90-wireguard.conf
```

### 5.2 Keys

Create one key pair for the server and one per person who needs access:

```bash
root@uat-vpn-01:~# cd /etc/wireguard && umask 077
wg genkey | tee server.key | wg pubkey > server.pub
wg genkey | tee admin1.key | wg pubkey > admin1.pub
```

### 5.3 Server configuration

```bash
root@uat-vpn-01:~# cp /opt/odoo-uat/config/vpn/wg0.conf /etc/wireguard/wg0.conf && chmod 600 /etc/wireguard/wg0.conf
```

Check the name of the private interface, usually `eth1`:

```bash
root@uat-vpn-01:~# ip -o -4 addr show | grep 10.110.
```

Edit `/etc/wireguard/wg0.conf`:

- `<SERVER_PRIVATE_KEY>` = contents of `server.key`.
- `<ADMIN1_PUBLIC_KEY>` = contents of `admin1.pub`.
- `eth1` = your private interface, if it differs.

Then start it:

```bash
root@uat-vpn-01:~# systemctl enable --now wg-quick@wg0 && wg show
```

### 5.4 Client configuration (each administrator)

Make a copy of `config/vpn/client.conf` per person and fill in:

- `<ADMIN1_PRIVATE_KEY>` = `admin1.key`
- `<SERVER_PUBLIC_KEY>` = `server.pub`
- `<VPN_RESERVED_IP>`

Import it in the WireGuard app and activate it. Each further person gets
their own key pair, a `[Peer]` block in `wg0.conf` with the next address
(10.8.0.11, 10.8.0.12, ...), and `systemctl restart wg-quick@wg0`.

Delete the client private keys from the server once handed out:
`rm /etc/wireguard/admin1.key`.

### 5.5 dnsmasq (private names for VPN clients)

```bash
root@uat-vpn-01:~# mkdir -p /etc/dnsmasq.d && cp /opt/odoo-uat/config/vpn/dnsmasq-wireguard.conf /etc/dnsmasq.d/wireguard.conf
apt-get install -y dnsmasq
systemctl restart dnsmasq && systemctl enable dnsmasq
```

The config is written before the package is installed so that dnsmasq's
first start doesn't clash with Ubuntu's own resolver. With the VPN active,
test from your laptop:

```bash
laptop$ ping -c1 db.uat.internal
```

### 5.6 Internal certificate authority

Harbor (and optionally the public sites, issuer `uat-ca`) use certificates
from a small private CA. Create it on the VPN droplet:

```bash
root@uat-vpn-01:~# mkdir -p /root/pki && cd /root/pki && umask 077
openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes \
  -keyout uat-ca.key -out uat-ca.crt -subj "/CN=UAT Internal CA" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
openssl req -newkey rsa:2048 -nodes -keyout harbor.key -out harbor.csr -subj "/CN=harbor.uat.internal"
printf 'subjectAltName=DNS:harbor.uat.internal\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' > harbor.ext
openssl x509 -req -in harbor.csr -CA uat-ca.crt -CAkey uat-ca.key -CAcreateserial \
  -days 825 -sha256 -extfile harbor.ext -out harbor.crt
openssl verify -CAfile uat-ca.crt harbor.crt
```

Copy `uat-ca.crt`, `uat-ca.key`, `harbor.crt` and `harbor.key` to your
password manager. **`uat-ca.key` is the CA's secret.** Then make every
droplet trust the CA, from your laptop:

```bash
laptop$ scp uat-vpn-01:/root/pki/uat-ca.crt .
for h in uat-vpn-01 uat-lb-01 uat-k8s-cp01 uat-k8s-cp02 uat-k8s-cp03 uat-k8s-wk01 uat-k8s-wk02 \
         uat-pgsql-01 uat-rancher-01 uat-jenkins-01 uat-harbor-01 uat-monitor-01 uat-backup-01; do
  scp uat-ca.crt "$h":/usr/local/share/ca-certificates/uat-ca.crt && ssh "$h" update-ca-certificates
done
```

Also import `uat-ca.crt` into your laptop's or browser's trusted roots, so
`https://harbor.uat.internal` opens without a warning.

---

## 6. Load balancer (UAT-LB-01)

HAProxy takes the public traffic and the cluster's internal API traffic:

- **:80** redirects to HTTPS, except Let's Encrypt challenges.
- **:443** is passed through to Traefik on the workers (NodePorts
  30080/30443). TLS ends at Traefik.
- **:6443** and **:9345** (private address only) go to the control planes.
- **:8404** (private address only) serves stats and Prometheus metrics.

HAProxy adds the PROXY protocol header, so Odoo sees each user's real IP
address.

```bash
root@uat-lb-01:~# apt-get install -y haproxy
cp /opt/odoo-uat/config/lb/haproxy.cfg /etc/haproxy/haproxy.cfg
haproxy -c -f /etc/haproxy/haproxy.cfg && systemctl restart haproxy && systemctl enable haproxy
```

With one control plane only, delete the `cp02`/`cp03` lines first. Until
Kubernetes exists, HAProxy logs its backends as DOWN. That is expected.
Stats: `http://uat-lb-01.uat.internal:8404/stats` (over the VPN).

---

## 7. PostgreSQL (UAT-PGSQL-01)

PostgreSQL's data lives on the 200 GB volume mounted at
`/var/lib/postgresql` in step 4.4. Check that before installing:

```bash
root@uat-pgsql-01:~# findmnt /var/lib/postgresql
```

### 7.1 Install

```bash
root@uat-pgsql-01:~# apt-get install -y postgresql-16 postgresql-contrib prometheus-postgres-exporter
```

### 7.2 Configuration

```bash
root@uat-pgsql-01:~# cp /opt/odoo-uat/config/postgres/90-odoo-uat.conf /etc/postgresql/16/main/conf.d/
cp /opt/odoo-uat/config/postgres/pg_hba.conf /etc/postgresql/16/main/pg_hba.conf
chown postgres:postgres /etc/postgresql/16/main/conf.d/90-odoo-uat.conf /etc/postgresql/16/main/pg_hba.conf
systemctl restart postgresql && systemctl enable postgresql
sudo -u postgres psql -c "SHOW shared_buffers" -c "SHOW max_connections"
```

Expect `4GB` and `300`. The file is sized for 16 GB of RAM. If you choose
another droplet size, scale `shared_buffers` (25% of RAM) and
`effective_cache_size` (75%).

### 7.3 Roles and databases

`config/postgres/create-roles.sql` creates these roles:

- `odoo`: creates and owns the Odoo database.
- `metabase`: its own database, plus read-only access to all data.
- `keycloak`: its own database.
- `wso2am`: two databases.
- `monitoring`: statistics only.
- `backup`: reads everything.

The script is safe to run again.

```bash
root@uat-pgsql-01:~# cd /tmp && sudo -u postgres psql -v ON_ERROR_STOP=1 \
  -v odoo_pw='<PG_ODOO_PASSWORD>' -v metabase_pw='<PG_METABASE_PASSWORD>' \
  -v keycloak_pw='<PG_KEYCLOAK_PASSWORD>' -v wso2_pw='<PG_WSO2_PASSWORD>' \
  -v monitoring_pw='<PG_MONITORING_PASSWORD>' -v backup_pw='<PG_BACKUP_PASSWORD>' \
  -f /opt/odoo-uat/config/postgres/create-roles.sql
```

Odoo creates its own database (`odoo-uat`) on the first pipeline run
(step 13.6).

### 7.4 postgres-exporter

Prometheus reads PostgreSQL's statistics through postgres-exporter. Set it
up with the `monitoring` role and this droplet's private IP:

```bash
root@uat-pgsql-01:~# cat > /etc/default/prometheus-postgres-exporter <<'EOF'
DATA_SOURCE_NAME='postgresql://monitoring:<PG_MONITORING_PASSWORD>@localhost:5432/postgres?sslmode=disable'
ARGS="--web.listen-address=<PGSQL_PRIVATE_IP>:9187"
EOF
chmod 640 /etc/default/prometheus-postgres-exporter
systemctl restart prometheus-postgres-exporter && systemctl enable prometheus-postgres-exporter
curl -s http://<PGSQL_PRIVATE_IP>:9187/metrics | grep '^pg_up'
```

Expect `pg_up 1`.

### 7.5 Check from another droplet

```bash
root@uat-jenkins-01:~# apt-get install -y postgresql-client-16
PGPASSWORD='<PG_ODOO_PASSWORD>' psql -h db.uat.internal -U odoo -d postgres -c 'SELECT version()'
```

---

## 8. Harbor registry (UAT-HARBOR-01)

Harbor stores the custom Odoo images that Jenkins builds. Its data lives on
the 250 GB volume at `/data`.

### 8.1 Docker

The same Docker install is used on the Harbor, Rancher, Jenkins and
monitoring droplets:

```bash
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" > /etc/apt/sources.list.d/docker.list
apt-get update && apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker
```

### 8.2 Certificate

Copy the certificate from the VPN droplet, through your laptop:

```bash
laptop$ ssh uat-harbor-01 'mkdir -p /opt/harbor-certs && chmod 700 /opt/harbor-certs'
scp uat-vpn-01:/root/pki/harbor.crt uat-vpn-01:/root/pki/harbor.key .
scp harbor.crt harbor.key uat-harbor-01:/opt/harbor-certs/ && rm harbor.key
```

### 8.3 Install

```bash
root@uat-harbor-01:~# cd /opt && curl -fsSLO https://github.com/goharbor/harbor/releases/download/v2.15.5/harbor-online-installer-v2.15.5.tgz
tar xzf harbor-online-installer-v2.15.5.tgz && cd /opt/harbor && cp harbor.yml.tmpl harbor.yml
```

Edit `/opt/harbor/harbor.yml` (`nano harbor.yml`) and set:

```yaml
hostname: harbor.uat.internal
https:
  port: 443
  certificate: /opt/harbor-certs/harbor.crt
  private_key: /opt/harbor-certs/harbor.key
harbor_admin_password: <HARBOR_ADMIN_PASSWORD>
database:
  password: <HARBOR_DB_PASSWORD>
data_volume: /data
# un-comment the metric block and enable it (Prometheus scrapes it):
metric:
  enabled: true
  port: 9090
  path: /metrics
```

Install, with the Trivy vulnerability scanner:

```bash
root@uat-harbor-01:~# cd /opt/harbor && ./install.sh --with-trivy
docker compose ps
```

All containers must show `healthy`. Harbor starts again by itself after a
reboot (Docker `restart: always`).

### 8.4 Project and users

Open `https://harbor.uat.internal` over the VPN and log in as `admin`. Then:

1. **Projects → New Project**: name `odoo`, access level *Private*.
2. **Administration → Users → New User**:
   - `ci` with `<HARBOR_CI_PASSWORD>`, used by Jenkins to push.
   - `k8s-pull` with `<HARBOR_PULL_PASSWORD>`, used by Kubernetes to pull.
3. **Projects → odoo → Members → + User**:
   - `ci` as **Maintainer**.
   - `k8s-pull` as **Limited Guest**.
4. **Projects → odoo → Configuration**: tick *Automatically scan images on
   push*.
5. Optional, **Policy → Tag Retention**: keep the 30 most recently pushed
   tags, so old builds don't fill the volume.

---

## 9. Kubernetes with RKE2 (CP01-03, WK01-02)

### 9.1 Prepare all five nodes

On **every** Kubernetes node:

```bash
cat > /etc/modules-load.d/k8s.conf <<'EOF'
overlay
br_netfilter
iscsi_tcp
EOF
modprobe overlay; modprobe br_netfilter; modprobe iscsi_tcp
```

On the two **workers** only, prepare what Longhorn needs: iSCSI and NFS
(for the shared Odoo filestore), and multipath kept away from Longhorn's
disks.

```bash
root@uat-k8s-wk01:~# apt-get install -y open-iscsi nfs-common
systemctl enable --now iscsid
cp /opt/odoo-uat/config/rke2/multipath.conf /etc/multipath.conf && systemctl restart multipathd
findmnt /var/lib/longhorn
```

### 9.2 First control plane (uat-k8s-cp01)

```bash
root@uat-k8s-cp01:~# mkdir -p /etc/rancher/rke2
cp /opt/odoo-uat/config/rke2/config-cp01.yaml /etc/rancher/rke2/config.yaml
nano /etc/rancher/rke2/config.yaml        # set <RKE2_TOKEN> and <PRIVATE_IP> (this droplet's private IP)
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=v1.35.11+rke2r1 sh -
systemctl enable --now rke2-server
```

The first start takes 2 to 5 minutes. Follow it with
`journalctl -u rke2-server -f`. Then set up kubectl:

```bash
root@uat-k8s-cp01:~# cat >> /root/.bashrc <<'EOF'
export KUBECONFIG=/etc/rancher/rke2/rke2.yaml
export PATH=$PATH:/var/lib/rancher/rke2/bin
EOF
source /root/.bashrc && kubectl get nodes
```

`uat-k8s-cp01` must be `Ready`.

### 9.3 Other control planes (uat-k8s-cp02, then uat-k8s-cp03)

Do one at a time, and wait until each is `Ready` before starting the
next:

```bash
root@uat-k8s-cp02:~# mkdir -p /etc/rancher/rke2
cp /opt/odoo-uat/config/rke2/config-cp-join.yaml /etc/rancher/rke2/config.yaml
nano /etc/rancher/rke2/config.yaml        # same <RKE2_TOKEN>; <PRIVATE_IP> of THIS droplet
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=v1.35.11+rke2r1 sh -
systemctl enable --now rke2-server
```

They join through the load balancer (`k8s-api.uat.internal:9345`).

### 9.4 Workers (uat-k8s-wk01, uat-k8s-wk02)

```bash
root@uat-k8s-wk01:~# mkdir -p /etc/rancher/rke2
cp /opt/odoo-uat/config/rke2/config-worker.yaml /etc/rancher/rke2/config.yaml
nano /etc/rancher/rke2/config.yaml        # <RKE2_TOKEN>, <PRIVATE_IP> of THIS droplet
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=v1.35.11+rke2r1 INSTALL_RKE2_TYPE=agent sh -
systemctl enable --now rke2-agent
```

On cp01, `kubectl get nodes -o wide` must now show 5 `Ready` nodes:
3 `control-plane,etcd` and 2 `worker`.

### 9.5 Pulling images from Harbor

On **all five** nodes, give containerd the Harbor login and the internal
CA. Then no image pull secrets are needed in the cluster.

```bash
cp /opt/odoo-uat/config/rke2/registries.yaml /etc/rancher/rke2/registries.yaml
nano /etc/rancher/rke2/registries.yaml   # set <HARBOR_PULL_PASSWORD>
chmod 600 /etc/rancher/rke2/registries.yaml
systemctl restart rke2-server   # on control planes
systemctl restart rke2-agent    # on workers
```

Restart the control planes one at a time and wait for `Ready` in between.

### 9.6 kubectl on your laptop (optional)

With the VPN active:

```bash
laptop$ scp uat-k8s-cp01:/etc/rancher/rke2/rke2.yaml ~/.kube/uat.yaml
sed -i 's#https://127.0.0.1:6443#https://k8s-api.uat.internal:6443#' ~/.kube/uat.yaml
KUBECONFIG=~/.kube/uat.yaml kubectl get nodes
```

This file is a cluster administrator credential: keep it private.

---

## 10. Cluster add-ons: Traefik, cert-manager, Longhorn

RKE2 installs any Helm chart whose `HelmChart` manifest is placed in
`/var/lib/rancher/rke2/server/manifests/`. Copy the three manifests to
**every control plane**, so they survive the loss of any one of them:

```bash
root@uat-k8s-cp01:~# cp /opt/odoo-uat/config/rke2/manifests/*.yaml /var/lib/rancher/rke2/server/manifests/
```

Repeat on cp02 and cp03. Then watch the installs on cp01:

```bash
root@uat-k8s-cp01:~# kubectl -n kube-system get helmcharts
kubectl get pods -n traefik; kubectl get pods -n cert-manager; kubectl get pods -n longhorn-system
```

| Add-on | What it does |
|--------|--------------|
| **Traefik** | Ingress controller, one per worker (DaemonSet), NodePorts 30080/30443. It trusts the PROXY protocol and `X-Forwarded-*` headers only from the VPC and pod network. |
| **cert-manager** | Gets and renews the Let's Encrypt certificates. |
| **Longhorn** | Replicated storage on the workers' 200 GB volumes. Every volume has a copy on both workers. The default StorageClass is `longhorn`. |

When all pods are `Running`, the load balancer's backends turn UP. From
the internet, `curl -I http://odoo.uat.example.com` must answer
`301 Moved Permanently` with a `Location: https://...` header.

Longhorn's own UI isn't published. To open it:
`kubectl -n longhorn-system port-forward svc/longhorn-frontend 8000:80`
on your laptop (with the kubeconfig from 9.6), then browse to
`http://localhost:8000`.

---

## 11. Rancher (UAT-RANCHER-01)

Rancher gives a web UI for the cluster: workloads, logs, shell, users.
It runs in Docker, which suits a UAT environment.

```bash
root@uat-rancher-01:~# # Docker first: the commands from step 8.1
docker run -d --name rancher --restart=unless-stopped --privileged \
  -p 80:80 -p 443:443 -v /opt/rancher:/var/lib/rancher \
  -e CATTLE_BOOTSTRAP_PASSWORD='<RANCHER_BOOTSTRAP_PASSWORD>' \
  rancher/rancher:v2.16.0
docker logs -f rancher      # wait for "Bootstrap Password" / steady output, Ctrl-C
```

1. Over the VPN, open `https://rancher.uat.internal`. Rancher uses its own
   self-signed certificate, so accept the browser warning. Log in with
   `<RANCHER_BOOTSTRAP_PASSWORD>`, then set a new admin password.
2. **Server URL:** use `https://<RANCHER_PRIVATE_IP>`, the IP address and
   not the name. The cluster's agents run in pods, which can't resolve
   `*.uat.internal`.
3. **Import the cluster:** *Cluster Management → Import Existing → Generic*,
   name `uat`, then *Create*. Rancher shows `kubectl apply` commands. Run
   the **`curl --insecure ... | kubectl apply -f -`** variant (because of the
   self-signed certificate) on `uat-k8s-cp01`.
4. After a few minutes the cluster shows `Active`.

The cluster does not depend on Rancher. If Rancher is down, Odoo keeps
running. RKE2 and Rancher versions must match Rancher's support matrix
(https://www.suse.com/suse-rancher/support-matrix/). Check it before
upgrading either.

---

## 12. Applications: Odoo, Metabase, Keycloak, WSO2

All commands in this step run on `uat-k8s-cp01`, in `/opt/odoo-uat`.

### 12.1 Put your names in the manifests

Replace the example domain, the Let's Encrypt e-mail address and the
PostgreSQL address:

```bash
root@uat-k8s-cp01:~# cd /opt/odoo-uat
grep -rl 'uat.example.com' k8s config/monitoring | xargs sed -i 's/uat\.example\.com/<YOUR_PUBLIC_DOMAIN>/g'
sed -i 's/admin@example.com/<YOUR_EMAIL>/' k8s/cluster-issuers.yaml
sed -i 's/"10.110.0.9"/"<PGSQL_PRIVATE_IP>"/' k8s/postgres-external.yaml
grep -rn 'example.com\|10.110.0.9' k8s || echo "all replaced"
```

`<YOUR_PUBLIC_DOMAIN>` is the part after `odoo.`, e.g. `uat.mycompany.com`.
Commit these edits to your fork, so that the copy on the monitoring droplet
(step 14) and future clones match. Or repeat the same `sed` there.

### 12.2 Namespace, database link, certificate issuers

```bash
root@uat-k8s-cp01:/opt/odoo-uat# kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/postgres-external.yaml
kubectl apply -f k8s/sso-config.yaml
kubectl apply -f k8s/cluster-issuers.yaml
```

The `uat-ca` issuer is optional. It is only needed if the public names
can't be reached by Let's Encrypt. To use it, give cert-manager the CA
(the files come from the VPN droplet), then change
`cert-manager.io/cluster-issuer` in the Ingresses to `uat-ca`:

```bash
kubectl -n cert-manager create secret tls uat-ca --cert=uat-ca.crt --key=uat-ca.key
```

Check that the database is reachable from inside the cluster:

```bash
kubectl -n odoo18 run pgcheck --rm -it --restart=Never --image=postgres:16 -- \
  pg_isready -h postgres -p 5432
```

### 12.3 Secrets

The passwords come from your sheet (step 2). They are stored as
Kubernetes Secrets and never committed to git.

```bash
root@uat-k8s-cp01:/opt/odoo-uat# kubectl -n odoo18 create secret generic odoo-db-secret \
  --from-literal=POSTGRES_USER=odoo --from-literal=POSTGRES_PASSWORD='<PG_ODOO_PASSWORD>'

cp k8s/odoo.conf /root/odoo.conf && sed -i 's/<ODOO_MASTER_PASSWORD>/<your master password>/' /root/odoo.conf
kubectl -n odoo18 create secret generic odoo-config --from-file=odoo.conf=/root/odoo.conf && rm /root/odoo.conf

kubectl -n odoo18 create secret generic metabase-secret \
  --from-literal=MB_DB_PASS='<PG_METABASE_PASSWORD>' \
  --from-literal=MB_ENCRYPTION_SECRET_KEY='<METABASE_ENCRYPTION_KEY>'

kubectl -n odoo18 create secret generic keycloak-secret \
  --from-literal=KC_DB_PASSWORD='<PG_KEYCLOAK_PASSWORD>' \
  --from-literal=KC_BOOTSTRAP_ADMIN_PASSWORD='<KEYCLOAK_ADMIN_PASSWORD>' \
  --from-literal=GRAFANA_CLIENT_SECRET='<GRAFANA_CLIENT_SECRET>' \
  --from-literal=WSO2_CLIENT_SECRET='<WSO2_CLIENT_SECRET>'

kubectl -n odoo18 create secret generic wso2-secret \
  --from-literal=WSO2_DB_PASSWORD='<PG_WSO2_PASSWORD>' \
  --from-literal=WSO2_ADMIN_PASSWORD='<WSO2_ADMIN_PASSWORD>'
```

`k8s/odoo.conf` holds Odoo's tuning: 5 workers per pod, memory and time
limits, `proxy_mode`, and the single database `odoo-uat` with the database
manager disabled. To change it later, edit a copy and recreate the Secret
(`kubectl -n odoo18 create secret generic odoo-config --from-file=odoo.conf=<file> --dry-run=client -o yaml | kubectl apply -f -`),
then run `kubectl -n odoo18 rollout restart deployment/odoo`.

### 12.4 Odoo

```bash
root@uat-k8s-cp01:/opt/odoo-uat# kubectl apply -f k8s/odoo.yaml
kubectl -n odoo18 rollout status deployment/odoo --timeout=10m
kubectl -n odoo18 get pods -o wide -l app=odoo        # one pod on each worker
kubectl -n odoo18 get certificate                     # odoo-tls READY=True after ~1 minute
```

`k8s/odoo.yaml` contains:

- the 50 Gi shared filestore (`odoo-pvc`, Longhorn ReadWriteMany),
- the Deployment: 2 pods, spread over the workers, with rolling updates,
- the Service, with a sticky cookie,
- the Ingress: `/` goes to port 8069 and `/websocket` to port 8072.

It starts with the stock `odoo:18.0` image. From step 13 onwards, the
pipeline replaces it with the custom image from Harbor.

> **Re-applying `k8s/odoo.yaml` later** sets the image back to `odoo:18.0`.
> Note the current image first and set it again right after:
> ```bash
> img=$(kubectl -n odoo18 get deploy odoo -o jsonpath='{.spec.template.spec.containers[0].image}')
> kubectl apply -f k8s/odoo.yaml && kubectl -n odoo18 set image deployment/odoo odoo="$img"
> ```

### 12.5 Metabase

```bash
kubectl apply -f k8s/metabase.yaml
kubectl -n odoo18 rollout status deployment/metabase --timeout=15m
```

`https://bi.uat.example.com`: the setup is in section [20](#metabase).

### 12.6 Keycloak

```bash
kubectl apply -f k8s/keycloak-realm.yaml
kubectl apply -f k8s/keycloak.yaml
kubectl -n odoo18 rollout status deployment/keycloak --timeout=15m
```

`https://sso.uat.example.com/admin`, user `admin`,
`<KEYCLOAK_ADMIN_PASSWORD>`. See section [20](#single-sign-on-keycloak).

### 12.7 WSO2 API Manager

```bash
kubectl apply -f k8s/wso2-apim.yaml
kubectl -n odoo18 rollout status deployment/wso2-apim --timeout=30m
```

The first start loads WSO2's database schema and takes several minutes.
Then open `https://apim.uat.example.com/publisher` (user `admin`). To leave
WSO2 out, don't apply the file. It needs 2 to 3 GB of RAM.

### 12.8 Check

```bash
kubectl -n odoo18 get pods,ingress,certificate
```

All pods `Running`, all certificates `READY True`. Then from the internet:

- `https://odoo.uat.example.com/web/health` must return `{"status": "pass"}`.
- `https://odoo.uat.example.com` shows a database error until the first
  pipeline run (step 13.6) creates the database.

---

## 13. Jenkins (UAT-JENKINS-01) and the first Odoo database

Jenkins builds the custom Odoo image, pushes it to Harbor, backs up the
database and filestore, installs or upgrades the modules, and rolls the
new image out (section 17).

### 13.1 Install

```bash
root@uat-jenkins-01:~# # Docker first: the commands from step 8.1
apt-get install -y fontconfig openjdk-21-jre-headless git python3 postgresql-client-16
# Jenkins LTS. The repository signing key changed in 2026; the 2023 key no longer works.
curl -fsSL https://pkg.jenkins.io/debian-stable/jenkins.io-2026.key -o /etc/apt/keyrings/jenkins-keyring.asc
echo "deb [signed-by=/etc/apt/keyrings/jenkins-keyring.asc] https://pkg.jenkins.io/debian-stable binary/" > /etc/apt/sources.list.d/jenkins.list
apt-get update && apt-get install -y jenkins
usermod -aG docker jenkins
systemctl enable jenkins && systemctl restart jenkins
# kubectl matching the cluster's minor version
curl -fsSLo /usr/local/bin/kubectl https://dl.k8s.io/release/v1.35.0/bin/linux/amd64/kubectl && chmod 755 /usr/local/bin/kubectl
```

Docker must trust Harbor's certificate. The system CA from step 5.6 is
enough, but Docker reads it only at start, so restart it:

```bash
root@uat-jenkins-01:~# mkdir -p /etc/docker/certs.d/harbor.uat.internal
cp /usr/local/share/ca-certificates/uat-ca.crt /etc/docker/certs.d/harbor.uat.internal/ca.crt
systemctl restart docker
docker login harbor.uat.internal -u ci     # <HARBOR_CI_PASSWORD>; must say "Login Succeeded"
docker logout harbor.uat.internal
```

### 13.2 Kubeconfig for the pipeline

```bash
laptop$ scp uat-k8s-cp01:/etc/rancher/rke2/rke2.yaml kubeconfig-uat.yaml
sed -i 's#https://127.0.0.1:6443#https://k8s-api.uat.internal:6443#' kubeconfig-uat.yaml
```

This file is uploaded to Jenkins in 13.4, then deleted from the laptop.

### 13.3 First login

Over the VPN, open `http://jenkins.uat.internal:8080`. Unlock it with the
password from:

```bash
ssh uat-jenkins-01 cat /var/lib/jenkins/secrets/initialAdminPassword
```

Install the suggested plugins, making sure these are included: **Pipeline**,
**Git**, **Credentials Binding** and **Timestamper**. Create your admin
user and set the Jenkins URL to `http://jenkins.uat.internal:8080/`.

### 13.4 Credentials

Add these under **Manage Jenkins → Credentials → System → Global**:

| ID | Kind | Value |
|----|------|-------|
| `github-credentials` | Username with password | GitHub user + personal access token (read access to this repository) |
| `harbor-credentials` | Username with password | `ci` / `<HARBOR_CI_PASSWORD>` |
| `kubeconfig-odoo` | Secret file | `kubeconfig-uat.yaml` from 13.2 |

Then delete `kubeconfig-uat.yaml` from your laptop.

### 13.5 Pipeline job

**New Item** → name `odoo-uat` → **Pipeline**. Under *Pipeline*, choose
**Pipeline script from SCM**:

- SCM: *Git*, repository
  `https://github.com/kiran249/50-users-digital-ocean-kubernetes-odoo18.git`,
  credentials `github-credentials`.
- Branch: `*/main`. Script path: `Jenkinsfile`.

Optional, under *Discard old builds*: keep 30 builds. Keep in mind that a
build's backups can only be restored while the build exists (section 18).

Run **Build Now** once. It fails quickly, but it teaches Jenkins the
parameters (`MODULES`, `ACTION`, ...).

### 13.6 First run: creates the database `odoo-uat`

**Build with Parameters**: `MODULES` = `just_todo` (or any module in
`custom-addons/`), `ACTION` = `INSTALL`. Because `odoo-uat` doesn't exist
yet, Odoo creates it, installs `base` and the module, and the pipeline
rolls out the custom image.

Then open `https://odoo.uat.example.com` and log in with user `admin`,
password `admin`. **Change that password immediately:** *top-right menu →
My Profile → Account Security → Change Password*.

---

## 14. Monitoring (UAT-MONITOR-01)

Prometheus, Alertmanager, Grafana and the blackbox exporter run in Docker
Compose. Their data is on the 100 GB volume at `/srv/monitoring`.

| What | How it's measured |
|------|-------------------|
| All 13 droplets: CPU, memory, disks (including volumes), network, failed systemd units, backup age | node-exporter on each droplet (step 4.4) |
| PostgreSQL: connections, sizes, transactions | postgres-exporter (step 7.4) |
| HAProxy backends | HAProxy's built-in exporter |
| Harbor | Harbor metrics |
| Pods, containers, nodes | cAdvisor and kube-state-metrics, through the API server |
| Odoo, Metabase, Keycloak, WSO2, Harbor, Jenkins, Rancher up and certificate expiry | blackbox exporter |

### 14.1 Docker and files

```bash
root@uat-monitor-01:~# # Docker first: the commands from step 8.1
cp -r /opt/odoo-uat/config/monitoring/. /srv/monitoring/
cd /srv/monitoring && mkdir -p data/prometheus data/alertmanager data/grafana prometheus/k8s
chown -R 65534:65534 data/prometheus data/alertmanager && chown -R 472:0 data/grafana
```

If you didn't commit the domain change from 12.1, run the same `sed` on
`/srv/monitoring/prometheus/prometheus.yml` and `env.example` now. With one
control plane, remove cp02/cp03 from `prometheus/targets/nodes.yml`.

### 14.2 Access to Kubernetes

Create the read-only account for Prometheus and kube-state-metrics, on cp01:

```bash
root@uat-k8s-cp01:/opt/odoo-uat# kubectl apply -f k8s/monitoring/namespace.yaml
kubectl apply -f k8s/monitoring/kube-state-metrics.yaml -f k8s/monitoring/prometheus-access.yaml
kubectl -n monitoring get secret prometheus-external-token -o jsonpath='{.data.token}' | base64 -d > /root/prom-token
kubectl -n monitoring get secret prometheus-external-token -o jsonpath='{.data.ca\.crt}' | base64 -d > /root/prom-ca.crt
```

Copy both to the monitoring droplet, through your laptop:

```bash
laptop$ scp uat-k8s-cp01:/root/prom-token uat-k8s-cp01:/root/prom-ca.crt .
scp prom-token uat-monitor-01:/srv/monitoring/prometheus/k8s/token
scp prom-ca.crt uat-monitor-01:/srv/monitoring/prometheus/k8s/ca.crt
rm prom-token prom-ca.crt; ssh uat-k8s-cp01 rm /root/prom-token /root/prom-ca.crt
ssh uat-monitor-01 'chown 65534:65534 /srv/monitoring/prometheus/k8s/* && chmod 600 /srv/monitoring/prometheus/k8s/token'
```

### 14.3 Grafana settings

```bash
root@uat-monitor-01:/srv/monitoring# cp env.example .env && chmod 600 .env && nano .env
```

Set `<GRAFANA_ADMIN_PASSWORD>`, and for the Keycloak login set
`<GRAFANA_CLIENT_SECRET>` (the same value as in `keycloak-secret`). To use
only Grafana's own login, delete the `GF_AUTH_GENERIC_OAUTH_*` and
`GF_AUTH_SIGNOUT_REDIRECT_URL` lines.

### 14.4 Alert notifications (optional)

Alerts always show in Grafana (*Alerting*) and on the Alertmanager page.
To also receive e-mail or Slack messages, fill in
`/srv/monitoring/alertmanager/alertmanager.yml` (examples are in the file).

### 14.5 Start

```bash
root@uat-monitor-01:/srv/monitoring# docker compose up -d && docker compose ps
```

Over the VPN:

- **Grafana:** `http://grafana.uat.internal:3000`, user `admin`. The
  **Odoo UAT** dashboard opens as the home page.
- **Prometheus:** `http://prometheus.uat.internal:9090/targets`. Every
  target must be **UP**.
- **Alertmanager:** `http://grafana.uat.internal:9093`.

The alert rules are in `prometheus/alerts.yml`:

| Alert | Fires when |
|-------|------------|
| `ServiceDown` | Odoo, Metabase, Keycloak, WSO2, Harbor, Jenkins, Grafana or Rancher fails its health check for 3 minutes |
| `CertificateExpiringSoon` | A certificate expires in less than 14 days (renewal is failing) |
| `HAProxyBackendDown`, `HAProxyServerDown` | The load balancer has no healthy worker/control plane, or one is down |
| `PostgresDown`, `PostgresTooManyConnections` | PostgreSQL is unreachable, or over 80% of `max_connections` is in use |
| `HostDown` | A droplet doesn't answer for 3 minutes |
| `DiskAlmostFull`, `MemoryAlmostFull`, `HighCpu` | Under 15% disk, under 10% memory, or over 90% CPU for 15 minutes |
| `SystemdUnitFailed` | A service has failed on a droplet |
| `BackupTooOld` | A backup part hasn't succeeded for 26 hours |
| `KubernetesNodeNotReady`, `PodRestarting`, `PodNotReady`, `DeploymentReplicasMissing` | Cluster problems |
| `ScrapeTargetDown` | Prometheus can't read a target |

After editing a Prometheus file, reload it with
`curl -X POST http://localhost:9090/-/reload`. After editing the dashboard
JSON, run `docker compose restart grafana`.

---

## 15. Backups (UAT-BACKUP-01)

Every night at 01:30, `uat-backup` writes to the 500 GB volume at
`/backup`:

| Part | What | Where |
|------|------|-------|
| `postgres` | `pg_dump -Fc` of every database (Odoo, Metabase, Keycloak, WSO2) + roles | `/backup/postgres/daily/<date>/` |
| `filestore` | Odoo's filestore (attachments), from a running Odoo pod | `/backup/filestore/daily/<date>/` |
| `pull` | RKE2 etcd snapshots (taken every 6 h on each control plane), Jenkins home (jobs, build history, per-build backups), Rancher data, Harbor config | `/backup/hosts/<host>_<path>/<date>/`, hard-linked to the previous day so unchanged files take no extra space |
| `prune` | Deletes daily backups older than 14 days and Sunday copies older than 8 weeks | |
| `offsite` | Optional copy to another location (e.g. DigitalOcean Spaces in another region) with rclone | |

Each part reports its last success to Prometheus. The `BackupTooOld` alert
fires when a part hasn't succeeded for 26 hours.

### 15.1 Tools

```bash
root@uat-backup-01:~# apt-get install -y postgresql-client-16 rsync
curl -fsSLo /usr/local/bin/kubectl https://dl.k8s.io/release/v1.35.0/bin/linux/amd64/kubectl && chmod 755 /usr/local/bin/kubectl
install -m 755 /opt/odoo-uat/config/backup/uat-backup.sh /usr/local/sbin/uat-backup
install -m 600 /opt/odoo-uat/config/backup/uat-backup.env /etc/uat-backup.env
```

With one control plane, remove cp02/cp03 from `PULL_SOURCES` in
`/etc/uat-backup.env`.

### 15.2 PostgreSQL password

```bash
root@uat-backup-01:~# echo 'db.uat.internal:5432:*:backup:<PG_BACKUP_PASSWORD>' > /root/.pgpass && chmod 600 /root/.pgpass
psql -h db.uat.internal -U backup -d postgres -c 'SELECT 1'
```

### 15.3 Access to the Odoo pods (filestore)

The backup droplet gets a service account that can only list the Odoo
pods and run `tar` in them. On cp01:

```bash
root@uat-k8s-cp01:/opt/odoo-uat# kubectl apply -f k8s/backup-access.yaml
TOKEN=$(kubectl -n odoo18 get secret filestore-backup-token -o jsonpath='{.data.token}' | base64 -d)
kubectl -n odoo18 get secret filestore-backup-token -o jsonpath='{.data.ca\.crt}' | base64 -d > /tmp/ca.crt
K=/root/filestore-backup.yaml
kubectl config --kubeconfig=$K set-cluster uat --server=https://k8s-api.uat.internal:6443 --certificate-authority=/tmp/ca.crt --embed-certs=true
kubectl config --kubeconfig=$K set-credentials filestore-backup --token="$TOKEN"
kubectl config --kubeconfig=$K set-context uat --cluster=uat --user=filestore-backup --namespace=odoo18
kubectl config --kubeconfig=$K use-context uat
rm /tmp/ca.crt
```

Copy it to the backup droplet, through your laptop:

```bash
laptop$ scp uat-k8s-cp01:/root/filestore-backup.yaml . && ssh uat-backup-01 mkdir -p /root/.kube
scp filestore-backup.yaml uat-backup-01:/root/.kube/filestore-backup.yaml && rm filestore-backup.yaml
ssh uat-k8s-cp01 rm /root/filestore-backup.yaml
ssh uat-backup-01 'chmod 600 /root/.kube/filestore-backup.yaml && KUBECONFIG=/root/.kube/filestore-backup.yaml kubectl get pods -l app=odoo'
```

### 15.4 SSH key for pulling files

The backup droplet logs in to the other droplets with its own key. That key
is accepted only from the backup droplet's private address.

```bash
root@uat-backup-01:~# ssh-keygen -t ed25519 -N '' -C uat-backup -f /root/.ssh/id_ed25519
cat /root/.ssh/id_ed25519.pub
```

Add that line to `/root/.ssh/authorized_keys` on uat-k8s-cp01/02/03,
uat-jenkins-01, uat-rancher-01 and uat-harbor-01, prefixed with a
restriction (`<BACKUP_PRIVATE_IP>` is uat-backup-01's private IP):

```bash
laptop$ PUB="$(ssh uat-backup-01 cat /root/.ssh/id_ed25519.pub)"
for h in uat-k8s-cp01 uat-k8s-cp02 uat-k8s-cp03 uat-jenkins-01 uat-rancher-01 uat-harbor-01; do
  ssh "$h" "echo 'from=\"<BACKUP_PRIVATE_IP>\",no-port-forwarding,no-agent-forwarding,no-X11-forwarding,no-pty $PUB' >> /root/.ssh/authorized_keys"
done
```

Each droplet also needs `rsync` installed, which `base-setup.sh` did.

### 15.5 First run and schedule

```bash
root@uat-backup-01:~# uat-backup all          # first run: answer nothing, host keys are accepted automatically
ls -R /backup | head -50
cp /opt/odoo-uat/config/backup/uat-backup.cron /etc/cron.d/uat-backup
```

The log is `/var/log/uat-backup.log`. Test a restore regularly
(section 19). A backup that has never been restored is not a backup.

**Off-site copy (recommended).** The backups sit in the same region as the
servers. To keep a copy elsewhere:

1. Create a DigitalOcean Spaces bucket in **another region**.
2. `apt-get install -y rclone`, then `rclone config`: add an *S3* remote
   for *DigitalOcean Spaces*, named e.g. `spaces`.
3. Set `OFFSITE_REMOTE=spaces:<bucket>` in `/etc/uat-backup.env`.

**Not backed up:** Harbor's image data, because every image can be rebuilt
from git by the pipeline; Prometheus' metrics; Longhorn's volumes other
than the filestore (none hold irreplaceable data).

---

## 16. Final checklist

| Check | How |
|-------|-----|
| Only VPN and LB are public | `nmap -Pn -p 22,80,443,5432,6443 <public IP of any other droplet>` from the internet: all filtered |
| SSH to the VPN droplet only from your IP | Cloud firewall `uat-vpn-public` |
| 5 Kubernetes nodes Ready | `kubectl get nodes` |
| Odoo on both workers | `kubectl -n odoo18 get pods -o wide -l app=odoo` |
| Valid certificates | `kubectl -n odoo18 get certificate`, and the browser padlock on all five public names |
| Real client IPs in Odoo logs | `kubectl -n odoo18 logs deploy/odoo | tail` shows your public IP, not 10.x |
| Websocket works | Odoo Discuss: a message sent from one browser appears in another without reloading |
| Replication of storage | Longhorn UI: `odoo-pvc` volume *Healthy* with 2 replicas |
| PostgreSQL tuned | `SHOW shared_buffers` = 4GB |
| Monitoring | Prometheus targets all UP, Grafana dashboard filled, no firing alerts |
| Backups | `/backup/postgres/daily/<today>` exists; *Oldest successful backup* panel under 26 h |
| Pipeline | An UPGRADE run succeeds end to end |
| Passwords | Odoo `admin` changed; Keycloak bootstrap admin replaced; password sheet stored safely |
| Failover | Power off uat-k8s-wk01 in the control panel: Odoo keeps answering (it may take ~1 minute while the pod on wk02 takes over); power it on again |

---

## 17. Daily use: the Jenkins pipeline

**Build with Parameters**:

| Parameter | Meaning |
|-----------|---------|
| `MODULES` | Comma-separated module names from `custom-addons/` |
| `ACTION` | `INSTALL`, `UPGRADE` or `RESTORE` |
| `RESTORE_BUILD` | RESTORE only: build number to undo |
| `RESTORE_IMAGE` | RESTORE only, optional: image to run instead of the recorded one |

Stages:

1. **Checkout** of `main`.
2. **Validate Modules**: names, folders and manifests of `MODULES`; `ACTION`
   is INSTALL or UPGRADE.
3. **Environment Check**: git, docker, kubectl, python3 and the PostgreSQL
   client on the Jenkins droplet.
4. **Build Docker Image**
   `harbor.uat.internal/odoo/odoo18-custom-addons:<build>` and `:latest`,
   and check each module is inside.
5. **Push Docker Image** to Harbor.
6. **Backup Database, Filestore and Addons** into `backups/` (archived with
   the build):
   - `pg_dump -Fc` of `odoo-uat`, taken from the Jenkins droplet over the
     private network,
   - a tarball of its filestore,
   - the image Odoo is running, and the addons inside it.

   The database and filestore parts are skipped when the database doesn't
   exist yet.
7. **Install / Upgrade Modules**: a Kubernetes Job
   (`k8s/odoo-module-job.yaml`) runs
   `odoo -i|-u <modules> --stop-after-init` with the new image and the
   shared filestore. Its logs are printed, and the stage fails as soon as
   the Job fails.
8. **Update and Verify Odoo Deployment**: `kubectl set image`, then wait for
   the rolling update. Both pods are replaced one at a time, so Odoo stays
   available.

New modules go into `custom-addons/<module>`. Python libraries they need go
into `docker/Dockerfile`.

---

## 18. Restore an earlier build (rollback)

Every pipeline run first saves the state **as it was before that run changed
anything**, into `backups/` (archived with the build):

| File | Content |
|------|---------|
| `odoo-<build>-<ts>-db.dump` | `pg_dump -Fc` of `odoo-uat` |
| `odoo-<build>-<ts>-filestore.tar.gz` | filestore of `odoo-uat` |
| `odoo-<build>-<ts>-image.txt` | image the Odoo Deployment was running |
| `odoo-<build>-<ts>-addons.tar.gz` | custom addons inside that image |

To undo build **N**, run the pipeline with **ACTION = RESTORE** and
**RESTORE_BUILD = N**. For example, if build 12 upgraded a module and broke
something, restore build 12 to get back the database, filestore and
addons from just before it ran.

The RESTORE run:

1. Copies build N's archived backups and checks them, and that the recorded
   image can still be pulled. If the image was deleted from Harbor, it
   rebuilds it from the addons archive as `...:restore-<this build>`.
2. Takes a fresh safety backup of the current state (archived with this
   run), so the restore itself can be undone by restoring this run's number.
3. Stops Odoo, then drops and re-creates `odoo-uat` from the dump. This
   ends Metabase's open sessions, which reconnect by themselves. It then
   replaces the filestore and starts Odoo on the recorded image.

Nothing is changed if a check in step 1 fails. If something fails after
the database was dropped, Odoo is left stopped rather than running on
half-restored data. Fix the cause and run the restore again.

Without Jenkins, put one build's backup files in a folder and run, on the
Jenkins droplet:

```bash
KUBECONFIG=/path/to/kubeconfig-uat.yaml RESTORE_DIR=/path/to/folder \
  DOCKER_IMAGE=harbor.uat.internal/odoo/odoo18-custom-addons DB_HOST=db.uat.internal \
  DB_SECRET=odoo-db-secret K8S_NAMESPACE=odoo18 ./ci/restore.sh
```

---

## 19. Disaster recovery from UAT-BACKUP-01

### Odoo database (from a nightly dump)

```bash
root@uat-backup-01:~# ls /backup/postgres/daily/
D=/backup/postgres/daily/<date>/odoo-uat.dump
export PGHOST=db.uat.internal PGUSER=odoo PGPASSWORD='<PG_ODOO_PASSWORD>'
pg_restore --list "$D" >/dev/null && echo "dump OK"
```

Stop Odoo (on cp01): `kubectl -n odoo18 scale deployment/odoo --replicas=0`. Then:

```bash
root@uat-backup-01:~# dropdb --if-exists --force odoo-uat && createdb -O odoo odoo-uat
pg_restore -d odoo-uat --no-owner --no-privileges --single-transaction --exit-on-error "$D"
```

Restore the filestore of the same date (below), then start Odoo:
`kubectl -n odoo18 scale deployment/odoo --replicas=2`.

The other databases (`metabase`, `keycloak`, `wso2am_db`,
`wso2shared_db`) are restored the same way, using their own role, with
their app scaled to 0. To rebuild the whole PostgreSQL server:

1. Install it as in step 7.
2. Re-create the roles with `create-roles.sql`.
3. `createdb` each database owned by its role.
4. `pg_restore` each dump.

### Odoo filestore

```bash
root@uat-k8s-cp01:~# kubectl -n odoo18 scale deployment/odoo --replicas=0
kubectl -n odoo18 run fs-restore --restart=Never --image=odoo:18.0 \
  --overrides='{"spec":{"securityContext":{"runAsUser":0},"containers":[{"name":"fs-restore","image":"odoo:18.0","command":["sleep","3600"],"securityContext":{"runAsUser":0},"volumeMounts":[{"name":"d","mountPath":"/var/lib/odoo"}]}],"volumes":[{"name":"d","persistentVolumeClaim":{"claimName":"odoo-pvc"}}]}}'
kubectl -n odoo18 wait --for=condition=Ready pod/fs-restore --timeout=5m
```

```bash
laptop$ ssh uat-backup-01 cat /backup/filestore/daily/<date>/filestore.tar.gz | ssh uat-k8s-cp01 \
  'KUBECONFIG=/etc/rancher/rke2/rke2.yaml /var/lib/rancher/rke2/bin/kubectl -n odoo18 exec -i fs-restore -- sh -c "cat > /tmp/fs.tgz"'
```

```bash
root@uat-k8s-cp01:~# kubectl -n odoo18 exec fs-restore -- sh -c 'rm -rf /var/lib/odoo/filestore && tar -xzf /tmp/fs.tgz -C /var/lib/odoo && chown -R odoo:odoo /var/lib/odoo'
kubectl -n odoo18 delete pod fs-restore
kubectl -n odoo18 scale deployment/odoo --replicas=2
```

### Kubernetes (etcd snapshot)

You only need this if the cluster state itself is lost, which means all
control planes are broken. The snapshots are in
`/var/lib/rancher/rke2/server/db/snapshots/` on each control plane, and in
`/backup/hosts/uat-k8s-cp0*_var_lib_rancher_rke2_server_db_snapshots/`.

1. Stop RKE2 on all control planes: `systemctl stop rke2-server`.
2. On cp01, with a snapshot file:

   ```bash
   rke2 server --cluster-reset --cluster-reset-restore-path=<snapshot file>
   ```

3. Start it: `systemctl start rke2-server`.
4. On cp02 and cp03, run `rm -rf /var/lib/rancher/rke2/server/db`, then
   `systemctl start rke2-server`, so they rejoin.

The applications' data is not in etcd. It is in PostgreSQL and in
Longhorn (the filestore).

### Jenkins, Rancher

Stop the service, then copy back the folder from the matching backup
snapshot. For example, for Jenkins:

```bash
rsync -a root@uat-backup-01.uat.internal:/backup/hosts/uat-jenkins-01_var_lib_jenkins/<date>/ /var/lib/jenkins/
```

Then start the service again.

---

## 20. Components in detail

### Metabase

Metabase stores its own settings, questions and dashboards in the database
`metabase` (role `metabase`). The `metabase` role is a member of
`pg_read_all_data`, so it can read every Odoo table (including ones added
by later module installs) but cannot change them.

Open `https://bi.uat.example.com`, finish the setup wizard, then
**Admin → Databases → Add database → PostgreSQL**:

| Field | Value |
|-------|-------|
| Host | `postgres` |
| Port | `5432` |
| Database name | `odoo-uat` |
| Username | `metabase` |
| Password | `<PG_METABASE_PASSWORD>` |

Don't change `MB_ENCRYPTION_SECRET_KEY` later: Metabase uses it to encrypt
saved connection passwords. Metabase keeps working after a RESTORE, because
its access is a role membership, not per-table grants.

### Metabase dashboards inside Odoo (`tbip_metabase_api`)

This module adds a **Metabase Dashboards** app to Odoo. It shows Metabase
dashboards inside Odoo through signed (JWT) embedding, with per-dashboard
group access. It needs PyJWT, which `docker/Dockerfile` installs.

1. Install it with the pipeline: `MODULES` = `tbip_metabase_api`,
   `ACTION` = `INSTALL`.
2. In Metabase, under *Admin settings*:
   - **Authentication → API keys**: create an API key.
   - **Embedding → Static embedding**: enable it and copy the embedding
     secret key.
3. In Odoo, **Settings → Metabase Dashboard (API)**:
   - **Metabase Site URL:** `https://bi.uat.example.com`. Browsers and the
     Odoo server both use it.
   - Paste the API key and the embedding secret key, then **Save**.
   - Click **Test Connection**, then **Sync Dashboards from Metabase**.
4. In Metabase, publish each dashboard for embedding: open the dashboard,
   then **Share → Embed → Static embedding → Publish**. In Odoo, **Check
   Embedding Status** on the dashboard confirms it.

Users open **Metabase Dashboards → My Dashboards**. Limit a dashboard to
some users with **Allowed Groups** under *Configuration → Manage
Dashboards*.

### Single sign-on (Keycloak)

Keycloak 26 stores its data in the database `keycloak`. On its first start
it imports the realm **odoo** from `k8s/keycloak-realm.yaml`, with three
clients. Their URLs come from `k8s/sso-config.yaml`:

| Client | Used by | Notes |
|--------|---------|-------|
| `odoo` | Odoo (`tbip_keycloak_sso`) | Public client, implicit flow, redirect `https://odoo.uat.example.com/auth_oauth/signin` |
| `grafana` | Grafana on uat-monitor-01 | Confidential; client roles `admin`, `editor`, `viewer` become Grafana roles |
| `wso2-apim` | WSO2 API Manager key manager | Confidential; its service account may manage clients |

Keycloak imports the realm only once. If a URL changes later, edit the
client in the admin console (**Clients → … → Settings**).

The bootstrap admin (`admin`) is meant to be temporary:

1. Create your own administrator in the **master** realm.
2. Delete `admin`.

Self-registration in the **odoo** realm is off. Create users under
**odoo → Users**, give each an e-mail address and tick **Email verified**.

**Odoo.** Install `tbip_keycloak_sso` with the pipeline (`ACTION=INSTALL`).
It depends on Odoo's `auth_oauth`, creates the provider **Keycloak** from
`sso-config`, and adds a **Log in with Keycloak** button to the login page.

- On the first Keycloak login, the account is linked to the Odoo user
  whose login or e-mail equals the Keycloak user's **verified** e-mail
  (exactly one match). After that, the link is by Keycloak user id, so a
  later e-mail change doesn't matter.
- Without a matching Odoo user the login is refused. The exception is when
  **Settings → Permissions → Customer Account: Free sign up** is on; then a
  portal user is created.
- Only tokens issued to the `odoo` client are accepted.

**Grafana.** With the `GF_AUTH_GENERIC_OAUTH_*` lines in `.env` (step 14.3),
Grafana shows **Sign in with Keycloak** and creates users on their first
login.

- Give users the `grafana` client role `admin` or `editor` in Keycloak:
  **Users → … → Role mapping → Assign role → Filter by clients**.
- Everyone else is a Viewer.
- The local `admin` login keeps working.

### WSO2 API Manager

WSO2 API Manager 4.7.0 runs all-in-one. Its data is in `wso2am_db` and
`wso2shared_db` (role `wso2am`).

| URL | What |
|-----|------|
| `https://apim.uat.example.com/publisher` | Create and publish APIs |
| `https://apim.uat.example.com/devportal` | Subscribe to APIs and get keys |
| `https://apim.uat.example.com/admin` | Key managers, throttling, settings |
| `https://apim.uat.example.com/carbon` | Users, roles, identity providers |
| `https://api.uat.example.com` | API Gateway |

The `admin` password in `wso2-secret` is used only when the account is
first created. Change it later in the Carbon console.

**Keycloak as key manager.** This lets applications get their OAuth tokens
from Keycloak:

1. In `https://apim.uat.example.com/admin`: **Key Managers → Add New Key
   Manager**, type **Keycloak**, name `Keycloak`.
2. **Well-known URL:**
   `https://sso.uat.example.com/realms/odoo/.well-known/openid-configuration`,
   then **Import**.
3. **Connector configurations:** client ID `wso2-apim`, secret
   `<WSO2_CLIENT_SECRET>`.
4. Save. In the Developer Portal, an application's **Production Keys** tab
   now offers Keycloak.

**Portal login through Keycloak (optional).**

1. Open `https://apim.uat.example.com/carbon` → **Identity Providers →
   Add**, name `Keycloak`. Under **Federated Authenticators → OAuth2/OpenID
   Connect**, enable it and set:
   - client ID `wso2-apim`, with the secret above,
   - authorize URL
     `https://sso.uat.example.com/realms/odoo/protocol/openid-connect/auth`,
   - token URL
     `https://sso.uat.example.com/realms/odoo/protocol/openid-connect/token`,
   - callback URL `https://apim.uat.example.com/commonauth`.
2. Log in to the Publisher and the Developer Portal once, so their service
   providers exist. Then open **Service Providers → apim_publisher** (and
   **apim_devportal**) → **Local & Outbound Authentication** → **Federated
   Authentication** → `Keycloak`.
3. Give the Keycloak users a matching WSO2 role, for example through a
   role claim mapping in the identity provider. Without it they can log in
   but not publish.

---

## 21. Troubleshooting and notes

| Symptom | Look at |
|---------|---------|
| Public site doesn't open | `systemctl status haproxy` and `http://uat-lb-01.uat.internal:8404/stats` (backends UP?), then `kubectl -n traefik get pods`, `kubectl -n odoo18 get ingress` |
| Certificate not issued | `kubectl -n odoo18 describe certificate odoo-tls`, `kubectl -n odoo18 get challenges`. The DNS record must point to the LB and port 80 must be open |
| Odoo pod not starting | `kubectl -n odoo18 describe pod -l app=odoo`, `kubectl -n odoo18 logs deploy/odoo` |
| `ImagePullBackOff` from Harbor | `/etc/rancher/rke2/registries.yaml` on that node; `crictl pull harbor.uat.internal/odoo/odoo18-custom-addons:latest` on the node |
| Odoo can't reach the database | `kubectl -n odoo18 get endpointslice postgres-external` (right IP?), `pg_hba.conf`, `systemctl status postgresql` |
| `odoo-pvc` stays Pending | `kubectl -n longhorn-system get pods`; workers need `open-iscsi`, `nfs-common`, `iscsid` running |
| Node NotReady | `journalctl -u rke2-server` / `-u rke2-agent` on the node |
| Pipeline: `docker login` fails | The CA in `/etc/docker/certs.d/harbor.uat.internal/ca.crt`; `ci` is a member of the `odoo` project |
| Pipeline: `pg_dump` fails | `postgresql-client-16` installed on Jenkins; `psql -h db.uat.internal -U odoo -d postgres` |
| Users logged out after a deploy | Sessions are on the shared filestore; check that `odoo-pvc` is mounted on both pods |

Further notes:

- **Updates.** Ubuntu security updates install automatically. Reboot one
  droplet at a time. For a Kubernetes node, first run
  `kubectl drain <node> --ignore-daemonsets --delete-emptydir-data`, and
  afterwards `kubectl uncordon <node>`.
- **Upgrading RKE2.** Run the same install command with a newer
  `INSTALL_RKE2_VERSION`, one control plane at a time, then the workers.
  Check Rancher's support matrix first.
- **Scaling.** For more users:
  - raise `workers` in `odoo.conf` (about 1 per 6 concurrent users),
  - and/or raise `replicas` in `k8s/odoo.yaml` and add worker droplets
    (steps 3.4, 4, 9.1, 9.4 and 9.5, plus a `server` line in
    `haproxy.cfg`),
  - keep `max_connections` in PostgreSQL above
    `pods × (workers + 2) × db_maxconn`.
- **No automatic database failover.** If uat-pgsql-01 is lost, Odoo is
  down until it's rebuilt from the backups (section 19). For production,
  add a streaming replica; `wal_level = replica` is already set.
- **Secrets.** No password is stored in git. Real values exist only in your
  password sheet, the Kubernetes Secrets, `/etc/...` files on the droplets
  and Jenkins credentials.
