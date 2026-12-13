#!/bin/sh
# Run the daemon.  /src is read-only here; ./update compiles it.
set -eu
# Group niwa also holds the GitHub signer, which writes its connector state.
umask 002
exec emacs --fg-daemon=niwa
