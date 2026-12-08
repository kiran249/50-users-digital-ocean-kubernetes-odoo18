# Optional: Metabase (reports and dashboards)

[Back to the start](../../README.md)

**What it is:** Metabase makes charts and dashboards from Odoo's data,
without programming. It runs in the cluster at `https://bi.uat.mycompany.com`.

**Before you start:** steps 1 to 10 are done, and the DNS record `bi.uat`
exists (step 2.8). Its database login and database were already created in
step 6. The `metabase` login can **read** all of Odoo's data, but can't
change anything.

---

## 1. Secret and start (on uat-k8s-cp01)

```bash
ssh uat-k8s-cp01
```

```bash
cd /opt/odoo-uat
```

Replace the two `<...>` values with the ones from `my-passwords.txt`:

```bash
kubectl -n odoo18 create secret generic metabase-secret --from-literal=MB_DB_PASS='<PG_METABASE_PASSWORD>' --from-literal=MB_ENCRYPTION_SECRET_KEY='<METABASE_ENCRYPTION_KEY>'
```

```bash
kubectl apply -f k8s/metabase.yaml
```

```bash
kubectl -n odoo18 rollout status deployment/metabase --timeout=15m
```

> ⚠️ Never change `METABASE_ENCRYPTION_KEY` later: Metabase uses it to
> lock away the passwords it stores.

## 2. Setup (browser)

1. Open `https://bi.uat.mycompany.com` and follow the welcome wizard
   (create your Metabase admin account).
2. **Admin settings → Databases → Add database → PostgreSQL**:

| Field | Value |
|-------|-------|
| Display name | `Odoo UAT` |
| Host | `postgres` |
| Port | `5432` |
| Database name | `odoo-uat` |
| Username | `metabase` |
| Password | `<PG_METABASE_PASSWORD>` |

3. **Save**. Metabase reads the tables. Now you can ask questions and
   build dashboards.

> **Monitoring:** if you removed this extra's website check in step 12.1,
> put its two lines back in `/srv/monitoring/prometheus/prometheus.yml` on
> uat-monitor-01 (copy them from `/opt/odoo-uat/config/monitoring/prometheus/prometheus.yml`
> and put your domain in), then
> run `curl -X POST http://localhost:9090/-/reload` there.

## ✅ Check

```bash
kubectl -n odoo18 get pods -l app=metabase
```

One pod `Running`. `https://bi.uat.mycompany.com` opens with a padlock.

---

## Show Metabase dashboards inside Odoo (optional)

The module `tbip_metabase_api` adds a **Metabase Dashboards** menu to Odoo.

1. In Jenkins, run **Build with Parameters**: `MODULES` =
   `tbip_metabase_api`, `ACTION` = `INSTALL`.
2. In Metabase, **Admin settings**:
   - **Authentication → API keys**: create an API key, copy it.
   - **Embedding → Static embedding**: switch it on, copy the *embedding
     secret key*.
3. In Odoo, **Settings → Metabase Dashboard (API)**:
   - Metabase Site URL: `https://bi.uat.mycompany.com`
   - paste the API key and the embedding secret key, **Save**,
   - click **Test Connection**, then **Sync Dashboards from Metabase**.
4. In Metabase, for each dashboard: **Share → Embed → Static embedding →
   Publish**.

Users find them under **Metabase Dashboards → My Dashboards**. To limit a
dashboard to some users, set **Allowed Groups** under *Configuration →
Manage Dashboards*.
