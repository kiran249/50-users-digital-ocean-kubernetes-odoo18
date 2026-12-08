# Odoo 18 for 50 users on DigitalOcean: a beginner's guide

This project helps you build a **test (UAT) copy of Odoo 18** for about
**50 people working at the same time**, on **13 servers** at DigitalOcean.

You build it yourself by following small, numbered guides. Each guide tells
you:

- **what** you are about to do and **why**,
- the **commands** to copy and paste,
- how to **check that it worked**,
- what to do **if something goes wrong**.

You don't need to be an expert. You do need to be comfortable opening a
terminal and copy-pasting commands. Plan for **one or two days** in total.

---

## The big picture

```
   Your users (browser)                 You, the administrator (laptop)
          │                                         │
          │ https://odoo.your-domain.com            │ VPN (private tunnel)
          ▼                                         ▼
   ┌──────────────┐                         ┌──────────────┐
   │ Load balancer│                         │     VPN      │
   └──────┬───────┘                         └──────┬───────┘
          │            Private network (only our servers)
   ───────┼────────────────────────────────────────┼─────────────────────
          ▼                                         ▼
   ┌──────────────────────────┐   Admin tools, reachable only through the VPN:
   │ Kubernetes cluster       │     Rancher  - see and manage the cluster
   │ (5 servers)              │     Jenkins  - install your Odoo modules
   │   Odoo runs here, twice, │     Harbor   - stores your Odoo images
   │   so one can fail        │     Grafana  - graphs and alerts
   └────────────┬─────────────┘     Backup   - nightly copies of everything
                ▼
   ┌──────────────────────────┐
   │ PostgreSQL database      │  Odoo's data lives here
   └──────────────────────────┘
```

**In one sentence:** users open Odoo in the browser. The load balancer sends
them to Odoo, which runs inside Kubernetes and keeps its data in PostgreSQL.
Every other server is a tool for you, the administrator.

---

## The 13 servers, in plain words

| # | Server | What it is for | Size | Extra disk | $/month |
|---|--------|----------------|------|-----------:|--------:|
| 1 | `uat-vpn-01` | The **door for administrators**: your laptop connects here to reach everything private | 1 CPU, 2 GB | – | 12 |
| 2 | `uat-lb-01` | The **front door for users**: receives web traffic and passes it to Odoo | 2 CPU, 4 GB | – | 24 |
| 3 | `uat-k8s-cp01` | **Kubernetes manager** #1: decides where apps run | 2 CPU, 4 GB | – | 24 |
| 4 | `uat-k8s-cp02` | Kubernetes manager #2 (backup manager) | 2 CPU, 4 GB | – | 24 |
| 5 | `uat-k8s-cp03` | Kubernetes manager #3 (backup manager) | 2 CPU, 4 GB | – | 24 |
| 6 | `uat-k8s-wk01` | **Kubernetes worker** #1: Odoo actually runs here | 4 CPU, 16 GB | 200 GB | 146 |
| 7 | `uat-k8s-wk02` | Kubernetes worker #2: a second Odoo runs here | 4 CPU, 16 GB | 200 GB | 146 |
| 8 | `uat-pgsql-01` | The **database** (PostgreSQL): all of Odoo's data | 4 CPU, 16 GB | 200 GB | 146 |
| 9 | `uat-rancher-01` | **Rancher**: a web page to look inside Kubernetes | 4 CPU, 8 GB | – | 48 |
| 10 | `uat-jenkins-01` | **Jenkins**: one click to install or update your Odoo modules | 4 CPU, 8 GB | – | 48 |
| 11 | `uat-harbor-01` | **Harbor**: a private store for your Odoo "images" (packages) | 2 CPU, 4 GB | 250 GB | 49 |
| 12 | `uat-monitor-01` | **Monitoring**: graphs, health checks and alerts | 4 CPU, 8 GB | 100 GB | 58 |
| 13 | `uat-backup-01` | **Backups**: a copy of the data every night | 2 CPU, 4 GB | 500 GB | 74 |
| | | | **37 CPU, 98 GB** | **1,450 GB** | **$823** |

> **Why 3 Kubernetes managers?** Managers vote on decisions, and they need
> a majority. With 3, one can break and the other 2 still win the vote. With
> 2, if one breaks the other has no majority and everything stops. So use
> **3**, or **1** if you want to save $48 a month (no spare manager). Never
> use 2.

