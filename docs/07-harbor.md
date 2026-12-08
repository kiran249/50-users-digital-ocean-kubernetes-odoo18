# Step 7: Harbor, the image store

[⬅ Step 6](06-database.md) · Next: [Step 8: Kubernetes ➡](08-kubernetes.md)

**What you'll do:** install **Harbor** on `uat-harbor-01`, create a
project called `odoo`, and create two Harbor users: one that uploads
images and one that downloads them.

**Why:** Jenkins packs Odoo plus your custom modules into an "image". It
uploads the image to Harbor, and Kubernetes downloads it from there. The
images are kept on the 250 GB extra disk (`/data`).

---

## 7.1 Docker (on uat-harbor-01)

Harbor runs inside Docker. The helper script installs Docker for you:

```bash
ssh uat-harbor-01
```

```bash
/opt/odoo-uat/config/common/install-docker.sh
```

It ends with `Docker 2x.x.x is running.`

## 7.2 The certificate (laptop)

In step 4 you created a certificate for Harbor on the VPN server. Copy it
to the Harbor server through your laptop:

```bash
ssh uat-harbor-01 'mkdir -p /opt/harbor-certs && chmod 700 /opt/harbor-certs'
```

```bash
scp uat-vpn-01:/root/pki/harbor.crt uat-vpn-01:/root/pki/harbor.key .
```

```bash
scp harbor.crt harbor.key uat-harbor-01:/opt/harbor-certs/ && rm harbor.crt harbor.key
```

## 7.3 Download and configure Harbor (on uat-harbor-01)

```bash
ssh uat-harbor-01
```

```bash
cd /opt && curl -fsSLO https://github.com/goharbor/harbor/releases/download/v2.15.5/harbor-online-installer-v2.15.5.tgz
```

```bash
tar xzf harbor-online-installer-v2.15.5.tgz && cd /opt/harbor && cp harbor.yml.tmpl harbor.yml
```

Now fill in the settings file. Replace `<HARBOR_ADMIN_PASSWORD>` and
`<HARBOR_DB_PASSWORD>` with the values from `my-passwords.txt` first:

```bash
sed -i \
  -e 's|^hostname: .*|hostname: harbor.uat.internal|' \
  -e 's|certificate: /your/certificate/path|certificate: /opt/harbor-certs/harbor.crt|' \
  -e 's|private_key: /your/private/key/path|private_key: /opt/harbor-certs/harbor.key|' \
  -e 's|^harbor_admin_password: .*|harbor_admin_password: <HARBOR_ADMIN_PASSWORD>|' \
  -e 's|^  password: root123|  password: <HARBOR_DB_PASSWORD>|' \
  harbor.yml
```

Turn on Harbor's measurements, so monitoring can read them:

```bash
printf '\nmetric:\n  enabled: true\n  port: 9090\n  path: /metrics\n' >> harbor.yml
```

Check your changes:

```bash
grep -nE '^hostname|certificate:|private_key:|^harbor_admin_password|^  password:|^data_volume|^metric' harbor.yml
```

You see `harbor.uat.internal`, the two `/opt/harbor-certs/...` paths,
your two passwords, `data_volume: /data` and `metric:`.

## 7.4 Install (on uat-harbor-01)

The `--with-trivy` option adds a scanner that checks images for known
security problems. This takes a few minutes:

```bash
cd /opt/harbor && ./install.sh --with-trivy
```

```bash
docker compose ps
```

All containers show `healthy` (wait a minute if some say `starting`).
Harbor starts by itself after a reboot.

## 7.5 Project and users (browser)

With the VPN on, open `https://harbor.uat.internal` and log in as `admin`
with `<HARBOR_ADMIN_PASSWORD>`. Then:

1. **Projects → New Project**: name `odoo`, *Access Level* not ticked
   (private).
2. **Administration → Users → New User**:
   - user `ci`, password `<HARBOR_CI_PASSWORD>`. Jenkins uses it to upload.
   - user `k8s-pull`, password `<HARBOR_PULL_PASSWORD>`. Kubernetes uses
     it to download.

   (Harbor also asks for an e-mail and a full name. Any value works.)
3. **Projects → odoo → Members → + User**:
   - `ci` with role **Maintainer**
   - `k8s-pull` with role **Limited Guest**
4. **Projects → odoo → Configuration**: tick *Automatically scan images on
   push*, then **Save**.
5. Optional, **Projects → odoo → Policy → Tag Retention**: keep the 30
   most recently pushed images, so old builds don't fill the disk.

---

## ✅ Check

Log in to Harbor from the Jenkins server. This also installs Docker there,
which Jenkins needs anyway:

```bash
ssh uat-jenkins-01
```

```bash
/opt/odoo-uat/config/common/install-docker.sh
```

```bash
docker login harbor.uat.internal -u ci
```

Type `<HARBOR_CI_PASSWORD>` when asked. It says `Login Succeeded`. Then:

```bash
docker logout harbor.uat.internal
```

**If something goes wrong**

- *`x509: certificate signed by unknown authority`*: the CA from step 4.6
  is missing on this server. Run `ls /usr/local/share/ca-certificates/`;
  it must list `uat-ca.crt`. Then run `systemctl restart docker` and try
  again.
- *Harbor's install stops with an error about `harbor.yml`*: open it with
  `nano /opt/harbor/harbor.yml`, compare with 7.3, fix it, and run
  `./install.sh --with-trivy` again.

Next: [Step 8: Kubernetes ➡](08-kubernetes.md)
