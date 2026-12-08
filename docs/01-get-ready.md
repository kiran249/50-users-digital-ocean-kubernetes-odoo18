# Step 1: Get ready

[⬅ Back to the overview](../README.md) · Next: [Step 2: Create the servers ➡](02-create-servers.md)

**What you'll do:** collect the accounts and tools you need, and create all
passwords in one go.

**Why:** later steps ask for these again and again. Having them in one file
saves a lot of time.

---

## 1.1 What you need

| Thing | Why |
|-------|-----|
| A **DigitalOcean account** | To rent the 13 servers. New accounts may be limited to fewer droplets: open a support ticket and ask for a limit of at least 15. |
| A **domain name** (e.g. `mycompany.com`) where you can add DNS records | So users can open `https://odoo.uat.mycompany.com` |
| A **laptop** with a terminal | macOS/Linux: the built-in Terminal. Windows: install **Git for Windows** and use **Git Bash**. |
| The **WireGuard** app | For the VPN. Download it from https://www.wireguard.com/install/ |
| A **GitHub** account with access to this repository | Jenkins downloads the code from here |
| A **password manager** (e.g. Bitwarden, 1Password, KeePass) | To keep the passwords safe |

## 1.2 Create your SSH key (your "login key")

An SSH key is a pair of files: a **private** key that stays on your laptop,
and a **public** key that you give to the servers. It replaces a password
for logging in.

Check whether you already have one:

```bash
ls ~/.ssh/id_ed25519.pub
```

If it says "No such file", create one. Press Enter at every question:

```bash
ssh-keygen -t ed25519
```

## 1.3 Get a copy of this repository on your laptop

```bash
git clone https://github.com/kiran249/50-users-digital-ocean-kubernetes-odoo18.git
```

```bash
cd 50-users-digital-ocean-kubernetes-odoo18
```

From now on, commands marked **(laptop)** run in this folder.

## 1.4 Create all passwords at once (laptop)

This creates a file `my-passwords.txt` with a strong random value for
everything:

```bash
{
for name in RKE2_TOKEN PG_ODOO_PASSWORD PG_METABASE_PASSWORD PG_KEYCLOAK_PASSWORD \
            PG_WSO2_PASSWORD PG_MONITORING_PASSWORD PG_BACKUP_PASSWORD ODOO_MASTER_PASSWORD \
            METABASE_ENCRYPTION_KEY KEYCLOAK_ADMIN_PASSWORD GRAFANA_CLIENT_SECRET \
            WSO2_CLIENT_SECRET WSO2_ADMIN_PASSWORD RANCHER_BOOTSTRAP_PASSWORD GRAFANA_ADMIN_PASSWORD; do
  echo "$name=$(openssl rand -hex 24)"
done
# Harbor wants upper case, lower case and digits:
for name in HARBOR_ADMIN_PASSWORD HARBOR_DB_PASSWORD HARBOR_CI_PASSWORD HARBOR_PULL_PASSWORD; do
  echo "$name=$(openssl rand -hex 12)Aa1"
done
} > my-passwords.txt
```

```bash
cat my-passwords.txt
```

When a guide says `<PG_ODOO_PASSWORD>`, copy the value of
`PG_ODOO_PASSWORD` from this file.

> ⚠️ **Keep `my-passwords.txt` secret.** Put a copy in your password
> manager. Never commit it to git: it is already listed in `.gitignore`.

## 1.5 A notes file for addresses

Create a second file, `my-servers.txt`, and fill it in during step 2:

```
VPN_RESERVED_IP=
LB_RESERVED_IP=
DOMAIN=uat.mycompany.com

# private IPs (step 2.5)
uat-vpn-01=
uat-lb-01=
uat-k8s-cp01=
uat-k8s-cp02=
uat-k8s-cp03=
uat-k8s-wk01=
uat-k8s-wk02=
uat-pgsql-01=
uat-rancher-01=
uat-jenkins-01=
uat-harbor-01=
uat-monitor-01=
uat-backup-01=
```

---

## ✅ Check

- [ ] `~/.ssh/id_ed25519.pub` exists
- [ ] `my-passwords.txt` has 19 lines and is saved in your password manager
- [ ] You know your domain and can add DNS records to it

Next: [Step 2: Create the servers ➡](02-create-servers.md)
