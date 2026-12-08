# Step 2: Create the 13 servers in DigitalOcean

[⬅ Step 1](01-get-ready.md) · Next: [Step 3: Prepare the servers ➡](03-prepare-servers.md)

**What you'll do:** click through the DigitalOcean website
(https://cloud.digitalocean.com) to create the private network, the 13
servers, their extra disks, two fixed public addresses, the firewalls and
the DNS records.

**Why:** these are the building blocks everything else runs on.

> 💡 Pick **one region** close to your users (e.g. Bangalore `BLR1`,
> Frankfurt `FRA1`, New York `NYC3`, Singapore `SGP1`) and use it for
> **everything** below.

---

## 2.1 Project

A project is just a folder that groups your resources.

1. Left menu → **Projects** → **New Project**.
2. Name: `Odoo UAT`. Purpose: *Web Application*. Environment: *Staging*.
3. Create everything below inside this project. Choose it at the top of
   each "Create" page.

## 2.2 Private network (VPC)

1. **Networking** → **VPC** → **Create VPC Network**.
2. Region: your region.
3. IP range: choose **Configure my own** and type `10.110.0.0/20`.
4. Name: `uat-vpc`. Click **Create**.

> All files in this repository assume `10.110.0.0/20`. Please keep it.

## 2.3 Upload your SSH key

1. **Settings** → **Security** → **Add SSH Key**.
2. On your laptop, show your public key and copy all of the output:
   ```bash
   cat ~/.ssh/id_ed25519.pub
   ```
3. Paste it, name it `uat-admin`, then click **Add SSH Key**.

## 2.4 Create the droplets

Click **Create** → **Droplets** once for each row in the table. These
settings are the **same for all 13**:

- **Region:** your region
- **VPC network:** `uat-vpc`
- **Image:** Ubuntu **24.04 (LTS) x64**
- **Authentication:** SSH Key → tick `uat-admin`
- **Advanced options / Additional options:** tick **Monitoring**
- **Hostname:** the name from the table

These settings **differ per droplet**:

| Hostname | Droplet type | Size | Add volume? | Tags |
|----------|--------------|------|-------------|------|
| `uat-vpn-01` | Basic → Regular | 1 vCPU, 2 GB, 50 GB ($12) | no | `uat`, `uat-vpn` |
| `uat-lb-01` | Basic → Regular | 2 vCPU, 4 GB, 80 GB ($24) | no | `uat`, `uat-lb` |
| `uat-k8s-cp01` | Basic → Regular | 2 vCPU, 4 GB, 80 GB ($24) | no | `uat` |
| `uat-k8s-cp02` | Basic → Regular | 2 vCPU, 4 GB, 80 GB ($24) | no | `uat` |
| `uat-k8s-cp03` | Basic → Regular | 2 vCPU, 4 GB, 80 GB ($24) | no | `uat` |
| `uat-k8s-wk01` | General Purpose | 4 vCPU, 16 GB ($126) | **200 GB** | `uat` |
| `uat-k8s-wk02` | General Purpose | 4 vCPU, 16 GB ($126) | **200 GB** | `uat` |
| `uat-pgsql-01` | General Purpose | 4 vCPU, 16 GB ($126) | **200 GB** | `uat` |
| `uat-rancher-01` | Basic → Regular | 4 vCPU, 8 GB, 160 GB ($48) | no | `uat` |
| `uat-jenkins-01` | Basic → Regular | 4 vCPU, 8 GB, 160 GB ($48) | no | `uat` |
| `uat-harbor-01` | Basic → Regular | 2 vCPU, 4 GB, 80 GB ($24) | **250 GB** | `uat` |
| `uat-monitor-01` | Basic → Regular | 4 vCPU, 8 GB, 160 GB ($48) | **100 GB** | `uat` |
| `uat-backup-01` | Basic → Regular | 2 vCPU, 4 GB, 80 GB ($24) | **500 GB** | `uat` |

**Adding a volume (extra disk):** on the droplet page, click **Add Volume**
and enter the size. Under *Choose configuration options*, choose
**Automatically Format & Mount** and **Ext4**. Step 3 moves the disk to the
right folder for you.

> Want only 1 Kubernetes manager to save money? Skip `uat-k8s-cp02` and
> `uat-k8s-cp03`. Each later guide tells you what to skip.

## 2.5 Write down the private IPs

Open each droplet. Under **Networking** you'll see its **Private IP**
(starts with `10.110.`). Write all 13 into `my-servers.txt`.

## 2.6 Fixed public addresses (Reserved IPs)

A reserved IP is a public address that stays the same even if you rebuild
the server.

1. **Networking** → **Reserved IPs**.
2. Create one and assign it to **`uat-vpn-01`**. Write it down as
   `VPN_RESERVED_IP`.
3. Create one and assign it to **`uat-lb-01`**. Write it down as
   `LB_RESERVED_IP`.

## 2.7 Firewalls

Firewalls decide who may connect to which server. We want: **nothing**
from the internet, except the VPN (for you) and the web ports on the load
balancer (for users).

Find your own public IP address at https://ifconfig.me. You'll need it for
firewall 2.

**Networking** → **Firewalls** → **Create Firewall**, three times:

**Firewall 1: `uat-internal`** (servers may talk to each other)
- Inbound rules:
  - **delete** the default SSH rule;
  - add *All TCP*, sources `10.110.0.0/20`;
  - add *All UDP*, sources `10.110.0.0/20`;
  - add *ICMP*, sources `10.110.0.0/20`.
- Outbound rules: leave as they are.
- Apply to droplets: tag **`uat`**.

**Firewall 2: `uat-vpn-public`** (you can reach the VPN server)
- Inbound rules:
  - *SSH*, sources: **your IP** only (e.g. `203.0.113.10`), remove the
    others;
  - *Custom*, UDP, port `51820`, sources *All IPv4* and *All IPv6*.
- Apply to droplets: tag **`uat-vpn`**.

**Firewall 3: `uat-lb-public`** (users can reach the website)
- Inbound rules: *HTTP* and *HTTPS*, sources *All IPv4* and *All IPv6*.
- Apply to droplets: tag **`uat-lb`**.

> If your home/office IP changes later, edit firewall 2, or you won't be
> able to SSH in.

## 2.8 DNS records

At the company where your domain is registered (or in DigitalOcean under
**Networking → Domains**), add five **A records**, all pointing to your
`LB_RESERVED_IP`:

| Name | Type | Value |
|------|------|-------|
| `odoo.uat` | A | `LB_RESERVED_IP` |
| `sso.uat` | A | `LB_RESERVED_IP` |
| `bi.uat` | A | `LB_RESERVED_IP` |
| `apim.uat` | A | `LB_RESERVED_IP` |
| `api.uat` | A | `LB_RESERVED_IP` |

This gives `odoo.uat.mycompany.com` and so on. Only `odoo` is required; the
others are for the optional extras.

---

## ✅ Check

- [ ] 13 droplets (or 11 with 1 manager) are listed, all with **Ubuntu 24.04**, in `uat-vpc`
- [ ] The 6 volumes are attached (**Volumes** page)
- [ ] 2 reserved IPs are assigned
- [ ] 3 firewalls exist, each showing the right droplets
- [ ] From your laptop, this shows your load balancer IP (DNS can take up to an hour):
  ```bash
  nslookup odoo.uat.mycompany.com
  ```

Next: [Step 3: Prepare the servers ➡](03-prepare-servers.md)
