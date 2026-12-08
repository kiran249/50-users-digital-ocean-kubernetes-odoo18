# How to: undo a deployment (rollback)

[Back to the start](../../README.md)

Before changing anything, every Jenkins run saves the state **as it was
just before**: the database, the attachments and the image that was
running. These files are kept with the build in Jenkins.

So: **to undo build number N, restore build N.**

Example: build 12 upgraded a module and now something is broken.
Restoring build 12 brings back the database, attachments and modules from
just before build 12 ran.

> ⚠️ Everything users did *after* build N started is lost (new orders,
> edits, ...). Warn them first.

## Steps (browser)

1. In Jenkins, find the number of the build that caused the problem (the
   list at the bottom left of the job page).
2. **Build with Parameters**:
   - `ACTION`: **RESTORE**
   - `RESTORE_BUILD`: that number, e.g. `12`
   - leave `MODULES` and `RESTORE_IMAGE` empty
3. **Build**.

What it does:

1. Checks build N's saved files, and that its image still exists in
   Harbor. If the image was deleted, it rebuilds it.
2. Takes a fresh safety copy of the current state. So the restore itself
   can be undone, by restoring **this** run's number.
3. Stops Odoo, puts back the database and attachments, and starts Odoo on
   the old image.

Odoo is unavailable for a few minutes during step 3.

## ✅ Check

The build is green, and Odoo works as before build N.

**If it fails:** if a check in step 1 fails, nothing was changed. If it
fails later, Odoo is left **stopped** on purpose, rather than running on
half-restored data. Read the *Console Output*, fix the cause, and run the
same restore again.

> Only builds that still exist in Jenkins can be restored. If you set
> *Discard old builds* (step 10.5), older builds are gone. Then use the
> nightly backups: [Restore from backup](restore-from-backup.md).
