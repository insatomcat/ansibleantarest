# Operating a deployment

## Checking a deployment

`site.yml` asserts a lot while it runs, but only about the machine it is working on. What it cannot check is what exists once every machine is done, and what a machine looks like from somewhere that is not itself. That is `verify.yml`:

```bash
ansible-playbook verify.yml
ansible-playbook verify.yml --tags firewall      # only the rulesets
```

It changes nothing beyond one marker file in the shared `/home`, which the last play removes, so it is safe against a production deployment. Each part skips itself where it does not apply (`slurm_enabled`, `hardening_firewall_enabled`, `hardening_journal_persistent`, `monitoring_enabled`, `selinux_enforcing`):

- **Antares-Web.** Every unit of the stack is `active`, the backend answers `/api/health`, nginx serves the built front-end, with the `config.json` that tells it where the API is, and routes `/api/` to the backend, all of it asked from the controller through the front door, so the answer crosses the firewall and the whole proxy chain rather than a loopback. Somebody can also log in: `antarest_admin_password` is posted to the login form and the token it hands back is used on the API, which is the only check that moves when authentication breaks - a page and a health endpoint are exactly the requests that carry no credentials. Keycloak gets the same pair (a token from the master realm, then the admin API call its console makes on every page) and so does Grafana (a login, then the session it issues). A password the inventory no longer holds is reported rather than failed, since all three seed an account once and are never read again. The other way round, the ports everything behind the front door is published on are checked to be reachable from the machine alone. With Keycloak enabled, its realm answers through the front door, which says at once that it is up, that its database was created and that the realm was imported; the authentication connector, which publishes no port, is asked for its health from inside its own container. When `antarest_data_device` is set, the data directory is checked to really be that volume's mount point and to have its entry in `/etc/fstab`: a stack that answers proves nothing about *where* it is writing, and a volume that did not come back leaves the units on the empty mount point of the boot disk, with an empty database behind a working interface. With the variable empty the state belongs on the boot disk and the check does not apply.
- **The cluster.** `slurmctld` is alive and sees every compute node of the inventory in a healthy state, the cluster is registered in the accounting database, the compute nodes really mount the front-end's `/home` (a marker written on one side and read on the other) and can execute the solvers installed in it, every Xpansion binary finds the libraries it is linked against, and a job submitted exactly the way the backend submits one - over SSH, with the key generated on the web machine, to the `antares` account of the front-end - runs on a compute node.
- **The journal.** `journalctl --header` is asked which files journald is actually writing to, and they have to be under `/var/log/journal` with nothing left under `/run/log/journal/<this machine's id>`. The id is half the question, and an EL 9 is what says so: its cloud images ship a committed `/etc/machine-id` which cloud-init resets on the first boot, so journald writes for five seconds under the image's id, is restarted under the new one and flushes that one alone. The runtime file of the first id stays in `/run` until the next reboot, OFFLINE, holding those five seconds. Nothing writes to it, no flush can move it - journald only ever flushes its own id - and it is not a journal the machine is losing. That is the location itself rather than the drop-in that asked for it, which is the point: a machine whose journal is in the `/run` tmpfs loses, at the next reboot, the log of everything that led to it, and every other check in this file is read out of that journal.
- **SELinux**, on the RedHat family. `getenforce` has to answer `Enforcing`, and `selinux=0` must appear neither in a boot entry nor in `/etc/kernel/cmdline` or `/etc/default/grub`, where the next kernel would pick it up. A machine with SELinux off deploys and passes everything else, which is why it is asked rather than inferred. See [Requirements](requirements.md#what-a-rhel-compatible-target-needs-on-top).

- **The monitoring**, when `monitoring_enabled` is on. Prometheus is asked, on the machine it is bound to, what its targets are doing: every machine of the inventory has to be among them - one that is missing is one whose facts were not in the play that rendered `prometheus.yml`, and nothing else reports that - and every one of them has to be answering. The Slurm exporter gets a question of its own, since it answers whether or not it reached the controller: `slurm_nodes_total` has to exist, which it only does once `sinfo` came back. Grafana is asked for its health through the front door, from the controller, which says at once that the container is up, that the route is there and that Grafana serves itself under the prefix it is given.
- **The firewall.** The three rulesets a deployment produces, checked from both sides. Each port that matters is looked at twice: a daemon is really listening on it, and the controller still cannot reach it while the machines that need it can. **Run this from a machine that is not in the inventory**, which the controller normally is not: a machine of the deployment is in every ruleset's trusted set, and from there every "the world cannot reach this" check is a tautology.

Every deployment gets the login checks, gated or not. With a password list in front of the interface or the consoles (see [The password in front of the password](edge-and-tls.md#the-password-in-front-of-the-password)), give `verify.yml` an account of each tier and its probes keep coming from the controller, through the door, the way a browser would:

```bash
ansible-playbook verify.yml \
    -e antares_edge_basic_auth_probe_user=alice \
    -e antares_edge_basic_auth_probe_password='...' \
    -e antares_edge_basic_auth_admin_probe_user=ops \
    -e antares_edge_basic_auth_admin_probe_password='...'
```

On the command line rather than in the inventory, since these are passwords in the clear and the lists the deployment is configured from hold hashes. Without them, a probe that has to get past a gated door is asked from the machine itself instead, whose loopback the door never challenges. Everything above still gets checked that way except the door's own behaviour: **from a trusted address the gate is off entirely**, so the exemptions it makes for everybody else are not exercised at all, and a missing one goes unnoticed. That is not theoretical, it is how the Keycloak console shipped broken on this branch.

Either way, the door is checked from the controller for what it is: a `401` carrying a `Basic` challenge on the interface, on the Keycloak console and on Grafana. And two checks ask what it forwards, by carrying a basic credential the way a browser does once it has been let through: the answer has to be the service's own rather than a complaint about the `Authorization` header. Put the controller's address in `antares_edge_basic_auth_trusted` to have every probe come from outside again.

**What a stranger sees**, the part an exposure test asks about, is checked from the controller on one path of every route (`verify_exposure_paths`) and on one that exists nowhere:

- with no credential, every path gets the challenge of its tier, and nothing in the answer, headers or body, carries a version or a name from `verify_exposure_names` (the components behind the door; add the application's name once the realm names are neutral, see [The password in front of the password](edge-and-tls.md#the-password-in-front-of-the-password));
- with the account of one tier, every route of the other answers `401`, when both probe accounts are given;
- with `antares_edge_health_path` set, that path answers anybody an empty `204`, and nothing else;
- with a bearer token nothing can validate, the paths under the exempted prefixes (`verify_exposure_bearer_prefixes`: `/api/`, the Keycloak admin API and, with `keycloak_account_public`, the account API) reach the service behind, and every other path still gets the door's challenge. The run prints the list of paths that went through, which is the list an exposure report has to state.

The same playbook runs in CI, on five virtual machines booted on one GitHub runner: see the `slurm` job of `.github/workflows/ci.yml` and `inventory/ci-cluster.yml`. It also runs on the single machine of the `standalone-slurm` job, where the cluster half is the machine itself: two of its checks become tautologies there - the shared `/home` is read on the machine that exported it, and the submitted job lands on the node it was submitted from - and everything else, the firewall included, asks exactly what it asks of a cluster.

## Changing the admin password

`antarest_admin_password` seeds the `admin` row when AntaREST creates it and is never read again: setting it on a deployment that already ran, and re-running the play, changes nothing. The password lives as a bcrypt hash in the `users` table, and the interface has no way to change one, so it is an update in the database:

```bash
HASH=$(podman exec antarest python -c \
  "import bcrypt; print(bcrypt.hashpw(b'the new password', bcrypt.gensalt()).decode())")
podman exec -i postgresql psql -U postgres -d postgres -v h="$HASH" \
  -c "UPDATE users SET _pwd = :'h' WHERE id = 1;"
```

It takes effect on the next login, no restart needed. The variable is still worth setting, for the database the next deployment initializes and for the default-secret check of the [hardening](hardening.md) role.

Creating the first user from the interface is the other thing that surprises: AntaREST inserts its admin with an explicit id and so never advances the sequence the other identities are numbered from, which then hands out that same id and is rejected. The deployment recalls that sequence in `roles/antares_web/tasks/migrate.yml`, before the backend starts, so it does not happen here.

## Daily database dumps

The `db_dump` role, on by default (`db_dump_enabled`), installs a systemd timer that dumps every database of the machine once a day into `db_dump_dir`, `/var/antares-web/data/backups/db` by default, one directory per day:

| File | What it holds |
|---|---|
| `postgres-globals.sql` | The PostgreSQL roles and their passwords, which `pg_dump` leaves out |
| `postgres-postgres.dump` | Antares-Web, in the custom format `pg_restore` reads |
| `postgres-keycloak.dump` | Keycloak, when it is on: realms, users, groups, credentials |
| `mariadb-slurm_acct_db.sql.gz` | The Slurm accounting, on the front-end |
| `SHA256SUMS` | The checksums of the above, `sha256sum -c SHA256SUMS` to check them |

The timer fires at `db_dump_schedule` (01:30, machine time) and is persistent: a machine that was off then dumps at its next boot. That run starts as soon as the database units have, a few seconds before the servers in them accept connections, so the script first waits for each of them, up to `db_dump_wait_seconds` (300). A day is written to a hidden `.partial-` directory and renamed once every dump in it succeeded, so a directory named after a date is complete. `db_dump_retention_days` (30) days are kept, today's included, and only a successful run removes the old ones. A failed run leaves `antares-db-dump.service` failed and removes nothing. Each success writes `antares_db_dump_last_success_timestamp_seconds` and `antares_db_dump_last_size_bytes` to `db_dump_metrics_dir`, for the node exporter's textfile collector and an alert on a dump that stopped coming. That directory is on the system disk, so a machine built or rebuilt from a backup has no such metrics until a dump runs: a deployment that finds none runs one there and then. When the data volume already holds a dump of the day, that run keeps it and only records it: on a machine rebuilt from a backup that day, the dump was made by the machine it replaces, and its Slurm accounting is the copy to restore, which a dump of the new machine's still empty accounting would have replaced.

The dumps stay on the machine, on the data volume, so that whatever backs that volume up carries them. On their own they cover a dropped table, a bad migration or a user deleted by mistake; the loss of the disk is the volume backup's job. The Slurm accounting is the one database whose files live outside the data volume (in the `slurmdb-data` podman volume, on the system disk), so its dump is the only copy of it there.

```bash
systemctl start antares-db-dump.service          # dump now
journalctl -u antares-db-dump                    # what the last runs said
systemctl list-timers antares-db-dump.timer      # when the next one is
```

Restoring a day, as root on the machine. Antares-Web, with the same precautions as a major upgrade below, the backend stopped and the schema empty before the restore:

```bash
D=/var/antares-web/data/backups/db/2026-11-20
systemctl stop antares-web.target
systemctl start postgresql.service
podman exec postgresql psql -v ON_ERROR_STOP=1 -U postgres \
    -c 'DROP SCHEMA public CASCADE; CREATE SCHEMA public;'
podman exec -i postgresql pg_restore -U postgres -d postgres --exit-on-error < $D/postgres-postgres.dump
systemctl start antares-web.target
```

Keycloak, into a database recreated for it:

```bash
systemctl stop keycloak.service
podman exec postgresql psql -v ON_ERROR_STOP=1 -U postgres \
    -c 'DROP DATABASE keycloak' -c 'CREATE DATABASE keycloak OWNER keycloak'
podman exec -i postgresql pg_restore -U postgres -d keycloak --exit-on-error < $D/postgres-keycloak.dump
systemctl start keycloak.service
```

On a rebuilt machine the playbook has created the `keycloak` and `antares_auth_sync` roles again, with the passwords of the inventory. `postgres-globals.sql` is there for a cluster that has lost them. The Slurm accounting, `slurmdbd` stopped:

```bash
systemctl stop slurmdbd
zcat $D/mariadb-slurm_acct_db.sql.gz | podman exec -i slurmdb-mariadb \
    sh -c 'exec mariadb -uroot -p"$MARIADB_ROOT_PASSWORD"'
systemctl start slurmdbd
# On a rebuilt machine, slurmctld registered a cluster of its own before the
# import and wrote its id to its state directory: it would refuse its next
# start with "CLUSTER ID MISMATCH". Drop that id so it takes the one of the
# restored accounting.
rm -f /var/spool/slurm/ctld/clustername
systemctl restart slurmctld
```

To check a dump without touching anything, restore it into a scratch database (`CREATE DATABASE restore_test`, then `pg_restore -d restore_test --no-owner`) and drop it afterwards.

## Major database versions

Third-party images are pinned to majors (`postgres:18`, `mariadb:11`, `redis:8`, `nginx:1.30`, `adminer:5`, `keycloak:26.8`) rather than `latest` to avoid accidental major upgrades. nginx is pinned on a minor because its major is always `1`, and on the stable branch rather than the mainline one, which stops being rebuilt as soon as the next mainline opens. Keycloak too: it has published nothing but `26.x` for two years, and it migrates its own schema on the first start of a new version without migrating back.

Since these tags are also the names of the archives `build.yml` produces, changing one invalidates the whole artifact set: re-run `build.yml` before the next `archive` deployment. The target says so explicitly rather than failing later on a missing image.

The `data/db` directory contains a PostgreSQL cluster of a given major version. PostgreSQL refuses to start on data written by a different major without `pg_upgrade`. If you use `latest`, a future major bump in the tag could silently stop your stack on the next playbook run. `archive` mode does not avoid this risk, it only postpones the problem to the next `build.yml`.

Changing major versions is therefore an explicit operation:

```bash
# dump while the old image is still present, then stop everything
podman exec postgresql pg_dumpall -U postgres > antarest-db.sql
systemctl stop antares-web.target

# update antarest_postgres_image, move the old cluster aside, redeploy
mv /var/antares-web/data/db/pgdata /var/antares-web/data/db/pgdata.old
ansible-playbook site.yml --limit <host> --tags antares_web

# the redeploy did not only create an empty cluster: it also ran the schema
# migration in it and started the backend. Empty the schema before restoring,
# with only postgres running.
systemctl stop antares-web.target
systemctl start postgresql.service
podman exec -i postgresql psql -v ON_ERROR_STOP=1 -U postgres \
    -c 'DROP SCHEMA public CASCADE; CREATE SCHEMA public;'

# restore, then bring the stack back up
podman exec -i postgresql psql -v ON_ERROR_STOP=1 -U postgres < antarest-db.sql
systemctl start antares-web.target
```

Do not skip the two steps before the restore, and do not drop `ON_ERROR_STOP`. Restoring into the schema the migration has just created fails in the worst possible way: `pg_dumpall` writes table data in alphabetical order and only recreates the foreign keys at the end, so a `COPY group_metadata` arriving before `COPY groups` is rejected by the constraint that is already there. Without `ON_ERROR_STOP`, `psql` skips it, leaves the table empty, exits 0, and buries the message in the hundreds of "already exists" errors from the `CREATE` statements.

Same idea for MariaDB on the Slurm frontend (use `mariadb-dump` and the `slurmdb-data` volume).

