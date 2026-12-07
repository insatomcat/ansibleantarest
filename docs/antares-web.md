# Antares-Web

The application itself: what is configurable, where it writes, and what it
exposes. The ports of the machine belong to [the front door](edge-and-tls.md),
and the units that run all this to [containers](containers.md).

## Configuration

```yaml
antarest_version: "v2.36.0"   # tag, branch or commit of the AntaREST repo
antarest_http_port: 80
antarest_force_rebuild: false # force rebuild of frontend + image
```

The oldest release this deploys is 2.35.0: its celery beat unit relies on `CELERYBEAT_SCHEDULE`, which `scripts/start.sh` ignores before that. A tag older than that is refused before anything is touched. A branch or a commit is taken as it is, so pointing `antarest_version` at an older commit is on you.

The rest of `config.prod.yaml` is written from the defaults of the role, `roles/antares_web/defaults/main.yml`:

```yaml
antarest_log_level: INFO           # every antarest process reads this file
antarest_worker_threadpool_size: 12
antarest_gunicorn_workers: 4
antarest_external_auth_url: ""     # empty: only the local accounts exist
antarest_external_auth_default_group_role: 10      # 10 reader ... 40 admin
antarest_external_auth_add_ext_groups: false
antarest_external_auth_group_mapping: {}
antarest_local_launcher_nb_cores_detection: true
```

What stays written in the template is what is coupled to something else on the machine: the container paths are the other half of the mounts in `roles/antares_web/vars/main.yml`, and `root_path: /api` is the other half of the `location /api/` of the nginx configuration. Changing either alone breaks the stack, so neither is a variable.

The local launcher reads the cores of the machine as long as `antarest_local_launcher_nb_cores_detection` is on, and *overwrites* whatever `antarest_local_launcher_nb_cores` says. Turn detection off and the map is used, which is worth doing on a shared machine: the upstream fallback offers 22 cores out of 24 whatever the machine really has.

## Server directory layout

```
/var/antares-web/
├── AntaREST/     git checkout, disposable: nothing generated is written here
├── deploy/       config.prod.yaml, id_rsa, solvers
├── image/        derived image build context
└── data/         persistent state: studies, matrices, PostgreSQL, logs
                  a block device of its own when antarest_data_device is set

/etc/containers/systemd/     quadlet container units
/etc/systemd/system/antares-web.target

/etc/antares-web/edge/       front door configuration
/etc/antares-web/keycloak/   realm imported at the first start of Keycloak
/etc/antares-web/tls/        self-signed or hand-copied certificate
/etc/letsencrypt/            certbot state, when that provider is used
/var/www/certbot/            ACME challenge webroot, served by the front door
```

