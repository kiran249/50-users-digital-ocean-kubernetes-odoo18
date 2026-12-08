# How to: deploy new or changed modules

[Back to the start](../../README.md)

Your Odoo modules live in the folder `custom-addons/` of this repository.
Jenkins takes them from the **`main`** branch.

## 1. Put the module in git (laptop)

- **New module:** copy its folder into `custom-addons/`, e.g.
  `custom-addons/my_module/` (with its `__manifest__.py`).
- **Changed module:** edit its files.
- **Needs an extra Python library?** Add it to `docker/Dockerfile`.

Then commit and push to `main`:

```bash
git add custom-addons/my_module
```

```bash
git commit -m "Add my_module"
```

```bash
git push origin main
```

## 2. Run the pipeline (browser)

In Jenkins (`http://jenkins.uat.internal:8080`, VPN on), open the job
`odoo-uat` → **Build with Parameters**:

| Field | What to enter |
|-------|---------------|
| `MODULES` | the module's folder name. Several: separate with commas, e.g. `my_module,other_module` |
| `ACTION` | **INSTALL** for a module that's new in Odoo, **UPGRADE** for one that's already installed |

Click **Build**. It takes 5 to 15 minutes. Users can keep working:
the two Odoo copies are replaced one at a time.

## What happens, step by step

You see these stages in Jenkins:

1. **Checkout**: gets the latest `main`.
2. **Validate Modules**: checks the names you typed exist.
3. **Environment Check**: checks the tools on the Jenkins server.
4. **Build Docker Image**: Odoo plus your modules, tagged with the build
   number.
5. **Push Docker Image**: uploads it to Harbor.
6. **Backup**: saves the database, the attachments and the current
   image, so you can undo this build later.
7. **Install / Upgrade Modules**: Odoo installs or upgrades the modules.
8. **Update and Verify**: switches both Odoo copies to the new image.

## ✅ Check

The build is **green**. In Odoo, *Apps*, the module shows as installed
(remove the *Apps* filter in the search bar to see technical modules).

**Red build?** Click it → **Console Output** and look for the first
`ERROR` line. If it failed in stage 7, Odoo's own error (a Python
traceback) is printed just above it. Nothing was switched over: users
are still on the previous version. Fix the module, push, and run again.

Something wrong after a green build? [Undo it](rollback.md).
