# Optional: Keycloak (one login for everything)

[Back to the start](../../README.md)

**What it is:** Keycloak is a login server ("single sign-on"). Users log
in once with Keycloak and get into Odoo and Grafana without another
password. It runs at `https://sso.uat.mycompany.com`.

**Before you start:** steps 1 to 10 are done (and step 12 for the
Grafana part), and the DNS record `sso.uat`
exists (step 2.8). Its database login and database were already created in
step 6.

On its first start Keycloak loads a ready-made setup (a "realm" called
**odoo**) with three apps already registered:

| App ("client") | Used by |
|----------------|---------|
| `odoo` | the Odoo login button |
| `grafana` | the Grafana login button |
| `wso2-apim` | WSO2, if you install it |

---

## 1. Secret and start (on uat-k8s-cp01)

```bash
ssh uat-k8s-cp01
```

```bash
cd /opt/odoo-uat
```

Replace the four `<...>` values with the ones from `my-passwords.txt`:

```bash
kubectl -n odoo18 create secret generic keycloak-secret \
  --from-literal=KC_DB_PASSWORD='<PG_KEYCLOAK_PASSWORD>' \
  --from-literal=KC_BOOTSTRAP_ADMIN_PASSWORD='<KEYCLOAK_ADMIN_PASSWORD>' \
  --from-literal=GRAFANA_CLIENT_SECRET='<GRAFANA_CLIENT_SECRET>' \
  --from-literal=WSO2_CLIENT_SECRET='<WSO2_CLIENT_SECRET>'
```

```bash
kubectl apply -f k8s/keycloak-realm.yaml -f k8s/keycloak.yaml
```

```bash
kubectl -n odoo18 rollout status deployment/keycloak --timeout=15m
```

## 2. Replace the temporary admin (browser)

1. Open `https://sso.uat.mycompany.com/admin`, log in as `admin` with
   `<KEYCLOAK_ADMIN_PASSWORD>`.
2. In the **master** realm: **Users → Add user**, create your own admin,
   set a password (*Credentials*), and give it the `admin` role (*Role
   mapping → Assign role*).
3. Log out, log in as your new admin, and delete the user `admin`.

## 3. Create users (browser)

Switch to the realm **odoo** (top-left menu). **Users → Add user**:

- fill in the **e-mail**, and switch on **Email verified**,
- *Credentials → Set password*.

People can't register themselves; you create every user.

## 4. Log in to Odoo with Keycloak

1. In Jenkins: `MODULES` = `tbip_keycloak_sso`, `ACTION` = `INSTALL`.
2. Odoo's login page now has a **Log in with Keycloak** button.

How users are matched: the first time, Keycloak's **verified e-mail** must
equal the e-mail (or login) of exactly one Odoo user. So create the user
in Odoo first, with the same e-mail. Without a match, the login is
refused.

## 5. Log in to Grafana with Keycloak (on uat-monitor-01)

Put back the Keycloak lines you removed in step 12.3. In the first line,
replace `<GRAFANA_CLIENT_SECRET>`:

```bash
ssh uat-monitor-01
```

```bash
cd /srv/monitoring && CLIENTSECRET='<GRAFANA_CLIENT_SECRET>'
grep '^GF_AUTH_' env.example | sed "s|<GRAFANA_CLIENT_SECRET>|$CLIENTSECRET|" >> .env
docker compose up -d grafana
```

Grafana now shows **Sign in with Keycloak**. Everyone is a *Viewer*. To
make someone an editor or admin, in Keycloak: **Users → (user) → Role
mapping → Assign role → Filter by clients**, then pick `grafana` `editor`
or `admin`.

> **Monitoring:** if you removed this extra's website check in step 12.1,
> put its two lines back in `/srv/monitoring/prometheus/prometheus.yml` on
> uat-monitor-01 (copy them from `/opt/odoo-uat/config/monitoring/prometheus/prometheus.yml`
> and put your domain in), then
> run `curl -X POST http://localhost:9090/-/reload` there.

## ✅ Check

- `https://sso.uat.mycompany.com/realms/odoo/.well-known/openid-configuration`
  shows a page of text (JSON).
- A Keycloak user can log in to Odoo with the button.

> Keycloak loads the ready-made realm only on its very first start. To
> change an address later, edit the client in the admin console
> (**Clients → ... → Settings**).
