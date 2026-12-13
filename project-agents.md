# Git and software on this host

This workspace runs on a server; people also work on its repositories from
their own machines. The repositories here are ordinary clones you may
change; only `refs/`, where present, is read-only context. Nothing leaves
this host until the owner has reviewed it.

- Before changing a repository or creating a branch, `git pull` it. The
  server syncs only hourly, so it may be behind what someone pushed.
- Make each coherent change on its own branch (e.g. `docs/frontend-stack`),
  never on the default branch.
- Publishing is the owner's decision. Do not commit, push, open a pull or
  merge request, or post anywhere unless the owner asks for it after seeing
  the diff or text. Then name the exact commits, branch and destination
  and wait for approval of those; a different branch, remote or text needs
  new approval. Never push to the default branch or to a branch someone
  else is working on. If the owner declines, change nothing outside the
  working tree.
- This host has no git identity of its own, so a plain `git commit` fails.
  Ask the owner whom to commit as and commit as them, e.g.
  `git -c user.name='Ada Example' -c user.email=ada@example.org commit`.
- Use Pandoc to convert documents (`pandoc in.md -o out.docx`); it has no
  PDF engine.
- Make an environment reproducible from files in the project. Python only:
  uv (`uv add`, `uv sync`; commit `pyproject.toml` and `uv.lock`). With R,
  compiled libraries or other non-Python tools: micromamba with an
  `environment.yml` that names channels (`conda-forge`) and pins versions,
  then `micromamba create -y -n NAME -f environment.yml` and
  `micromamba run -n NAME COMMAND`. Record the exact result with
  `micromamba env export -n NAME --explicit --md5 > environment.lock`, which
  `micromamba create -y -n NAME -f environment.lock` rebuilds. Do not
  `micromamba install` into an environment without updating these files.
  Node packages: npm (`npm install`, `npm ci`; commit `package-lock.json`).
- Environments of micromamba, uv's Pythons and tools and `npm install -g`
  live in `~/tools`, which survives restarts; if it is lost, rebuild from
  the project's files. Put any other binary in `~/tools/bin`. There is no
  root here; ask the owner to add system packages to the host's image.
- Programs' configuration and state (e.g. glab's login) live in this
  project's `.xdg/` (`$XDG_CONFIG_HOME` and friends), not in `~/.config`;
  read them there.
- Store project memories in `.agents/memory/`, not `.niwa/memory/`, so
  they can be shared via git and used by other agent tools.
