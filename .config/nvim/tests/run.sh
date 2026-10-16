#!/bin/sh
set -eu

config_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
case "${1:-all}" in
  all) suites="startup settings search explorer explorer_decor explorer_ignored buffers operations actions git blame markdown ui mouse integration" ;;
  startup|settings|search|explorer|explorer_decor|explorer_ignored|buffers|operations|actions|git|blame|markdown|ui|mouse|integration) suites="$1" ;;
  *) printf 'Usage: %s [all|startup|settings|search|explorer|explorer_decor|explorer_ignored|buffers|operations|actions|git|blame|markdown|ui|mouse|integration]\n' "$0" >&2; exit 2 ;;
esac
# Resolve mise/asdf shims before isolating XDG paths and their trust databases.
nvim_bin=$(NVIM_LOG_FILE=/dev/null nvim --headless -u NONE -n -i NONE -c 'lua io.write(vim.v.progpath)' -c qa)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/nvim-config-test.XXXXXX")
mkdir -p "$test_dir/config space/nvim" "$test_dir/data" "$test_dir/state" \
  "$test_dir/cache" "$test_dir/system/config" "$test_dir/system/data"
cp "$config_dir/init.lua" "$test_dir/config space/nvim/"
cp -R "$config_dir/lua" "$test_dir/config space/nvim/"

for suite in $suites; do
if env -u VIMINIT -u EXINIT -u MYVIMRC -u NVIM \
  NVIM_APPNAME=nvim \
  XDG_CONFIG_HOME="$test_dir/config space" \
  XDG_DATA_HOME="$test_dir/data" \
  XDG_STATE_HOME="$test_dir/state" \
  XDG_CACHE_HOME="$test_dir/cache" \
  XDG_CONFIG_DIRS="$test_dir/system/config" \
  XDG_DATA_DIRS="$test_dir/system/data" \
  NVIM_LOG_FILE="$test_dir/nvim.log" \
  NVIM_CONFIG_TEST_DIR="$test_dir" \
  NVIM_CONFIG_TEST_LUA="$config_dir/tests/${suite}_test.lua" \
  "$nvim_bin" --headless -n -i NONE -c 'lua dofile(vim.env.NVIM_CONFIG_TEST_LUA)'; then
  :
else
  printf 'Failed test artifacts: %s\n' "$test_dir" >&2
  exit 1
fi
done
rm -rf -- "$test_dir"
