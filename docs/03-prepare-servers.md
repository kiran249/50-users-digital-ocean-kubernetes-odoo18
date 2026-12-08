# Step 3: Log in to the servers and prepare them

[⬅ Step 2](02-create-servers.md) · Next: [Step 4: VPN ➡](04-vpn.md)

**What you'll do:**
1. Set up your laptop so one short command logs you in to any server.
2. Download this repository onto every server.
3. Teach every server the names of the others.
4. Run a preparation script on every server (updates, time zone, extra disk).

**Why:** the firewall only lets you into `uat-vpn-01`. To reach the others,
SSH "jumps" through it automatically. After this step, `ssh uat-pgsql-01`
just works.

> Using only 1 Kubernetes manager? Delete the `uat-k8s-cp02` and
> `uat-k8s-cp03` lines from `config/common/server-list` on your laptop
> now. The loops below read that file.

---

## 3.1 Tell SSH how to reach each server (laptop)

Open (or create) the file `~/.ssh/config` in a text editor, for example:

```bash
nano ~/.ssh/config
```

Paste this, replacing each `10.110.0.x` with the private IP from
`my-servers.txt`, and `<VPN_RESERVED_IP>` with yours:

```
Host uat-vpn-01
    HostName <VPN_RESERVED_IP>
    User root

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

# Every server except the VPN is reached through the VPN server:
Host uat-* !uat-vpn-01
    User root
    ProxyJump uat-vpn-01
```

Save (in nano: `Ctrl+O`, `Enter`, `Ctrl+X`).

Try it. The first time, type `yes` when asked about the "fingerprint":

```bash
ssh uat-vpn-01 hostname
```

```bash
ssh uat-pgsql-01 hostname
```

Each command prints the server's name. Then say `yes` once to every other
server:

```bash
for h in $(cat config/common/server-list); do ssh "$h" hostname; done
```

> 💡 **How to log in to a server:** `ssh uat-pgsql-01`. You are now "on"
> that server; type `exit` to come back to your laptop. In the guides,
> **(on uat-xxx)** means: log in to that server first.

## 3.2 Download this repository onto every server (laptop)

```bash
for h in $(cat config/common/server-list); do
  ssh "$h" "apt-get update -qq && apt-get install -y -qq git >/dev/null && git clone -q https://github.com/kiran249/50-users-digital-ocean-kubernetes-odoo18.git /opt/odoo-uat && echo \$(hostname) ok"
done
```

Every server prints `ok`. The files are now in `/opt/odoo-uat` on each
server.

> If the repository is private, GitHub will refuse. Create a read-only
> **fine-grained personal access token** on GitHub. Then use
> `https://<your-github-user>:<token>@github.com/kiran249/...` as the URL
> in the command.

## 3.3 Teach every server the names of the others (laptop)

The settings files use names like `db.uat.internal` instead of IP
addresses. This step writes those names into each server's `/etc/hosts`
file (a local phone book).

1. Open `config/common/hosts` (in your laptop's copy of the repository)
   and replace every `10.110.0.x` with the real private IP from
   `my-servers.txt`. Save it.
2. Copy it to every server:

```bash
for h in $(cat config/common/server-list); do
  scp config/common/hosts "$h":/tmp/uat-hosts
  ssh "$h" 'printf "manage_etc_hosts: false\n" > /etc/cloud/cloud.cfg.d/99-uat-hosts.cfg
    sed -i -e "/BEGIN uat droplets/,/END uat droplets/d" -e "/^127\.0\.1\.1/d" /etc/hosts
    cat /tmp/uat-hosts >> /etc/hosts
    getent hosts $(hostname) db.uat.internal'
done
```

Every server prints two lines: **its own private IP** with its own name,
then the **database server's IP** with `uat-pgsql-01 ...`.

> Why the extra lines? DigitalOcean rewrites `/etc/hosts` at every boot
> and points each server's own name at `127.0.1.1`. The loop switches that
> off, so your list survives reboots and each name means its private IP.

## 3.4 Run the preparation script on every server (laptop)

The script `config/common/base-setup.sh`:

- installs updates and basic tools,
- sets the server name and time zone,
- turns on automatic security updates,
- installs a small "node-exporter" that the monitoring server reads later,
- moves the extra disk (if the server has one) to the right folder.

Choose your time zone, for example `Asia/Kolkata`, `Europe/Berlin` or
`UTC`:

```bash
TZ_NAME=Asia/Kolkata
```

Servers **without** an extra disk:

```bash
for h in uat-vpn-01 uat-lb-01 uat-k8s-cp01 uat-k8s-cp02 uat-k8s-cp03 uat-rancher-01 uat-jenkins-01; do
  ssh "$h" "HOSTNAME_SET=$h TIMEZONE=$TZ_NAME /opt/odoo-uat/config/common/base-setup.sh"
done
```

Servers **with** an extra disk (the disk goes to a different folder on
each):

```bash
ssh uat-k8s-wk01   "HOSTNAME_SET=uat-k8s-wk01   TIMEZONE=$TZ_NAME DATA_MOUNT=/var/lib/longhorn    /opt/odoo-uat/config/common/base-setup.sh"
ssh uat-k8s-wk02   "HOSTNAME_SET=uat-k8s-wk02   TIMEZONE=$TZ_NAME DATA_MOUNT=/var/lib/longhorn    /opt/odoo-uat/config/common/base-setup.sh"
ssh uat-pgsql-01   "HOSTNAME_SET=uat-pgsql-01   TIMEZONE=$TZ_NAME DATA_MOUNT=/var/lib/postgresql  /opt/odoo-uat/config/common/base-setup.sh"
ssh uat-harbor-01  "HOSTNAME_SET=uat-harbor-01  TIMEZONE=$TZ_NAME DATA_MOUNT=/data                /opt/odoo-uat/config/common/base-setup.sh"
ssh uat-monitor-01 "HOSTNAME_SET=uat-monitor-01 TIMEZONE=$TZ_NAME DATA_MOUNT=/srv/monitoring      /opt/odoo-uat/config/common/base-setup.sh"
ssh uat-backup-01  "HOSTNAME_SET=uat-backup-01  TIMEZONE=$TZ_NAME DATA_MOUNT=/backup              /opt/odoo-uat/config/common/base-setup.sh"
```

(If you skipped cp02/cp03, the first loop just prints an error for them.
That's fine.)

Restart all servers once, so updates take effect:

```bash
for h in $(cat config/common/server-list); do ssh "$h" reboot; done
```

Wait 2 minutes.

---

## ✅ Check

All servers answer:

```bash
for h in $(cat config/common/server-list); do ssh "$h" hostname; done
```

The extra disks are in the right place. Each command shows a line with
the disk size (about 200G, 250G, ...):

```bash
ssh uat-pgsql-01 df -h /var/lib/postgresql
```
```bash
ssh uat-k8s-wk01 df -h /var/lib/longhorn
```
```bash
ssh uat-backup-01 df -h /backup
```

**If something goes wrong**

- *"Connection timed out" on `uat-vpn-01`*: firewall 2 doesn't contain
  your current IP (check https://ifconfig.me).
- *"Permission denied (publickey)"*: the droplet was created without your
  SSH key. Rebuild it with the key selected.
- *"No volume attached"*: attach the volume in DigitalOcean (**Volumes**
  page), then run that server's command again.

Next: [Step 4: VPN ➡](04-vpn.md)
