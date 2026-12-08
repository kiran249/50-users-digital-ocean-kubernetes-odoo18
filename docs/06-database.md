# Step 6: Database (PostgreSQL)

[⬅ Step 5](05-load-balancer.md) · Next: [Step 7: Harbor ➡](07-harbor.md)

**What you'll do:** install PostgreSQL 16 on `uat-pgsql-01`, tune it for
50 users, and create a login (a "role") for each app.

**Why:** all of Odoo's data lives here. It has its own big server so it's
fast, and its data sits on the 200 GB extra disk.

---

## 6.1 Install (on uat-pgsql-01)

```bash
ssh uat-pgsql-01
```

First make sure the extra disk is in place. This must show about `196G`:

```bash
df -h /var/lib/postgresql
```

```bash
apt-get install -y postgresql-16 postgresql-contrib prometheus-postgres-exporter
```

## 6.2 Settings (on uat-pgsql-01)

Copy the two ready-made files:

- `90-odoo-uat.conf`: memory and performance settings for this server size.
- `pg_hba.conf`: who may connect. Only our private network, with a
  password.

```bash
cp /opt/odoo-uat/config/postgres/90-odoo-uat.conf /etc/postgresql/16/main/conf.d/
```

```bash
cp /opt/odoo-uat/config/postgres/pg_hba.conf /etc/postgresql/16/main/pg_hba.conf
```

```bash
chown postgres:postgres /etc/postgresql/16/main/conf.d/90-odoo-uat.conf /etc/postgresql/16/main/pg_hba.conf
```

```bash
systemctl restart postgresql && systemctl enable postgresql
```

## 6.3 Create the app logins (on uat-pgsql-01)

The script `create-roles.sql` creates one login per app, each with only
the rights it needs:

| Login | Used by | Can do |
|-------|---------|--------|
| `odoo` | Odoo | create and own its database |
| `metabase`, `keycloak`, `wso2am` | the optional extras | own their own databases (Metabase can also *read* Odoo's data) |
| `monitoring` | Grafana graphs | read statistics only |
| `backup` | nightly backups | read everything, change nothing |

Replace the six `<...>` values with the ones from `my-passwords.txt`, then
run:

```bash
cd /tmp && sudo -u postgres psql -v ON_ERROR_STOP=1 \
  -v odoo_pw='<PG_ODOO_PASSWORD>' \
  -v metabase_pw='<PG_METABASE_PASSWORD>' \
  -v keycloak_pw='<PG_KEYCLOAK_PASSWORD>' \
  -v wso2_pw='<PG_WSO2_PASSWORD>' \
  -v monitoring_pw='<PG_MONITORING_PASSWORD>' \
  -v backup_pw='<PG_BACKUP_PASSWORD>' \
  -f /opt/odoo-uat/config/postgres/create-roles.sql
```

It's safe to run again, for example to change a password. You don't
create Odoo's database here: Odoo creates `odoo-uat` itself in step 10.

## 6.4 Let monitoring read the statistics (on uat-pgsql-01)

Replace `<PG_MONITORING_PASSWORD>` in this command, then run it. It fills
in this server's private IP for you:

```bash
cat > /etc/default/prometheus-postgres-exporter <<EOT
DATA_SOURCE_NAME='postgresql://monitoring:<PG_MONITORING_PASSWORD>@localhost:5432/postgres?sslmode=disable'
ARGS="--web.listen-address=$(getent hosts uat-pgsql-01 | awk '{print $1}'):9187"
EOT
chmod 640 /etc/default/prometheus-postgres-exporter
systemctl restart prometheus-postgres-exporter && systemctl enable prometheus-postgres-exporter
```

---

## ✅ Check

On `uat-pgsql-01`:

```bash
sudo -u postgres psql -c "SHOW shared_buffers" -c "SHOW max_connections"
```

It shows `4GB` and `300`.

```bash
curl -s http://db.uat.internal:9187/metrics | grep '^pg_up'
```

It shows `pg_up 1`.

From **another** server, check that the `odoo` login works over the
network:

```bash
ssh uat-jenkins-01
```

```bash
apt-get install -y postgresql-client-16
```

```bash
PGPASSWORD='<PG_ODOO_PASSWORD>' psql -h db.uat.internal -U odoo -d postgres -c 'SELECT 1'
```

It prints a small table with `1`.

**If something goes wrong**

- *`password authentication failed`*: run 6.3 again with the right
  password.
- *`Connection refused` / timeout*: check that PostgreSQL is running
  (`systemctl status postgresql`). Firewall 1 must allow the private
  network.

Next: [Step 7: Harbor ➡](07-harbor.md)
