#!/bin/sh
set -eu

path=${1:?Choose a local file}
dir=${path%/*}
prefix=$(git -C "${dir:-/}" rev-parse --show-prefix 2>/dev/null) || prefix=
printf '%s%s' "$prefix" "${path##*/}" | pbcopy
