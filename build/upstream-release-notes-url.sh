#!/bin/sh
# platform: host-agnostic
#   usage: upstream-release-notes-url.sh UPSTREAM_VERSION
#          Prints the URL of upstream remill's release notes for that version (bare: 6.0.1).
set -eu
printf 'https://github.com/lifting-bits/remill/releases/tag/v%s\n' "${1:?usage: upstream-release-notes-url.sh UPSTREAM_VERSION}"
