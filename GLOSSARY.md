# niwa hosts

Self-hosted Niwa: headless Emacs daemons in containers that people reach from
a browser. The design for unattended, always-on work is niwa behavior and
lives with niwa (`niwa.el/.scratch/always-on/`); this glossary keeps only the
deployment terms.

## Language

**Owner**:
The person a host belongs to, and the only one who can grant authority there.
_Avoid_: user, admin, operator

**Host**:
An isolated environment with its own Emacs, logins and credentials that serves
one or more projects. It is the trust boundary: whoever can work in it can reach
everything in it.
_Avoid_: container, instance, server, agent

**Project**:
A directory a host serves, with its own lobby, where work happens. It may hold
one repository, several, plain files, or nothing yet. Niwa calls it a
workspace.
_Avoid_: repo, repository (a project is not one)
