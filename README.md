# niwa hosts

Headless Emacs daemons in containers. Each keeps a niwa lobby open on
a collaboration relay for every one of its projects; a lobby link is a
bookmark that survives restarts and lists, opens and creates sessions.

Two hosts: `private` (only you) and `public` (shareable). A host's container
is the trust boundary: a full or owner link to any of its lobbies lets the
holder run commands inside that container, which sees all of the host's
projects. So the public host never sees the private projects or your private
Codex login. Each host has its own state volume and login.

For live testing, use the separate [always-on test stack](docs/always-on-live-test.md).
It does not replace or restart either host.

The scripts use Podman when it is installed and Docker otherwise; set
`CONTAINER=docker` to choose explicitly.

## Deploy to a server

The target is a fresh Ubuntu or Debian machine, VM or LXC container that
you can reach as root over ssh, or as a sudo user via `./deploy
admin@HOST`. On Proxmox, enable **Options > Features > nesting** for the
container; rootless Podman needs it.

Without an ssh key for root there (one given when creating the
container), allow a password login for the first deploy:

```sh
printf 'PermitRootLogin yes\nPasswordAuthentication yes\n' \
  > /etc/ssh/sshd_config.d/10-root-login.conf
systemctl restart ssh
```

`./deploy` installs your ssh key (`ssh-copy-id`), so afterwards delete
that file again and restart ssh; root and `niwa` then log in with the
key only.

1. Push niwa; only pushed commits reach the server:

   ```sh
   cd ~/Projekte/niwa.el && git push
   ```

2. Update the relay the usual way (`go build` and redeploy, or the
   release binary). The lobby page ships with the relay.