Configuration and data live outside the git checkout: changing `antarest_version` and re-running the playbook updates the application without touching the data. `data/` is the one directory worth putting on a volume of its own, see [Putting the state on its own volume](#putting-the-state-on-its-own-volume).

## adminer

A database web UI next to the stack, off by default, published on the loopback alone because it exposes the whole database and carries no authentication beyond the PostgreSQL credentials. Reach it through a tunnel: `ssh -L 8080:127.0.0.1:8080 <machine>`.

```yaml
antarest_enable_adminer: false
antarest_adminer_port: 8080
```

The port is a variable, and its counterpart on the accounting database, `slurmdbd_adminer_port`, deliberately defaults to something else (see [The Slurm cluster](slurm.md)). One machine can be an `antares_web` and a `slurm_frontend` at once, which is the [standalone-slurm shape](slurm.md#the-cluster-on-the-web-machine-itself); it then runs both adminers, and two of them on the same loopback port means the second one never binds. The play refuses an inventory that sets them equal on such a machine rather than leaving a unit failing ten seconds after a deployment that reported success.

## Putting the state on its own volume

Everything the deployment has to keep lives under `antarest_data_dir`, that is `/var/antares-web/data`: the studies, the matrix store, the archives, the logs and the PostgreSQL cluster. By default that sits on the boot disk. On a cloud instance it is usually worth giving it a volume of its own, which can be resized, snapshotted and re-attached to another machine without going through the image.

```yaml
antarest_data_device: /dev/oracleoci/oraclevdb  # empty: stay on the boot disk
antarest_data_fstype: xfs                       # or ext4
antarest_data_mount_opts: "defaults,nofail"
```

Set the device per host rather than on a group, since the name is a property of one machine. The play formats it, writes it into `/etc/fstab` by UUID and mounts it on `/var/antares-web/data`, before the directory tree is created.

It is mounted on that path rather than somewhere else that `antarest_data_dir` would then point at, and that is deliberate: a workspace path is what its studies are recorded with in the database, so it has to read the same whether the state sits on a volume or on the boot disk. Adding or removing the volume then stays a decision about hardware alone.

The device is formatted whole, with no partition table. Growing it afterwards is the volume in the cloud console followed by `xfs_growfs /var/antares-web/data`, online, with no partition to extend first.

**A device that is not blank is refused.** A partition table, a filesystem other than `antarest_data_fstype`, or a mount anywhere but `/var/antares-web/data`: all three stop the play with what `lsblk` reported. There is no force flag, because no run of this playbook legitimately reformats a disk that holds something.

**`nofail`, and what makes it safe.** Without it, a volume that failed to attach leaves a cloud machine in emergency mode with no way in. With it alone, the machine boots, the containers start on the empty mount point and PostgreSQL initialises a fresh cluster: the interface comes back up with no studies in it while the real state sits hidden on the boot disk. So the four units that write under the data directory, `postgresql`, `antarest`, `antarest-celery-beat` and `antarest-celery-worker`, carry `RequiresMountsFor=/var/antares-web/data` as soon as `antarest_data_device` is set. A volume that did not come back is then a failed unit in `systemctl --failed`, which is the visible failure the mount option gave up.

On OCI, attach the volume as **paravirtualized**: the device is there at boot as `/dev/oracleoci/oraclevdb` with nothing to run first. An iSCSI attachment is logged into by `oci-utils` once the network is up, so it needs `_netdev` added to `antarest_data_mount_opts`.

**On a machine that already holds studies**, the play refuses to mount over a non-empty `/var/antares-web/data`: mounting hides a tree, it does not move it. Moving it is a one-off, done once with the stack stopped:

```bash
systemctl stop antares-web.target
mkfs.xfs /dev/oracleoci/oraclevdb
mount /dev/oracleoci/oraclevdb /mnt
rsync -aHAX --numeric-ids /var/antares-web/data/ /mnt/
umount /mnt
mv /var/antares-web/data /var/antares-web/data.bak
```

Then set `antarest_data_device` and run the play again: it finds the filesystem already there, mounts it and brings the stack back up. Keep `data.bak` until the interface has shown its studies, then remove it.

## The size of a study import

An import is one zip posted in a single request, and two nginx answer 413 above a size: the front door of [the edge role](edge-and-tls.md) and the application's own. One variable sets both, so they cannot drift apart:

```yaml
antarest_max_upload_size: 1G   # roles/antares_defaults/defaults/main/antares-web.yml
```

Any size nginx understands (`4G`, `20480m`), and `0` removes the limit entirely. The value applies to every route the front door publishes, Grafana and Keycloak included, since it is set once on the server rather than per location.

Raising it costs disk on the way in. Both nginx buffer the whole body before proxying it, in the writable layer of their container, so on whatever filesystem holds podman's storage (`/var/lib/containers`, on `/` unless the machine was built otherwise). The backend then writes its own copy under `tmp/` in `antarest_data_dir`, which is on the data volume. A 10 GB import therefore wants about 20 GB free on `/` and 10 GB on the data volume, none of it durable, all of it released when the import ends.

`antares_edge_proxy_read_timeout` (1200 s) is the other limit an import can reach. It bounds the silence between two reads rather than the whole transfer, so a slow upload is fine as long as it keeps progressing; what it does bound is the wait once the body is in and the backend is unpacking it.

## Study import over SFTP

A browser upload restarts from zero when the connection drops, and stops at `antarest_max_upload_size`. For the studies it cannot carry, the play can open SFTP accounts that land in a workspace, with keys only:

```yaml
antares_sftp_enabled: true          # roles/antares_defaults/defaults/main/antares-web.yml
antares_sftp_users:                 # roles/antares_sftp/defaults/main.yml
  - name: john.doe
    public_keys:
      - "ssh-ed25519 AAAA... jdoe@laptop"
antares_sftp_workspace: tmp         # the workspace the uploads land in
antares_sftp_dir: import            # the directory made for them inside it
antares_sftp_incoming_dir: incoming # where a study is uploaded, never scanned
antares_sftp_ready_dir: ready       # where it is moved once complete, scanned
antarest_workspaces:                # roles/antares_web/defaults/main.yml
  default:
    dir: internal_studies
  tmp:
    dir: studies
    groups: [admin]                 # required, see below
```

Each entry is an account of its own, so the journal of sshd names who connected and one person can be cut off alone. A name is lowercase and may hold a dot, so that it can be the username the person has in the application. It has no password and no shell, and sshd gives it SFTP only, locked in `antares_sftp_chroot` (`/srv/antares-sftp`), where the one thing to see is the upload directory, `{{ antarest_data_dir }}/workspaces/<dir of the workspace>/import`, bind-mounted from the data volume. Port 22 is already open for the operators, and the `sshd` jail of fail2ban covers these accounts like any other. An entry taken out of the list loses its account and its keys at the next run; what it uploaded stays.

**Two directories, and a move between them.** The watcher takes a directory for a study as soon as a `study.antares` file exists in it, and registers it at its next pass, every 15 minutes, whatever is still on its way. Over a slow link that is most of an upload. The upload directory itself is therefore read-only to the accounts, and holds two directories they can write in:

- `incoming`, where a session starts. It carries an `AW_NO_SCAN` file, owned by root, which makes the watcher skip the directory and everything below it, and the interface leave it out of its folder tree.
- `ready`, which the watcher scans like the rest of the workspace.

A study is uploaded into `incoming`, then moved into `ready` once complete: a drag and drop between the two in the remote panel of WinSCP, `rename incoming/<study> ready/<study>` in OpenSSH `sftp`. Both directories sit in the one bind mount, so the move is a rename inside one filesystem: the watcher sees the study whole or not at all. Two separate bind mounts would make it fail with `EXDEV`, even on the same disk. Both directories are sticky, so an account removes and moves only what it uploaded, and never the marker. Nothing stops an account from uploading straight into `ready`; the session starting in `incoming` and the procedure given to the uploaders are what keep them from it.

**The workspace needs groups.** A study the watcher finds in a workspace without `groups` gets no owner and the public mode `FULL`: every logged-in user sees it and can change it, from the scan until it is copied into the managed storage and removed. The role refuses such a workspace. With `groups`, the study gets the public mode `NONE` and those groups, and the administrators see it as they see everything. The entries are group *ids*, and the application turns each into a group whose name is that id, which it then merges into the database each time it registers a study: a group whose name differs from its id, as the external authentication tends to create them, is renamed to its id on the way. `admin`, whose id and name are the same, is the safe choice, and puts the imports in the hands of the administrators.

The upload directory and its two directories are setgid on the `antares` group, so what lands there belongs to the group the containers run as. The session runs with umask 0002, which leaves the mode the client asks for: OpenSSH `put -r` asks for that of its own copy, 0644 for a file and 0755 for a directory as a rule, so the group reads everything and writes only where it created. That is all the application needs: it reads, scans and copies every file, and modifies none in place, which is the managed copy's job. Removing an upload is the job of the account that made it. Forcing the mode of files (`internal-sftp -m`) is a Red Hat patch to OpenSSH, which Debian and Ubuntu refuse, hence its absence. The accounts are members of that group, which is what lets them write there, and the chroot is what keeps them from reaching anything else of it.

**SELinux.** A file created in an SFTP session carries the SELinux user of the login, `unconfined_u`, where everything the containers write is `system_u`. The application copies a study together with the context of each file, which the targeted policy refuses to a process of another SELinux user: the copy and the upgrade of an upload end on `Permission denied`, while the scan and the reading work. Where SELinux is on, the role loads a one-line policy module, `antares-sftp-copy` (`roles/antares_sftp/files/`, written to `antares_sftp_selinux_module`), that lifts this restriction for `container_t`. The types and categories containers are confined by do not change, and nothing restarts.

Two ways from there into the managed storage:

- **Unzipped study.** The watcher finds it at its next scan under `<workspace>/import/ready/`, and the interface copies it into the managed storage ("Copy"). The copy is made on the server, nothing goes through the browser.
- **Zip.** `POST /v1/studies/_import` from the server itself, through the application nginx on the loopback, imports it into the managed storage. It is still bound by `antarest_max_upload_size`, which can be raised for the occasion, see above. An operator can also unzip it into `incoming` and move the result into `ready`, which avoids the limit.

The copy takes the groups of the person who makes it, with the public mode `NONE`, unless the API call names others among theirs (`groups=`): an administrator's copy stays with the administrators until its properties give it to the group it is meant for. Once the copy is made, the uploaded directory is removed over SFTP by the account that uploaded it; the application refuses to delete a study it does not manage, and drops its record two days after the directory disappeared.

WinSCP and OpenSSH `sftp` (`reput`) both resume an interrupted transfer, which is the point of this path over a slow link.

`ansible-playbook site.yml --tags sftp` applies a change of the list alone. A change of `antarest_workspaces` needs `--tags antares_web`, which restarts the backend. The role refuses an account name that already exists on the machine outside its group, `default` as the workspace (the watcher never scans it), a workspace without groups, and an sshd configuration that `sshd -t` rejects: the drop-in is removed again and the run fails with the reason.

## Study workspaces

The directories the application exposes, one entry per workspace:

```yaml
antarest_workspaces:                 # roles/antares_web/defaults/main.yml
  default:
    dir: internal_studies
  tmp:
    dir: studies
  etudes:                            # an added one
    dir: etudes
    filter_in: ["^study-.*"]         # what the scan takes in
    filter_out: ["^_.*"]             #             and leaves out
    groups: ["etudes"]               # who sees what is found there
```

`default` is required and is not a workspace like the others: it holds the managed studies, the ones the interface creates itself, and it is the only one the watcher never scans. Its studies are named after their id, which is why the folder tree of the interface shows nothing under the managed studies and answers "no folder found" while the studies themselves are listed. Every other entry is a workspace of studies "on disk": a directory the watcher walks, whose sub-directories appear in the interface under the name of the workspace, `tmp` being the one the upstream reference configuration declares.

Each entry becomes `{{ antarest_data_dir }}/workspaces/<dir>` on the host, created by the play, and `/workspaces/<dir>` in the containers. `dir` defaults to the name of the workspace and the two differ for the workspaces above for historical reasons. That path is what the studies are recorded with in the database, so changing the directory of a workspace that already holds studies leaves those rows pointing at a path that no longer exists; taking a workspace out of the variable removes neither the directory nor its studies.

To expose a tree that already exists elsewhere, an NFS study directory for instance, mount it on `{{ antarest_data_dir }}/workspaces/<dir>` on the host and declare the workspace. The mount has to be in place before the containers start: `/workspaces` is bind-mounted into them, and a filesystem mounted underneath it afterwards stays invisible inside a running container.

Two workspaces may not share a directory, and `dir` has to be a plain directory name rather than a path, so that one cannot nest inside another. The application refuses such a configuration while reading it (`ValueError: Overlapping workspace paths found`), which means the backend never boots: it crash-loops until it exhausts its start budget, and `antares-nginx`, which requires it, goes down with it and does not come back by itself once the file is fixed (`systemctl start antares-web.target`, or another run of the play). The play checks for it before writing the file rather than leaving that to be discovered in a journal.

A directory holding a file named `AW_NO_SCAN` is skipped by the scan, and a study only reaches the interface once the watcher has run for real, see [Background maintenance tasks](background-tasks.md).

## Privacy notice at first login

Upstream shows a notice once per browser, after the first login: the text of `webapp/src/assets/md/rgpd.md`, in a full-screen dialog with Accept and Sign out. That text is RTE's own, in French, about one of RTE's applications. A deployment for anyone else sets its own:

```yaml
antarest_privacy_notice: |          # roles/antares_web/defaults/main.yml
  This platform is operated for ACME by ... It processes your username,
  name and e-mail address and a record of your actions, only to run it.
  Questions about your data: ...
```

Markdown, a few lines. Set, it replaces the text, and the dialog keeps a single Close: a notice informs, the processing rests on running the service, so there is nothing to accept and no reason to sign anyone out. Close records that the notice was shown exactly as Accept did, in the browser's local storage, so the notice comes back in a new browser or a private window. Empty, the default, leaves upstream's notice and dialog untouched.

The dialog is patched in `webapp/src/routes/_authenticated/route.tsx` before the build, by `roles/antares_web/files/patch_privacy_notice.py`. Each edit must match exactly once, and what the Sign out button used is removed with it, since the project builds with `noUnusedLocals`. A release that changes that file stops the build with the name of the edit that no longer matches; adapt the script, or empty the variable to ship upstream's dialog meanwhile. The CI build sets a notice, so that check runs on every pull request. Like the label below, the patch is reapplied on every run and a change of the text rebuilds the web application.

## Login label for the username field

The login form labels its identifier field "NNI" (the internal RTE identifier) hard-coded in upstream sources. The playbook replaces that label before building the frontend:

```yaml
antarest_patch_login_label: true
antarest_login_username_label: '{t("global.username")}'
```

The default reuses the project's translation key so the field displays "Username" or the localized equivalent according to the browser language, instead of a fixed string. For a fixed literal label put a quoted string: `"'Login ID'"`.

The target file changed location between releases (`webapp/src/components/wrappers/LoginWrapper.tsx` up to 2.19, `webapp/src/routes/login/index.tsx` from 2.33 on), so the task locates it by content rather than a fixed path. If a future version removes the label the task reports it and does nothing.

## "Forgot password?" link on the login form

Antares-Web has no page for a forgotten password. With Keycloak, the page that mails a new link is Keycloak's own, under `/auth/realms/<realm>/`, and a member who forgot their password knows the login form of Antares-Web and nothing else. The playbook adds a link under that form, below Sign in:

```yaml
antarest_login_forgot_password_url: /auth/realms/antares/login-actions/reset-credentials?client_id=account-console
antarest_login_forgot_password_label: "Forgot password?"
```

The URL is computed by default, and set only when that page exists: Keycloak logs Antares-Web users in (`antares_auth_provider: keycloak`), its account pages are in the application tier (`keycloak_account_public`) and it has a mail relay (`keycloak_reset_password_allowed`, on with `keycloak_smtp_host`). Otherwise it is empty and there is no link. It is a path on the same host, so one built web application serves any domain. Keycloak's page asks for the username (or the e-mail address, with `keycloak_login_with_email`), mails the link, and after the new password the member lands on their account page. Its "Back to Login", and the one of the page that answers it, lead back to the login form of Antares-Web (the theme of the realm, see `docs/authentication.md`). The mail itself names Antares-Web and its address (see `docs/authentication.md`).

The link is added to the file holding the password field under `webapp/src/routes/login/`, by `roles/antares_web/files/patch_login_forgot_password.py`, after the label above. Like the privacy notice, each edit must match exactly once, a release that moves what it edits stops the build by name, the CI build sets the URL so the check runs on every pull request, and a change of the URL or the label rebuilds the web application.

