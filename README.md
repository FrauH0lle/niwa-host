# niwa hosts

Headless Emacs daemons in containers. Each keeps a niwa lobby open on
a collaboration relay for every one of its projects; a lobby link is a
bookmark that survives restarts and lists, opens and creates sessions.

Use the connector-enabled Niwa and matching relay viewer (tested with
`0909c90a`). Reload browser tabs after updating the relay.

A lobby's container is the trust boundary. Admitted work can use the
container's files, credentials, and network without per-command prompts.
Use one project per container for per-lobby isolation. The example `private`
and `public` services have separate project mounts, state, and logins. If a
service has multiple projects, full and owner links to any of its lobbies
admit work with access to **all** of them. Group only equally trusted projects.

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
   - asks once for the relay URL (`wss://niwa.skadonk.me`) and the host
     token from `~/.emacs.d/site-lisp/config.el`, and writes `.env`;
   - clones niwa and gptel, builds the image (5-10 minutes) and starts
     both hosts;
   - installs user systemd units that start the hosts on boot and run
     `./update` nightly at 4:00 (it skips nights when a turn is running).

   Run `./deploy` again whenever these files change; the server keeps its
   `.env`, `src/` and `projects/`.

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
   link, never the owner link: it also grants session creation.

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
before changing anything, one branch per change, no commit, push or post
until the owner has reviewed it and approved the exact destination, and ask
whom to commit as. An existing `AGENTS.local.md` is left alone. For a project from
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

### Software the model needs

The model has no root in the containers, and they are recreated every
night, so whatever it installed with pacman would vanish anyway.

- **Python, Node and scientific packages** it installs itself, with uv,
  npm and micromamba:
  `uv sync`, `uv add`, `uv pip install`, `uv python install`, `uv tool
  install`, `npm install`, `npm ci` and `micromamba create` use the
  container's network access. Project environments land in the project
  (`.venv`, `node_modules`); uv's Pythons and tools, `npm install -g` and
  micromamba's environments (`~/tools/mamba`) land on the writable tools
  volume (`~/tools`), which survives the recreate. Put other binaries in
  `~/tools/bin`, first on `PATH`. A project that needs R or compiled
  libraries keeps an `environment.yml` (and an `environment.lock` from
  `micromamba env export -n NAME --explicit --md5`) in the repository, so removing the
  volume only means running `micromamba create` again. Pandoc is in the
  image for document conversion, without a PDF engine. micromamba is pinned
  by the `MICROMAMBA_VERSION` default in the `Dockerfile`; raise it to update.
- **Their configuration and state** is per project. A command started
  in a project keeps what its programs save under the XDG base
  directories (`~/.config`, `~/.local/share`, `~/.local/state`,
  `~/.cache`) in that project's `.xdg/` instead (`profile.sh`), so a
  `glab auth login` persists for that project. This applies to login shells,
  not read-only or draft Bash calls, and does not isolate credentials.
  `./project add` and `./update` list `/.xdg/` in
  the project's `.git/info/exclude`, so logins there are never committed.
  Edit them in `projects/HOST/NAME/.xdg/` on the server, or let the model
  log in from the project. Programs that ignore XDG use their own paths.
  Git keeps the host's configuration (`GIT_CONFIG_GLOBAL` in `compose.yaml`).
- **System packages** you add to the image: list them in
  `EXTRA_PACKAGES` in `.env` (Arch package names) and run `./update`,
  which rebuilds the image when the list changed.

`podman volume rm niwa-host_private-tools` (with the host stopped)
throws away what the model installed there.

### Reference repositories

Where the model should read a repository but never change it, make it a
reference instead. References are clones in `refs/HOST/NAME/`, outside the
projects, and the container sees them read-only at `refs/` inside the
project:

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

For another isolated lobby, add a service like `public` in `compose.yaml`
with its own project mount, state and tools volumes, and scoped credentials.
Give it a unique container name, hostname and `git/HOST` directory. Only
the person administering that service should receive its owner link. Sign-in
replaces that provider's login for the **whole daemon**; never enter API keys
in chat or shared `.env`.

