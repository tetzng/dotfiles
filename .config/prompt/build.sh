#!/bin/sh
set -eu

cd -- "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
mkdir -p bin
output=$(mktemp "$PWD/bin/.dotfiles-prompt.XXXXXX")
trap 'rm -f -- "$output"' EXIT HUP INT TERM
GOTOOLCHAIN=local GOWORK=off GOPROXY=off GOSUMDB=off CGO_ENABLED=0 \
    go build -buildvcs=false -trimpath -o "$output" .
chmod 755 "$output"
mv -f -- "$output" bin/dotfiles-prompt