> **Is 4 CPU / 16 GB enough for 50 users?** Yes. Odoo runs twice (once per
> worker), with 5 "workers" each, so 10 in total. A common rule is one
> worker for every 6 people working at the same time.

---

## Words you will meet

| Word | Meaning |
|------|---------|
| **Droplet** | DigitalOcean's name for a server (a virtual computer). |
| **VPC / private network** | A network only our 13 servers share. Not reachable from the internet. |
| **VPN (WireGuard)** | A private tunnel from your laptop into the private network. |
| **Load balancer (HAProxy)** | Receives users' web traffic and spreads it over the two Odoo copies. |
| **Kubernetes (RKE2)** | Software that runs apps in "containers" on several servers, and restarts them if they crash. RKE2 is the Kubernetes version we use. |
| **Pod** | One running copy of an app inside Kubernetes. We run 2 Odoo pods. |
| **Container image** | A packaged app (Odoo + your modules), ready to run. |
| **Harbor** | Where we store our images. Like a private app store. |
| **Jenkins** | Automation: builds the image with your modules and installs them in Odoo. |
| **Rancher** | A friendly web page to see what runs in Kubernetes. |
| **Traefik** | The "receptionist" inside Kubernetes: sends each web address to the right app. |
| **cert-manager / Let's Encrypt** | Gets free HTTPS certificates (the padlock in the browser) automatically. |
| **Longhorn** | Disk storage inside Kubernetes, copied on both workers so nothing is lost if one fails. |
| **PostgreSQL** | The database Odoo uses. |
| **Prometheus / Grafana** | Prometheus collects measurements; Grafana shows them as graphs. |
| **SSH** | How you log in to a server's command line from your laptop. |
| **Jump host** | A server you pass through to reach the others (our VPN server). |

---

## Follow these guides in order

Tick each one off as you go. Every guide ends with a **"✅ Check"** section.
Don't move on until the check passes.

| Step | Guide | Time |
|-----:|-------|-----:|
| 1 | [Get ready: accounts, tools, passwords](docs/01-get-ready.md) | 30 min |
| 2 | [Create the 13 servers in DigitalOcean](docs/02-create-servers.md) | 1 h |
| 3 | [Log in to the servers and prepare them](docs/03-prepare-servers.md) | 45 min |
| 4 | [VPN: your private tunnel](docs/04-vpn.md) | 30 min |
| 5 | [Load balancer: the front door](docs/05-load-balancer.md) | 10 min |
| 6 | [Database: PostgreSQL](docs/06-database.md) | 20 min |
| 7 | [Harbor: the image store](docs/07-harbor.md) | 30 min |
| 8 | [Kubernetes: the cluster](docs/08-kubernetes.md) | 1 h |
| 9 | [Odoo: put it online](docs/09-odoo.md) | 30 min |
| 10 | [Jenkins: install your modules](docs/10-jenkins.md) | 45 min |
| 11 | [Rancher: look inside the cluster](docs/11-rancher.md) | 15 min |
| 12 | [Monitoring: graphs and alerts](docs/12-monitoring.md) | 30 min |
| 13 | [Backups: nightly copies](docs/13-backups.md) | 30 min |
| 14 | [Final check](docs/14-final-check.md) | 20 min |

**Optional extras** (add them any time after step 10):

- [Metabase: reports and dashboards](docs/optional/metabase.md)
- [Keycloak: one login for Odoo and Grafana](docs/optional/keycloak.md)
- [WSO2: API manager](docs/optional/wso2.md)

**Everyday tasks:**

- [Install or update Odoo modules](docs/how-to/deploy-modules.md)
- [Undo a bad update (rollback)](docs/how-to/rollback.md)
- [Restore from the nightly backups](docs/how-to/restore-from-backup.md)
- [Something is wrong: troubleshooting](docs/how-to/troubleshooting.md)

---

## What is in this repository

```
docs/            The guides (start with docs/01-get-ready.md)
config/          Ready-made settings files. The guides tell you where to copy each one.
  common/          for every server
  vpn/  lb/  postgres/  rke2/  monitoring/  backup/
k8s/             Files that describe the apps for Kubernetes (Odoo, and the optional extras)
custom-addons/   Your own Odoo modules
docker/          Recipe for the Odoo image (Odoo 18 + your modules)
ci/  Jenkinsfile The automation Jenkins runs
```

**Placeholders.** In guides and files, anything written like `<THIS>` must
be replaced with your own value. `uat.example.com` (in files) and `uat.mycompany.com` (in the guides)
mean **your** domain.
