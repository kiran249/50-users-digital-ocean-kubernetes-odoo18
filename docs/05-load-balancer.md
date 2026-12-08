# Step 5: Load balancer, the front door

[⬅ Step 4](04-vpn.md) · Next: [Step 6: Database ➡](06-database.md)

**What you'll do:** install **HAProxy** on `uat-lb-01` and give it the
ready-made settings file.

**Why:** HAProxy receives every visit to `https://odoo.uat...` and passes
it to Odoo on one of the two Kubernetes workers. If a worker is down,
HAProxy sends everybody to the other one. It also passes the Kubernetes
managers' traffic (ports 6443 and 9345), so the cluster has one stable
address: `k8s-api.uat.internal`.

What the settings file (`config/lb/haproxy.cfg`) does:

| Port | From | Goes to |
|-----:|------|---------|
| 80 | internet | redirects to `https://` (except the certificate checks from Let's Encrypt) |
| 443 | internet | Traefik on the workers. The HTTPS certificate lives in Kubernetes. |
| 6443, 9345 | private network | the Kubernetes managers |
| 8404 | private network | a status page and measurements for monitoring |

---

## 5.1 Install (on uat-lb-01)

```bash
ssh uat-lb-01
```

```bash
apt-get install -y haproxy
```

Using only 1 Kubernetes manager? First delete the four lines that mention
`cp02` or `cp03` in `/opt/odoo-uat/config/lb/haproxy.cfg`
(`nano /opt/odoo-uat/config/lb/haproxy.cfg`).

```bash
cp /opt/odoo-uat/config/lb/haproxy.cfg /etc/haproxy/haproxy.cfg
```

```bash
haproxy -c -f /etc/haproxy/haproxy.cfg
```

It says `Configuration file is valid`. Start it:

```bash
systemctl enable haproxy && systemctl restart haproxy
```

---

## ✅ Check

```bash
systemctl is-active haproxy
```

It says `active`. With the VPN on, open
`http://uat-lb-01.uat.internal:8404/stats` in your browser. All backends
are **red (DOWN)** for now. That's expected: Kubernetes doesn't exist yet.
They turn green in step 8.

Next: [Step 6: Database ➡](06-database.md)
