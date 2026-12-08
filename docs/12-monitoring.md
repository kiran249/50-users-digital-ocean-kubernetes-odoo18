# Step 12: Monitoring, graphs and alarms

[⬅ Step 11](11-rancher.md) · Next: [Step 13: Backups ➡](13-backups.md)

**What you'll do:** start **Prometheus** (collects measurements),
**Grafana** (shows them as graphs) and **Alertmanager** (sends alarms) on
`uat-monitor-01`.

**Why:** so you see problems *before* your users do: a full disk, a
server that's down, an expiring certificate, a failed backup.

What gets watched:

| What | Examples |
|------|----------|
| All 13 servers | CPU, memory, disk space, failed services |
| Database | connections, size |
| Load balancer | is each worker / manager reachable |
| Kubernetes | nodes, pods, restarts |
| Websites | is Odoo (and the extras) up, when does the certificate expire |
| Backups | when did each backup last succeed |

---

## 12.1 Docker and the files (on uat-monitor-01)

```bash
ssh uat-monitor-01
```

```bash
/opt/odoo-uat/config/common/install-docker.sh
```

Copy the ready-made settings to the 100 GB disk and create the data
folders:

```bash
cp -r /opt/odoo-uat/config/monitoring/. /srv/monitoring/ && cd /srv/monitoring
```

```bash
mkdir -p data/prometheus data/alertmanager data/grafana prometheus/k8s
```

```bash
chown -R 65534:65534 data/prometheus data/alertmanager && chown -R 472:0 data/grafana
```

Put your domain in. Write the same value as in step 9.1:

```bash
MYDOMAIN='uat.mycompany.com'
sed -i "s/uat\.example\.com/$MYDOMAIN/g" prometheus/prometheus.yml env.example
```

**Did you skip some extras?** Prometheus checks the websites of Metabase
(`bi.`), Keycloak (`sso.`) and WSO2 (`apim.`) too. For each extra you
don't install, delete its two lines (`- targets: ...` and the `labels:`
line under it) in the `http-health` part of the file, or you'll get a
"service down" alarm:

```bash
nano prometheus/prometheus.yml
```

Only 1 Kubernetes manager? Delete the 4 lines about `cp02` and `cp03` in
`prometheus/targets/nodes.yml`.

## 12.2 A read-only key to Kubernetes (on uat-k8s-cp01)

Prometheus reads pod measurements through the cluster. Create a read-only
account for it:

```bash
ssh uat-k8s-cp01
```

```bash
cd /opt/odoo-uat && kubectl apply -f k8s/monitoring/namespace.yaml
```

```bash
kubectl apply -f k8s/monitoring/kube-state-metrics.yaml -f k8s/monitoring/prometheus-access.yaml
```

Save its key (a "token") and the cluster's certificate to two files:

```bash
kubectl -n monitoring get secret prometheus-external-token -o jsonpath='{.data.token}' | base64 -d > /root/prom-token
```

```bash
kubectl -n monitoring get secret prometheus-external-token -o jsonpath='{.data.ca\.crt}' | base64 -d > /root/prom-ca.crt
```

Now move both files to the monitoring server, through your laptop
(**laptop**):

```bash
scp uat-k8s-cp01:/root/prom-token uat-k8s-cp01:/root/prom-ca.crt .
```

```bash
scp prom-token uat-monitor-01:/srv/monitoring/prometheus/k8s/token && scp prom-ca.crt uat-monitor-01:/srv/monitoring/prometheus/k8s/ca.crt
```

Clean up the copies:

```bash
rm prom-token prom-ca.crt && ssh uat-k8s-cp01 rm /root/prom-token /root/prom-ca.crt
```

```bash
ssh uat-monitor-01 'chown 65534:65534 /srv/monitoring/prometheus/k8s/* && chmod 600 /srv/monitoring/prometheus/k8s/token'
```

## 12.3 Grafana's password (on uat-monitor-01)

```bash
ssh uat-monitor-01
```

```bash
cd /srv/monitoring && cp env.example .env && chmod 600 .env
```

Remove the "log in with Keycloak" lines for now. (The
[Keycloak guide](optional/keycloak.md) adds them back if you want it.)

```bash
sed -i '/^GF_AUTH_/d' .env
```

Set the admin password. In the first line, replace
`<GRAFANA_ADMIN_PASSWORD>` with the value from `my-passwords.txt`:

```bash
GRAFANAPW='<GRAFANA_ADMIN_PASSWORD>'
sed -i "s|<GRAFANA_ADMIN_PASSWORD>|$GRAFANAPW|" .env
```

## 12.4 Alarms by e-mail or Slack (optional)

Alarms always show up in Grafana (*Alerting*) and on the Alertmanager page.
To also get an e-mail or a Slack message, fill in
`/srv/monitoring/alertmanager/alertmanager.yml`. The file has examples.

## 12.5 Start (on uat-monitor-01)

```bash
cd /srv/monitoring && docker compose up -d
```

```bash
docker compose ps
```

All four (`prometheus`, `alertmanager`, `grafana`, `blackbox`) show `Up`.

---

## ✅ Check

With the VPN on:

- **Prometheus:** open `http://prometheus.uat.internal:9090/targets`.
  Every line is **UP** (green). The backup lines turn green after step 13.
- **Grafana:** open `http://grafana.uat.internal:3000`, log in as `admin`
  with `<GRAFANA_ADMIN_PASSWORD>`. The **Odoo UAT** dashboard opens with
  graphs filled in.
- **Alertmanager:** `http://grafana.uat.internal:9093`.

The alarms are defined in `prometheus/alerts.yml`. The main ones:

| Alarm | Means |
|-------|-------|
| `ServiceDown` | a website (Odoo, Harbor, Jenkins, ...) failed its check for 3 minutes |
| `CertificateExpiringSoon` | an HTTPS certificate expires in under 14 days |
| `HostDown` | a server doesn't answer |
| `DiskAlmostFull`, `MemoryAlmostFull`, `HighCpu` | a server is running out of room |
| `PostgresDown`, `PostgresTooManyConnections` | database problems |
| `BackupTooOld` | a backup hasn't succeeded for 26 hours |
| `KubernetesNodeNotReady`, `PodRestarting`, ... | cluster problems |

**If something goes wrong**

- *A target is DOWN*: hover over its error. `connection refused` means
  the measuring program isn't running on that server
  (`systemctl status prometheus-node-exporter` there).
- *The Kubernetes targets say `401` or `403`*: redo 12.2.
- *Grafana doesn't start*: `docker compose logs grafana | tail -30`.
  Usually the folder rights from 12.1.

> After you change a Prometheus file, reload it:
> `curl -X POST http://localhost:9090/-/reload`. After changing the
> dashboard, run `docker compose restart grafana`.

Next: [Step 13: Backups ➡](13-backups.md)