3. From this folder:

   ```sh
   ./deploy 192.0.2.10
   ```

   It copies the folder to `/home/niwa/niwa-host` and runs `./setup`
   there as root, which

   - installs Podman and podman-compose, and creates the user `niwa`
     (with root's ssh keys) that owns the folder and runs the hosts
     rootless;
   - asks once for the owner's IANA time zone (e.g. `Europe/Berlin`), the
     relay URL (`wss://niwa.skadonk.me`) and the host token from
     `~/.emacs.d/site-lisp/config.el`, and writes `.env`;
   - clones niwa and gptel, builds the image (5-10 minutes) and starts
     both hosts;
   - installs user systemd units that start the hosts on boot and run
     `./update` nightly at 4:00 (it skips nights when a turn is running).

   Run `./deploy` again whenever these files change; the server keeps its
   `.env`, `src/` and `projects/`.

   Both containers use `TZ` from `.env` for schedules. Setup rejects names
   unknown to tzdata. For unattended setup, set `TZ=Europe/Berlin` (or your
   own IANA zone) in the server's `.env` first. To change it, edit `.env`
   and re-run `./setup` to validate it and recreate the containers.

4. Log in to Codex, once per host (`ssh root@192.0.2.10` or
   `ssh niwa@192.0.2.10`, then `cd /home/niwa/niwa-host`):

   ```sh
   ./attach private
   ```

   - in Emacs: `M-x gptel-openai-oauth-login`
   - open the URL it shows on your phone and enter the code
   - `C-x 5 0` leaves Emacs; the daemon keeps running

   Repeat with `./attach public`, using the account colleagues' usage
   should land on.

5. Add projects (see [Projects](#projects)); each prints its lobby link:

   ```sh
   ./project add private notes
   ./project add public website https://github.com/example/website.git
   ```

   Scan the QR code with your phone and bookmark the page. For
   colleagues, open a public lobby, tap **Invite** and pass on the full
   link, never the owner link: an owner link can also create sessions and
   switch to full-auto.

The scripts work as root too: they switch to the folder's owner, since
rootless containers are only visible to the user that runs them. For
plain Podman commands, log in as `niwa` (`ssh niwa@...`).

Coming from the earlier Docker setup, `./setup` stops the Docker hosts and
copies the private one's state volume, so its Codex login and sessions
carry over.
Remove Docker once everything runs (`apt purge docker-ce
docker-compose-plugin`, or whichever packages you installed).

## Projects

Each host serves the projects in its projects directory
(`projects/private/`, `projects/public/`; `PRIVATE_PROJECTS` and
`PUBLIC_PROJECTS` in `.env`): one lobby per directory, named after it.
Usually they are git repositories:

```sh
./project                                    # list them
./project add public website https://...git  # clone one, open its lobby
./project add private notes                  # or start an empty one
./lobby-link public website                  # its owner link again
./project remove public website              # set it aside
```

`add` opens the lobby right away and prints its owner link, and puts the
model's git instructions into the project (see below). Cloning a
private repository on the server needs credentials for `niwa` there,
e.g. a deploy key in `/home/niwa/.ssh`. `remove` waits until the host
is idle, restarts it and moves the project to `projects/.removed/`;
delete it from there when you are sure; its lobby credentials live in
its `.niwa/`, so moving it back revives its links. A directory copied
in by hand gets its lobby on the next restart (`./compose restart public`).

Earlier, `projects/private` was itself the project; `./update` moves it to
`projects/private/private`, where its lobby links and sessions keep
working.

### Repositories the model works in

The project itself, when it is a clone, and further repositories cloned
into it are ordinary git repositories: the model pulls, branches, commits
and pushes there, and you pick its work up from the remote on your own
machine.

```sh
./project clone public website git@github.com:example/api.git
./project unclone public website api   # set it aside in projects/.removed
```

`clone` puts the repository into the project as `api/`, where it appears
right away, and adds the git instructions. The project's own repository
lists it as untracked; ignoring it there would hide it from the lobby's
file browser and the model's search.

**Instructions.** `add` and `clone` copy `project-agents.md` into the
project as `AGENTS.local.md`, which niwa reads after `AGENTS.md`: pull
before changing anything, one branch per change, push it for a pull or
merge request, and ask whom to commit as. List the people who commit
there; an existing `AGENTS.local.md` is left alone. For a project from
before, copy it in by hand:

```sh
cp project-agents.md projects/public/website/AGENTS.local.md
```

Where the project is itself a clone with a remote, `add` and `clone` also
list the file in its `.git/info/exclude`, so it is never committed there;
excluded files do not show in the lobby's file browser.

**Identity and credentials.** Each host has `git/HOST/config`, which the
scripts create once and the container sees read-only as
`~/.config/git/config`. It gives the host no identity of its own
(`user.useConfigOnly`): the model commits as the person it commits for,
who is then author and committer both, and a plain `git commit` fails
rather than recording the host. Push credentials go in the same folder, as
its comments describe; `./deploy` leaves `git/` alone on the server. The
model can read whatever credentials are there, and so can whoever holds a
full or owner link to that host's lobbies, so scope them to the
repositories (deploy keys with write access, branch protection on the
default branch).

**Sync.** `./project refresh` (hourly, `niwa-host-refs.timer`) fetches
every such repository inside its running host, with its credentials, and
fast-forwards branches that track a remote. The checked-out branch moves
only while its files are unchanged and the host is idle; a branch with
unpushed commits is never touched. In between, the model pulls before it
starts. Git never runs on these repositories outside the container: the
model can change their hooks and config.

**Permissions.** niwa keeps `.git` read-only for the model's commands
by default; `init.el` lifts that on the hosts, since the container is the
boundary. `git fetch` and `git pull` get network access without asking;
`git push` asks for it, so the reviewer (or you) sees it first.

### Software the model needs

The model has no root in the containers, and they are recreated every
night, so whatever it installed with pacman would vanish anyway.

- **Python and Node packages** it installs itself, with uv and npm:
  `uv sync`, `uv add`, `uv pip install`, `uv python install`, `uv tool
  install`, `npm install`, `npm ci` and the like get network access
  without asking (`init.el`). Project environments land in the project
  (`.venv`, `node_modules`); uv's Pythons and tools and `npm install -g`
  land on the host's tools volume (`~/tools`), which only those commands
  may write and which survives the recreate. `uv run`, `npx` and `npm
  run` still ask for the network. Any other binary goes in `~/tools/bin`,
  first on `PATH`; downloading it there needs network and write access
  requested for that command. The rules hold on both hosts: whoever
  holds a full link to a public lobby can have packages installed too,
  install scripts included.
- **Their configuration and state** is per project. A command started
  in a project keeps what its programs save under the XDG base
  directories (`~/.config`, `~/.local/share`, `~/.local/state`,
  `~/.cache`) in that project's `.xdg/` instead (`profile.sh`), so a
  `glab auth login` in one project is not the login in another, and it
  survives the recreate. `./project add` and `./update` list `/.xdg/` in
  the project's `.git/info/exclude`, so logins there are never committed.
  Edit them in `projects/HOST/NAME/.xdg/` on the server, or let the model
  log in from the project. Programs that ignore XDG and write elsewhere
  in the home fail, since it is read-only for the model's commands; most
  have a variable for their directory, which goes in `profile.sh`. Git
  keeps the host's configuration (`GIT_CONFIG_GLOBAL` in `compose.yaml`).
- **System packages** you add to the image: list them in
  `EXTRA_PACKAGES` in `.env` (Arch package names) and run `./update`,
  which rebuilds the image when the list changed.

`podman volume rm niwa-host_private-tools` (with the host stopped)
throws away what the model installed there.

### Reference repositories

Where the model should read a repository but never change it, make it a
reference instead. References are clones in `refs/HOST/NAME/`, outside the
projects, and the container sees them read-only at `refs/` inside the
project. A read-only mount holds even in Full Access, which niwa's own
read-only paths do not:

```sh
./project ref public website git@github.com:example/api.git
```

```sh
./project unref public website api   # drop one
```

`ref` writes the mounts to `compose.refs.yaml` (generated from `refs/`;
the scripts read it next to `compose.yaml`). A project's first reference
changes its host's mounts, so `ref` restarts that host, and refuses while
it runs a turn; later ones appear right away. Dropping the last one
restarts it likewise. `./project refresh` also brings every reference to
its branch tip (discarding anything else, which only you could have put
there) without a restart. Credentials for private references are
`niwa`'s on the server, as for `add`; the model never sees them.
`remove` deletes the project's references along with its mounts, and
keeps its other clones in the project it sets aside.

To turn a reference into a repository the model works in, drop it and
clone it; its path changes from `refs/api` to `api`, so update any
instructions in the project that mention it:

```sh
./project unref public website api
./project clone public website git@github.com:example/api.git
```

Another host, i.e. another trust boundary with its own Codex login, is
another service in `compose.yaml` like `public`, with its own volume.

### If something goes wrong

- **Lobby page says "Room closed":** check the relay URL and token in
  `.env`, then run `./update --force`.
- **A host is not running:** `./compose ps`, `./compose logs private`.
- **The nightly update:** `systemctl --user status niwa-host-update`
  and `journalctl --user -u niwa-host-update` as `niwa`.
- **The hourly sync:** `journalctl --user -u niwa-host-refs` as
  `niwa`; "could not fetch" usually means the host's credentials in
  `git/HOST` do not reach that repository.
- **State migrations during update:** `./update` fetches the sources and
  builds the image while the hosts still run, stops both hosts cleanly
  before replacing sources, compiles the new code in one one-off container, and
  runs the standalone migrator for each host's user state and for every served
  project (including any old top-level project), covering its sessions and its
  workspace state. It also checks when source revisions are unchanged, so every
  update briefly interrupts the hosts. Already-current state is not rewritten. Changed sessions retain the migrator's hidden
  `.migration-backup-SESSION-ID-*/session` backups beside the session directories.
  A migration failure prevents both hosts from starting; inspect the reported
  error and backups, resolve it, then rerun `./update`. Do not remove ownership
  locks or recovery records merely to force an update through. `--force` only
  bypasses the busy-turn check, never the migrator's safety checks. Concurrent
  updater invocations are refused by `.update.lock`.
- **`./setup` says Podman does not work:** check the nesting feature
  (and, if the container's storage cannot do overlayfs, the fuse
  feature), restart the container and run `./deploy` again.
- **A project has no lobby:** `./compose logs public | grep "No lobby"`.
- **A session is refused with "needs a decision in Emacs":** open it once
  via `./attach private`. A crash leaves session locks behind;
  `./compose stop` shuts down cleanly and releases them.

The server's private host has its own project copy and its own sessions;
they do not sync with your desktop.

## Forge event gateway

Each Emacs host can run its own gateway. Use a `NIWA_BRANCH` that contains
`gateway/` and the dispatcher. For a disposable first deployment, follow
the [test runbook](docs/always-on-live-test.md). To configure `private`, create
`gateway-credentials/private/` with mode `0700`. Put this in `config.json`
inside it and substitute your repositories:

```json
{
  "inbox": "/var/lib/niwa/inbox",
  "poll_interval": "30s",
  "sources": [{
    "name": "github",
    "kind": "github",
    "repositories": ["FrauH0lle/niwa.el"],
    "token_file": "/run/niwa-gateway/token"
  }]
}
```

Save a fine-grained GitHub PAT as `token` in the same directory, mode `0600`,
owned by the service user. Grant read-only access to Pull requests, Issues,
Actions and Contents of the configured repositories. Keep every source token
and broker credential directly in its gateway-only `0700` directory, not in
`.env`, a project or a symlink target outside the mount. Only `private-gateway`
mounts it, read-only at `/run/niwa-gateway`. Emacs denies that whole path to
restricted runs. The gateway checks entries and heartbeat output against every
loaded source token. `public-gateway` uses its own directory and PAT.

Set `COMPOSE_PROFILES=private-gateway` in `.env` (`private-gateway,public-gateway`
for both), and set `NIWA_GITHUB_OWNER_ID` to your numeric GitHub account ID,
not your login. `./update` builds the enabled gateway from `src/niwa/gateway/`
and starts it; `./compose build private-gateway` builds it separately. The Go
toolchain stays in the gateway's build stage. The gateway runs as its own
`GATEWAY_UID` and shares only its host's `*-events` volume at `/var/lib/niwa`,
through the host's group (`HOST_GID`). Its checkpoints, event evidence and
ledgers live on its own `*-gateway-state` volume, which no Emacs service
mounts; set `"state_dir": "/var/lib/niwa-gateway"` in `config.json`.
`./update` refuses a config without it, sets the volumes' ownership with
[gateway-volumes.sh](gateway-volumes.sh), and moves state from an older
`inbox/.gateway`. Keep both volumes across restarts: they hold the inbox,
dispatcher records and gateway state. A successful start writes
`/var/lib/niwa/inbox/gateway.json`, visible to Emacs even if a source's poll fails.
`sh tests/gateway-isolation.sh` checks offline, with Podman, that the Emacs
uid cannot write the gateway's state.

To configure a dispatcher model, enable the [model broker](#model-broker-on-the-server)
and set `NIWA_DISPATCHER_BACKEND=Dispatcher`. This registers a gptel Anthropic
backend with a placeholder key and an invalid direct origin; restricted model
requests use a grant and the model socket instead. Do not copy a provider key
into `dispatcher.authinfo` or use the backend for ordinary interactive requests.
Revoke any API key previously installed for this purpose and remove that file.
Intake does not require the model key. Report starts are **blocked** pending
`M-x niwa-dispatcher-prove-host-credentials` on the execution host, with the
approved event assignments present. Neither assignment approval nor changing
the unattended option substitutes for that proof.

To rotate a gateway PAT, replace the `token` file with the new one at mode
`0600`, run `./compose restart private-gateway` (or `public-gateway`), check
its heartbeat for a successful poll, and revoke the old PAT. The gateway
loads credentials on start; the rotation does not reset its inbox or cursors.
To disable a gateway, stop its service before removing its profile from `.env`.

Treat the output of `./lobby-link private --host` as an owner credential.
Use `./lobby-link private PROJECT` for a project lobby instead.

### GitLab setup checklist

1. Use GitLab 18.11 or later; choose a maintained release, not just the
   compatibility floor. Add a `kind: "gitlab"` object to `sources` in
   `config.json`. Give it a unique `name`, its HTTPS `base_url` including any
   installation prefix, and full `repositories` paths such as `team/project`.
   In Emacs, configure the same name and URL in `niwa-forge-instances`.
   `change_request_authors` maps project paths to numeric bot author IDs for
   intake; approve senders separately on each assignment.
2. With a private CA, mount its PEM bundle for both the gateway and Emacs.
   Set `ca_bundle` in the gateway source and `:ca-bundle` in the Emacs
   instance to the respective mounted paths. Keep the bundle owned by root
   or the service user and not writable by group or others. Do not disable
   TLS verification.
3. Give the gateway a separate polling token per instance with `read_api`
   (optionally `read_repository`, no other scopes). Set `token_file` to a
   gateway-only file, mode `0600`. For private checkout fetches, configure a
   different owner `:read-credential` in Emacs auth-source with only
   `read_repository`. Keep both credentials out of projects and run environments.
4. For bot publishing, use a dedicated regular user or service account
   whose namespace can hold the fork, not a group or project token bot. Give
   it a personal `api` token without `sudo` or `admin_mode`, and no upstream
   role higher than Reporter. Protect the default branch and **never name the
   bot or any of its groups** in branch rules. Bot publishing requires GitLab
   metadata to report `enterprise: false`; otherwise use reports or publish
   explicitly as the owner. Select GitLab's private commit email for the bot
   or explicitly configure `:agent-commit-email`; Niwa refuses a fallback to
   the primary email. Review fork runners and secrets: a project member can
   run a fork MR pipeline in the parent project with the parent's resources.
5. If you enable signed merges or pipeline creation, keep a separate `api`
   project access token per project in the isolated gateway's credential
   volume. Set its path under `forge.instances.<name>.apply_token_files`.
   Prefer Developer when the target allows it; Maintainer also has the
   authority to change branch rules and CI settings. The broker refuses
   targets the token can push to. Use expiry dates on all tokens and watch the
   owner credential notices. For rotation, create a replacement with the
   same role and scopes, swap the `0600` file, restart the gateway, verify
   readiness, and revoke the old token.

See the [GitLab broker fragment](docs/gateway-gitlab-broker.example.json) for
the `broker.forge.instances` shape. For proposals, use a bot token and the
existing fork; apply-only instances need only `apply_token_files`. Enable the
forge route only with a gateway that has `state_dir`; see the
[staging checks](docs/always-on-live-test.md#broker-proposal-and-signed-write-checks).

See the [gateway README](https://github.com/FrauH0lle/niwa.el/blob/master/gateway/README.md)
for the source and broker configuration, and the
[GitLab proposal guide](https://github.com/FrauH0lle/niwa.el/blob/master/docs/propose-checks.md#gitlab-proposals)
for the Emacs publisher and per-instance broker cutover.

### Model broker on the server

With a `NIWA_BRANCH` that includes the model broker, add this top-level field
to the gateway's `config.json`:

```json
"broker": {
  "socket": "/var/lib/niwa/model/anthropic.sock",
  "isolation": "container",
  "model_key_file": "/run/niwa-gateway/anthropic-key",
  "max_run_tokens": 2000000,
  "host_cap_tokens": 10000000
}
```

Save a scoped Anthropic API key as `anthropic-key` next to `token`, owned by
the service user and mode `0600`. Only the gateway mounts this directory;
never put the key in `.env`, Emacs state, or the shared events volume. Choose
the per-run and rolling 24-hour host caps in weighted tokens, and set a
provider-side spend limit as the backstop. On a desktop, running the
gateway as the same user is an accepted low-friction option (B1(b)); it
does not hide the key from other processes running as that user. Check that
your Niwa build accepts `same_user` before choosing it. The server still
keeps the gateway credentials out of the Emacs container.

Run `./update` to build and start the enabled gateway. On its host's events
volume it creates the socket directories, `grants/`, and `grants-status/`
as the UID shared with Emacs. Emacs publishes grants; the gateway writes
status and keeps its spend ledger in `inbox/.gateway/`. Keep the events volume
across restarts. A restricted adapter receives only the model socket; tool
sandboxes must not receive it or the grant and accounting directories.

With both services running, verify the key is readable in the gateway but
not mounted in Emacs, and that an unknown nonce is refused with HTTP `403`.
This check sends no billable request. Use `public` instead for that host:

```sh
./compose exec -T private-gateway test -r /run/niwa-gateway/anthropic-key &&
./compose exec -T private sh -ec '
  test ! -e /run/niwa-gateway
  code=$(curl -sS --max-time 5 --noproxy "*" -o /dev/null -w "%{http_code}" \
    --unix-socket /var/lib/niwa/model/anthropic.sock \
    -H "X-Niwa-Run: unknown-smoke-nonce" -d "{}" http://localhost/v1/messages)
  test "$code" = 403
'
```

For GitHub App provisioning, see [GitHub App setup and readiness](https://github.com/FrauH0lle/niwa.el/blob/master/gateway/README.md#github-app-setup-and-readiness).
Keep the App PEM in the same gateway-only credential directory, mode `0600`.
Do not enable the forge route until the gateway's private state is isolated
from Emacs. Its separate socket directory
(`/var/lib/niwa/forge`) is for the host, never an adapter or run sandbox.

### Owner devices

With a build that supports owner devices, add `owner_devices` inside `broker`
in the gateway's `config.json` (with `"isolation": "container"`):

```json
"owner_devices": {
  "socket": "/var/lib/niwa/owner-device.sock",
  "admin_socket": "/var/lib/niwa-owner-devices/admin.sock",
  "state_dir": "/var/lib/niwa-owner-devices"
}
```

Rebuild and restart the gateway and Emacs services with `./update`. The shared
socket carries public keys and proofs. Only the gateway mounts the device
registry and its admin socket; never mount them in Emacs or a restricted run.
Keep the `*-owner-devices` volume across restarts. Use an updated relay build
so its viewer has the **Owner devices** panel.

Signed apply/operate also needs the tested build and exact HTTPS viewer origin
in `broker.owner_devices`. The gateway fails closed until an operator records
a real-device pass in its private state volume. After the phone checks in the
[test runbook](docs/always-on-live-test.md#stage-2--self-hosted-gitlab-spec-f-ticket-12),
run `./compose owner-devices HOST admit BUILD HTTPS_ORIGIN DEVICE BROWSER`
on the server (`python3` required); use `clear-admission` to withdraw it.
Never reuse a record for another build or origin.

From the server shell, with `qrencode` installed, enroll the first device:

```sh
./compose owner-devices private code
# On the viewer's host owner link, paste the words (or scan the QR and paste).
./compose owner-devices private list
# Compare the entire pending fingerprint with the viewer before activating it.
./compose owner-devices private activate FINGERPRINT
```

Keep the code in the server terminal and the viewer's enrollment field, not
in Emacs or a chat. Use `public` instead of `private` for that gateway. To add
another device, request enrollment in its viewer, then open **Owner devices**
on an enrolled viewer. Compare the fingerprints on both screens and tap add
only for the matching fingerprint. Remove a lost device from another enrolled
viewer, or run `./compose owner-devices private remove FINGERPRINT`. When no
enrolled device is still usable, repeat the shell enrollment and remove the
lost keys; generating a code does not revoke them.

## Running locally

Copy `.env.example` to `.env`, set `HOST_UID` to `id -u`, `TZ` to your IANA
time zone (e.g. `TZ=Europe/Berlin`) and `NIWA_RELAY_URL=ws://127.0.0.1:7466`,
run `./update`, add projects and run `~/Projekte/niwa.el/relay/relay`
alongside. With Docker instead of Podman, delete the `userns_mode` lines
from `compose.yaml`. A phone cannot reach `127.0.0.1`; use the desktop
browser.

## Updating

### The relay

`relay/update` runs on the relay's server as root. It installs the newest
`relay-*` release from GitHub, after checking it against the release's
`SHA256SUMS`, and restarts the relay. It never replaces a relay that is as new
or newer: it compares the commit times Go records in every build made from a
git checkout (`vcs.time`), so a build you deployed by hand stays until a
release with a later commit appears. A relay without that record is never
replaced. If the new relay does not come up, the previous binary is put back.

```sh
scp relay/update root@relay-server:/tmp/ && ssh root@relay-server /tmp/update --install
```

installs it as `/usr/local/sbin/relay-update` with a nightly timer at 4:30
(`journalctl -u relay-update`). `RELAY_REPO`, `RELAY_ASSET`, `RELAY_BIN` and
`RELAY_SERVICE` override the GitHub repository, asset name, binary path and
unit, and `--install` records them in the unit.

### The hosts

`./update` fetches the branch tips in `.env` and builds the image if needed
while the hosts still run, so a network or build failure changes nothing.
Then it stops the hosts cleanly, brings `src/` to the fetched tips, compiles
it in a one-off container without network, and migrates each host's user
state and project state before recreating the hosts. The hosts mount `src/` read-only: the
compile step is its only writer, so neither host can change code the other
loads. It checks migrations even when sources are unchanged; current sessions
are a no-op, but the hosts still briefly stop. Compilation or migration
failures prevent restart. The command refuses while a turn is running or a
running host does not answer; `--force` overrides only that busy check. Only
pushed commits reach the hosts. The image is rebuilt by itself when
`EXTRA_PACKAGES` or the files it is built from change; `./update --rebuild`
forces it, e.g. for new Emacs or ELPA versions. `init.el` changes need only
`./update`.

`/collab lobby rotate` inside a host (via `./attach`) revokes that lobby's
links; other lobbies are unaffected.