- **With `NIWA_HOST_LOBBY=1`** (see below), the owner signs in under
  **Account** on the Workspaces page and can store an API key for OpenAI or
  Anthropic there. When no default has been chosen yet and the provider they
  sign in to is the only usable one, it becomes the default; otherwise they
  choose under **Models**. The default governs chats and delegated launches
  unless a role under **Models** names another provider.
- **Without it** (a project-only lobby), use **Session settings → Account**
  from an empty session to sign in to Codex or Claude Code. The host's
  `niwa-gpt6` preset and delegated launches use Codex even if the lead model
  changes. Other providers need a matching host preset and launch menu.

### A host with its own lobby

Set `NIWA_HOST_LOBBY=1` in `.env` (or run `NIWA_HOST_LOBBY=1 ./deploy HOST`,
which `./setup` stores there) for a fresh machine that serves one person.
After `./update`, each host starts a **Personal** workspace in its projects
directory when it has none, and `./lobby-link HOST` with no project prints the
host's owner link, waiting up to a minute for a fresh daemon. Treat it like
a password. Projects given by name keep working as before. Unset or `0`
changes nothing. `./update` creates the projects directory and refuses to
start when it is not owned by `HOST_UID`, the container's user.

The flag shares nothing between services: each keeps its own state, tools and
git credentials volumes and its own projects, and the login there, with the
quota it uses, is that host's alone.

### Running a host for one person

Each person gets their own host: their own model login, GitHub connection and
project files, shared with no one else. Use a machine you trust; as the
administrator you can reach everything on it.

**Provision a new person's host.** On a fresh machine, run
`NIWA_HOST_LOBBY=1 ./deploy HOST`, then `./lobby-link private`. To let them
connect GitHub from the browser, store the shared GitHub App once with
`./github-app private CLIENT_ID < app-private-key.pem`. The key goes into the
host's own state (mode 600); delete your copy of the file afterwards.
**Restart the host after `./github-app`** with `./compose restart private`:
the GitHub connector is installed at startup, so until then there is no
**Connect GitHub**. Do not sign in to a model or Git yourself: the person
does that in the browser.

**Check the host before sending the link.** `./compose ps` shows `private`
running, and `./lobby-link private` prints the link only once the daemon
answers (after a restart it waits up to a minute). Open that link yourself:
the Workspaces page loads, **Personal** opens, and its GitHub panel offers
**Connect GitHub**. If it does not, check `./compose logs private`, fix it
and restart again. Then send the link.

**What the AI can read.** The AI can read the GitHub App key and any token on
that host: Niwa and its helpers run as the same user, so the host itself is the
trust boundary, as in Niwa's `docs/permissions.md`.

**Send the owner link.** Send the link from `./lobby-link private` to the
person alone, in a private message. Whoever holds it controls that host, so
never post it in a channel or ticket. Tell them it is theirs, that you as
administrator can still reach the host, and to ask you for a new link if it
leaks.

**Rotate the link.** If a link has leaked or the person asks: run
`./lobby-link private --rotate`. The old link stops working, and the command
prints the new one to send privately. Their workspaces, files and model
login stay.

