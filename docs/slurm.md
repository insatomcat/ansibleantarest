# The Slurm cluster

Optional: with `slurm_enabled: false` studies run with the local launcher on
the web machine. What the cluster buys is a queue, the return code of a run,
and [Antares-Xpansion](solvers.md#antares-xpansion).

## Main variables

```yaml
slurm_cluster_name: antares
slurm_partition: antares
slurm_select_type: "select/cons_tres"   # use select/linear for exclusive nodes
slurmdbd_innodb_buffer_pool_size: "1G"
slurmdbd_mariadb_image: "docker.io/library/mariadb:11"
slurmdbd_adminer_image: "docker.io/library/adminer:5"
slurmdbd_enable_adminer: false          # published on 127.0.0.1 only
slurmdbd_adminer_port: 8085             # not antarest_adminer_port, see below
slurm_launcher_ssh_port: 22             # how Antares-Web reaches the front-end
slurm_launcher_default_wait_time: 900   # seconds
slurm_launcher_default_time_limit: 172800
```

`slurmdbd_thirdparty_images` is the list those two image pins produce, and the accounting database's counterpart of `antarest_thirdparty_images`: `build.yml` archives exactly that list and the front-end checks exactly that list is loaded before starting anything, so the two cannot drift. It lives in `roles/antares_defaults/` rather than in `slurm_frontend` because the builder reads it and never runs that role, and so does `slurmdbd_enable_adminer`, which it is built from.

`slurmdbd_adminer_port` is not `antarest_adminer_port` on purpose. A front-end that is also the web machine runs an adminer for each database, both published on the loopback, and the same port there means the second one never binds. The web play refuses an inventory that sets them equal on such a machine.

Compute node characteristics (`CPUs`, `SocketsPerBoard`, `CoresPerSocket`, `ThreadsPerCore`, `RealMemory`) are derived from Ansible facts and can be overridden per-host in the inventory using `slurm_node_cpus`, `slurm_node_sockets`, `slurm_node_cores_per_socket`, `slurm_node_threads_per_core` and `slurm_node_real_memory`.

The maximum cores selectable in the job submission UI is capped to the smallest compute node, otherwise jobs requesting more cores than any node has will remain pending forever.

On a RHEL-compatible cluster, Slurm comes from OpenHPC because no EL repository ships it. Which OpenHPC follows the major of the machine, since upstream publishes one tree per series:

```yaml
slurm_repo: openhpc          # `distro` on the Debian family

# slurm_openhpc_release is picked from the major of the machine:
#   EL 9  -> http://repos.openhpc.community/OpenHPC/3/EL_9/x86_64/ohpc-release-3-1.el9.x86_64.rpm
#   EL 10 -> http://repos.openhpc.community/OpenHPC/4/EL_10/x86_64/ohpc-release-4-1.el10.x86_64.rpm
# Set it to a full URL to pin another version or a local mirror.
```

The release rpm is installed with the GPG check disabled, since it is what brings in the key its own repositories are signed with; everything pulled from them afterwards is verified normally. On a machine where nothing provides the `epel-release` capability the release rpm requires, Oracle Linux 10 being the case today, it is installed with `rpm -Uvh --nodeps` instead, see the table in [what a RHEL-compatible target needs on top](requirements.md#what-a-rhel-compatible-target-needs-on-top). Package names then carry an `-ohpc` suffix (`slurm-ohpc`, `slurm-slurmctld-ohpc`, `slurm-slurmd-ohpc`, `slurm-slurmdbd-ohpc`) and nothing else moves: the daemons, `/etc/slurm`, the `slurm` account and the generated `slurm.conf` are the same as on Debian. Set `slurm_repo: distro` to install Slurm yourself and only let the playbook configure it.

## The name a machine answers to

Every name the generated configuration carries - `DbdHost`, `SlurmctldHost`, `AccountingStorageHost`, `NodeName` - comes from `slurm_node_name`, which defaults to the inventory name:

```yaml
slurm_node_name: "{{ inventory_hostname.split('.')[0] }}"   # inventory/group_vars/slurm.yml
```

That is right whenever the inventory names machines the way they name themselves, and wrong on a machine whose hostname was decided by someone else: a cloud image, an installer, a corporate naming scheme. It matters more than it looks, because **every Slurm daemon compares its own `gethostname()` with what the configuration names it and refuses to run on a mismatch**: `slurmdbd` and `slurmctld` exit with `This host not configured to run SlurmDBD ((web-1 or web-1) != antares-solo)`, and `slurmd` simply never registers, leaving the node down in `sinfo`.

`slurm_common` therefore reads the machine's own name before anything is installed and stops there, naming both names and the three ways out. Without it the run gets much further and dies in "Wait for slurmdbd to listen", on a two-minute timeout for a port, with nothing in the message about a name.

Two ways to make the two agree, and one to say you know better:

```yaml
# the usual one: keep the inventory name, tell Slurm the machine's own
slurm_node_name: antares-web-1

# or the other way round: rename the machine after the inventory. Applied
# immediately, but a reboot is what makes everything already running agree
manage_hostname: true

# or deploy anyway, for a cluster whose daemons are told their name elsewhere
slurm_hostname_check: false
```

`slurm_node_ip` follows the same idea for the address, which is read from the facts of the default route and overridden per host when that points at the wrong interface.

## The cluster on the web machine itself

One machine can play every part: the web application, the Slurm controller, the accounting database, the NFS export and the single compute node that runs the studies. It is one inventory away, and nothing in the roles is specific to it - each of them decides what it installs from the groups the host is in rather than from the play it sits in, so a host listed three times gets the union of the three behaviours.

```yaml
all:
  hosts:
    antares1:
      ansible_host: 203.0.113.20

  children:
    antares_web:
      hosts:
        antares1:
    slurm:
      children:
        slurm_frontend:
          hosts:
            antares1:
        slurm_compute:
          hosts:
            antares1:
```

**Why bother, when a single machine already runs studies with the local launcher.** Because the local launcher ignores the Xpansion mode: a study launched with the box ticked runs an ordinary simulation and comes back green, see [Limitations](limitations.md). Xpansion is the Slurm launcher's only, and this is the smallest deployment that has one. Two other things come with it: a queue, so a second study waits instead of competing for the same cores, and the return code of the run, which `launchAntares.sh` turns into a failed job rather than a green study over nothing.

What it costs, in the order the costs actually bite:

- **The machine has to be shared, and Slurm does not know that.** `slurm_node_real_memory` defaults to 95 % of the machine's memory, which is right for a compute node that does nothing else and wrong here: Postgres, Redis, the backend, nginx and MariaDB live on the same kernel, and a Benders run peaking at 1.1 GB in an allocation that was granted everything ends with the OOM killer choosing among them. Pin the two knobs in the inventory, on that host: `slurm_node_real_memory` to what is left once the web stack has its share, and `slurm_node_cpus` to the cores you are willing to hand out. `slurm_launcher_nb_cores_max` follows the second one, since it is capped to the smallest compute node.
- **Size it for Xpansion, not for the interface.** Measured on the five-machine lab: 1.4 GB for the web stack, 499 MB for the front-end daemons, 271 MB for slurmd, and 1.1 GB more for the `SmallTestFiveCandidates` example - which is a five-candidate toy. That is the floor of a machine that only has to prove it works.
- **The web machine stops being exempt from "one distribution per cluster".** It is exempt today because it only talks SSH; here it is a Slurm node, and on EL that means the OpenHPC repository and its packages land on the machine that faces the internet.
- **Two copies of the solvers.** One under `antarest_base_dir` for the local launcher, one in the shared `/home` for the Slurm one, plus about 250 MB per Xpansion release. And the zipped results of every run land in `/home/antares`, and the study being run in `/var/tmp/antares` (see [scratch space](#scratch-space-and-the-final-zip)), and [putting the state on its own volume](antares-web.md#putting-the-state-on-its-own-volume) covers neither: that section is about `/var/antares-web`.

The CI deploys this shape on every distribution that can carry a Slurm node, on every pull request: see the `standalone-slurm` job of `.github/workflows/ci.yml` and `inventory/ci-standalone-slurm.yml`. `verify.yml` runs on it whole, the firewall included, which is where the one thing that is genuinely new gets checked - a single ruleset that is the union of the three a cluster spreads over three machines.

## Memory: what a job may take

Without confinement, a job can take all the memory of its node, and on a machine without swap a study too large for it takes the machine down, the web application with it, until a hard reset. That is what happened on a mock-up of 4 OCPU and 32 GB when a 231-area study was launched on all its CPUs.

`slurm_confine_memory` (on by default) prevents it:

- **The jobs of a node, all together, may use the memory Slurm is told the node has** (`RealMemory`): its memory less a reserve, whatever their number of CPUs. Slurm cannot hold them to it itself: with `CR_Core` (below) it allocates no memory to a job, and `task/cgroup` then leaves the job's `memory.max` at `max`, `ConstrainRAMSpace=yes` or not. The cap sits one level up instead, on the systemd scope slurmd keeps every job in (`<node>_slurmstepd.scope` with the OpenHPC build, `slurmstepd.scope` with the distribution packages). `/usr/local/sbin/antares-slurm-job-memory`, run by a drop-in after every start of `slurmd`, reads `RealMemory` from `slurm.conf` and sets it as the scope's `MemoryMax`; the playbook runs it too when `slurmd` did not restart. A study that goes over is killed by the kernel inside the scope, Slurm records the job `FAILED` (exit code 137) and Antares-Web shows it as failed; the machine and the platform carry on. If the cap cannot be set, `slurmd` fails to start, and `verify.yml` compares the cap with `RealMemory` on every compute node.
- **The reserve** is `slurm_mem_reserve_mb_web` (7168) on a node that is also the web machine, for Antares-Web, PostgreSQL, Keycloak and the monitoring, and `slurm_mem_reserve_mb` (1024) on a compute node. Never more than a quarter of a node's memory, so that a small node keeps memory for its jobs.
- **Memory is not shared out by the scheduler** (`slurm_select_type_parameters: CR_Core`): what an Antares study needs per CPU varies by a factor of three from one study to the next (3.5 to 9 GB per CPU on the Med-TSO studies), so any share in proportion to the CPUs would refuse studies that fit the machine. Several studies still run side by side, and when together they reach the cap, the kernel kills one of them, the largest.
- **When the platform itself outgrows its reserve**, the kernel kills a simulation rather than a service: `roles/oom_protect` gives the services of the platform (Antares-Web and its workers, PostgreSQL, Redis, the nginx, Keycloak, the monitoring, the accounting database, `slurmctld`, `slurmdbd`, `munge`) `OOMScoreAdjust=-800` in a systemd drop-in. A service already running when its drop-in appears gets the score written into its processes, the container included, so the deployment restarts nothing for it. `slurmd` keeps its score, since the simulations are its children.

The cap on the scope came after an incident: from the move to `CR_Core` until then, nothing held the jobs. On a 4 OCPU, 32 GB machine, an Xpansion run of a 232-area study (one Monte-Carlo year, about 0.3 GB more with each week of the year) grew to 27 GB; the machine, without swap, stopped answering for 45 minutes before the kernel killed the solver. With the cap, on the same size of machine, a job taking 1 GB a second was killed at the cap (22 GB) after 24 seconds; the machine never had more than 24 GB in use and the front door answered every second, in under 0.1 s, throughout. How many years a study runs in parallel, and so how much memory it needs, is set per study; the cap bounds the cost of a wrong guess to that one run. On the single-machine shape, the boot-time description of the node (below) recomputes `RealMemory` with the machine, and `slurmd`, which starts after it, caps its jobs to the new value.

## A machine resized by its provider

Slurm does not measure the node: it reads its CPUs and memory from `slurm.conf`, which the playbook renders from the facts of the run. A machine resized afterwards keeps the old description. Grown, its jobs get none of what was added; shrunk, Slurm finds less than it was told and takes the node out of service (`Low CPUs, Low RealMemory`), and no job starts until a playbook run renders `slurm.conf` again.

On the single-machine shape, where the web machine is also the only compute node, `slurm_node_autosize` (on there, off on a cluster) installs two oneshot units. `antares-slurm-node-size`, before `slurmctld` and `slurmd` at every boot, rewrites the line of the node from `slurmd -C` and `slurm_node_memory_ratio` (95) % of `MemTotal`, the rule the example inventories render `slurm_node_real_memory` with, so that a playbook run afterwards finds nothing to change. `antares-slurm-node-resume`, once both are up, resumes the node if Slurm drained it itself for missing resources (a reason starting with `Low `), and leaves alone a drain an operator made for any other reason. The same machine is usually the web machine too, and Antares-Web has the size of the node written in its own configuration: the most cores its Slurm launcher lets one study ask for (`nb_cores.max`, from `slurm_launcher_nb_cores_max`), rendered from the cores the node had at the last playbook run. After rewriting `slurm.conf`, `antares-slurm-node-size` therefore rewrites that maximum too, before the Antares-Web containers start. A maximum equal to the CPUs the node had is taken to follow the node and is set to the new count; any other value is an operator's choice, kept, and only brought down to what the node has, since a study asking for more cores than the node owns waits forever. `min` and `default` come down with it when they would exceed it, as Antares-Web refuses to start otherwise. A resize through the provider's console or API, which restarts the machine, then needs nothing else: measured on a mock-up, Slurm was at the new size and idle about two minutes after the resize was asked for, both ways, and the Antares-Web backend started with the new maximum some twenty seconds later.

On a cluster, `slurm.conf` has to be the same on every node, so a node rewriting its own line would split it: resize, then run the playbook.

## The launch script and what a failed run looks like

`launchAntares.sh` is rendered on the front-end from `roles/slurm_launch_script/templates/launchAntares.sh.j2` and is the script Antares-Web names in `slurm_script_path`. It is derived from `launchAntares_v1.1.2.sh` of antares-launcher, which is a template with site-specific holes in it (`/path/to/...`, `module load xpress|ampl|R`), not a runnable program.

One difference is worth knowing about, because it changes what you see in the interface: **the script exits on the return code of the run**. Upstream does not, and the consequence is not theoretical. A solver killed by the kernel's OOM killer, or one that rejects an option, leaves a script that keeps going, zips the partial study, and returns 0 - so Slurm records the job as `COMPLETED` and Antares-Web shows the study green even though nothing was computed. Here the code of the solver, or of the Xpansion launcher, is captured, written into the job's `_job_data_<id>.txt` log, and used as the exit code of the script.

Everything after the run still happens before that exit: the post-processing, the final zip and the cleanup of the scratch directory. That matters, and it is what makes this safe rather than a way to lose results. A job in `FAILED` state maps to `finished_with_error` in antares-launcher, which still downloads the final zip and the logs, and `_handle_failure` on the Antares-Web side still imports whatever output it finds before marking the job failed. So a failed run comes back red, with its logs, and with its partial results when there are any.

## Scratch space and the final zip

```yaml
slurm_scratch_dir: /var/tmp/antares   # on each compute node, created by slurm_compute
slurm_compute_packages: [7zip]        # what the launch script runs beyond the solvers
```

A job copies the zipped study into `slurm_scratch_dir/antares_<job id>`, unpacks it, runs it there, and writes the final zip straight into the shared `/home`, where antares-launcher downloads it from. The scratch directory is on the node's own disk because a study and its output are thousands of small files, and on NFS each of them costs round trips to the front-end, three times per run: when it is unpacked, when the solver writes it, and when it is zipped. The one file that has to reach `/home` gets there as one sequential stream. `/var/tmp` rather than `/tmp` because Debian 13 mounts `/tmp` as a tmpfs sized on the RAM, which is exactly what the solver needs for itself.

That disk is the root filesystem of the node, and a run needs the unpacked study and its whole output there at once. On nodes that run large studies, mount a local volume and point `slurm_scratch_dir` at it; `slurm_compute` creates the directory with the right owner wherever it is. A run that Slurm kills (time limit, `scancel`) leaves its directory behind, and under `/var/tmp` systemd-tmpfiles removes it after a month. Moving an existing cluster to this layout leaves an empty `/home/antares/scratch/` that nothing uses any more.

The final zip is built by 7-Zip, with `-tzip -mx=1` on as many threads as the job was given (`--cpus-per-task`, the number of cores chosen in the interface), where `zip -2` deflated on one. The format stays zip because both ends need it: antares-launcher looks for `finished_<study>_<job id>.zip` and Antares-Web opens it with Python's `zipfile`. The `7zip` package installs `7z` on every supported distribution, from EPEL on EL, and the script falls back to `zip -2` on a node where it is missing. `_job_data_<id>.txt` names the tool used, and `stats-antares-v1.1.txt` in `/home/antares` keeps `UNZIP_DURATION` and `ZIP_DURATION` for every job, which is where to look before and after.

The study is still unpacked with `unzip`: inflating is cheap on one core, and what made that step slow was writing its files over NFS. The zipping and unzipping done on the web machine, by antares-launcher and by Antares-Web, is Python code inside those two projects and is out of the playbook's reach.

