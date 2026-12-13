#!/bin/sh
# Offline checks of the lean research profile: what the image and the
# project instructions promise.  Does not build the image.
set -eu
cd "$(dirname "$0")/.."
fail() { echo "FAIL: $*" >&2; exit 1; }
has() { grep -q -- "$2" "$1" || fail "$1 lacks: $2"; }
lacks() { if grep -q -- "$2" "$1"; then fail "$1 still has: $2"; fi; }

# Image: Pandoc and micromamba added, uv and npm kept, environments on the
# volume that survives the recreate, caches on /tmp.
has Dockerfile ' uv '
has Dockerfile ' npm '
has Dockerfile 'pandoc-cli'
has Dockerfile 'micro.mamba.pm/api/micromamba'
has Dockerfile 'MAMBA_ROOT_PREFIX=/home/niwa/tools/mamba'
has Dockerfile 'CONDA_PKGS_DIRS=/tmp/'
# micromamba is installed before USER niwa, so /usr/local needs no root later.
[ "$(grep -n 'micro.mamba.pm' Dockerfile | cut -d: -f1)" -lt "$(grep -n '^USER niwa' Dockerfile | cut -d: -f1)" ] \
  || fail 'micromamba installed after USER niwa'

# Instructions: reproducible environments, owner-reviewed publication.
f=project-agents.md
has $f 'uv sync'
has $f 'npm ci'
has $f 'micromamba create'
has $f 'env export -n NAME --explicit --md5'
has $f 'pandoc'
has $f 'tools'
has $f 'owner'
lacks $f 'you may change, commit and push'
lacks $f 'Push the branch'
lacks $f '@swisstph.ch'
# The tools volume is listed in the compose file the README describes.
has compose.yaml 'private-tools:/home/niwa/tools'
echo ok