**Remove a host.** Export or keep whatever the person wants first. Then
`./compose down`, and delete the host's volumes (`podman volume rm
niwa-host_private-state niwa-host_private-tools`) and its
projects directory. That erases their model login, the stored GitHub key and
all their files; it cannot be undone. Also delete the GitHub App's
installation from the person's repository on GitHub.

### Inbox and Outbox

For two independent test hosts on Podman, as the deployment user create
the following files once, set `FORGE_TESTS=1` in `.env`, then run `./update`:

```sh
mkdir -p git/github git/gitlab
(umask 077; touch git/github/forge.env git/gitlab/forge.env)
```

This adds `github` and `gitlab` to normal host management. Each service
loads only its own `forge.env` in addition to the explicit settings in
`compose.forges.yaml`. Recreate the idle service after changing its file.
To retire both, pause their connections and stop the idle services with
`./compose stop github gitlab` **before** removing `FORGE_TESTS`. Their
state volumes and projects remain on disk.

Use a dedicated service with a disposable clone, not a shared public host.
The host resumes accepted, enabled connections at lobby startup. Installing
a package alone does not start polling. An admitted author can direct work
with the container's access. Reviewed replies do **not** gate shell commands,
Git pushes or API calls.

1. Provide only that service's credentials. GitHub reads `GITHUB_TOKEN` or
   `gh auth token`; GitLab reads `GITLAB_TOKEN` for a single HTTPS origin.
   A service-specific environment file is visible to the daemon and its
   tools. For connector-only credentials, use a separate account or container
   with a wrapped connector command, as described in Niwa's
   [provider guide](https://github.com/FrauH0lle/niwa.el/blob/master/docs/workspace-providers.md).
   Never put tokens in connection JSON, command arguments or project files.
   For self-hosted GitLab, set `NIWA_GITLAB_ORIGIN=https://gitlab.example.org`
   in `git/gitlab/forge.env` before recreating the service. This replaces
   GitLab.com for new browser connections. Use an HTTPS origin without a
   trailing slash or project path. It does not start polling or limit shell access.
2. `./attach HOST`, then `M-x niwa-connector-install` with
   `/src/niwa/connectors/github` or `/src/niwa/connectors/gitlab`. For an older
   installed snapshot, pause connections before `M-x niwa-connector-update`.
   In the project's owner lobby choose **Connections → + Add connection**
   (or `M-x niwa-connections` in its project directory). Use one connection
   per repository, only the tester's numeric account ID, no broad membership
   admission, and **Draft only**. Test credentials and metadata before saving;
   accepting and saving an enabled connection starts polling.
3. Before testing publication, protect the default branch and authorize the
   test bot identity, feature branch push and draft PR/MR creation in that
   clone's `AGENTS.local.md`. The default template asks who to commit as and
   leaves commit and push to the owner's reviewed approval. Provide scoped Git write access and a PR/MR API
   client separately; connectors only post replies. Disable auto-merge.

### Live acceptance on each forge

After the first successful poll, open a **new** issue: “@BOT add a `--version`
flag to the example CLI with a test. Push one feature branch and open a draft
PR/MR referencing this issue. Do not merge. Stage a reply with the link.”

| Next action | Expected result |
|---|---|
| Comment on the issue without mentioning the bot: “Also accept `-V`.” | Same task, same branch and PR/MR, updated tests. |
| On the PR/MR, post “@BOT include the program name; update this branch.” | A separate thread, not an automatic continuation. Verify the existing branch changes, no second PR/MR. Avoid concurrent edits from the issue task. |
| Add an inline follow-up on that bound PR/MR. | No mention needed. GitHub review summaries alone and GitLab internal notes do not count. |
| Try an unlisted author, then edit an old comment. | Neither starts work. |
| Switch to Reviewed; reject one draft and approve a fresh one. | No rejected post; exactly one approved reply on its source thread, no self-trigger. |
| Close the browser, post a follow-up, then reconnect. Restart an idle host. | One update, no duplicate reply after restart. |
| Close the issue and pause the connection. | Binding ends on observed closure; wait for that poll before pausing. No new polling while paused. |

Inspect the forge itself for commits, test results and post counts. If a send
is uncertain, check the thread and Outbox before retrying. Revoke test tokens
after the run.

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
- **A project has no lobby:** `./compose logs public | grep 'Lobby or connection startup failed'`.
- **A session is refused with "needs a decision in Emacs":** open it once
  via `./attach private`. A crash leaves session locks behind;
  `./compose stop` shuts down cleanly and releases them.

The server's private host has its own project copy and its own sessions;
they do not sync with your desktop.

## Running locally

Copy `.env.example` to `.env`, set `HOST_UID` to `id -u` and
`NIWA_RELAY_URL=ws://127.0.0.1:7466`, run `./update`, add projects and
run `~/Projekte/niwa.el/relay/relay` alongside. With Docker instead of
Podman, delete the `userns_mode` line from `compose.yaml`. A phone cannot
reach `127.0.0.1`; use the desktop browser.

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
