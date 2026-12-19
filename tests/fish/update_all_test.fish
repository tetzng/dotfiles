#!/usr/bin/env fish

set -l repo_root (path resolve (path dirname (status filename))/../..)
source "$repo_root/.config/fish/functions/update_all.fish"

set -g __test_failures 0
set -g __test_calls
set -g __test_failure
set -g __test_failure_status 1
set -g __test_second_failure
set -g __test_second_failure_status 1
set -g __test_output_call
set -g __test_stdout
set -g __test_stderr

function __test_record
    set -l call (string join ' ' -- $argv)
    set -ga __test_calls "$call"
    if set -q __inventory_call; and test (count $__test_calls) -eq $__inventory_call
        return $__inventory_status
    end

    if test "$call" = "$__test_output_call"
        if test -n "$__test_stdout"
            printf '%s\n' "$__test_stdout"
        end
        if test -n "$__test_stderr"
            printf '%s\n' "$__test_stderr" >&2
        end
    end

    if test -n "$__test_failure"; and test "$call" = "$__test_failure"
        return $__test_failure_status
    end

    if test -n "$__test_second_failure"; and test "$call" = "$__test_second_failure"
        return $__test_second_failure_status
    end

    return 0
end

function brew
    __test_record brew $argv
end

function rustup
    __test_record rustup $argv
end

function pez
    __test_record pez $argv
end

function tldr
    __test_record tldr $argv
end

function gh
    __test_record gh $argv
end

function mise
    __test_record mise $argv
end

function fish_update_completions
    __test_record fish_update_completions $argv
end

function __test_reset
    set -g __test_calls
    set -g __test_failure
    set -g __test_failure_status 1
    set -g __test_second_failure
    set -g __test_second_failure_status 1
    set -g __test_output_call
    set -g __test_stdout
    set -g __test_stderr
end

function __test_equal --argument-names name actual expected
    if test "$actual" = "$expected"
        printf 'ok - %s\n' "$name"
        return
    end

    printf 'not ok - %s\n  expected: %s\n  actual:   %s\n' \
        "$name" "$expected" "$actual" >&2
    set -g __test_failures (math $__test_failures + 1)
end

function __test_contains --argument-names name haystack needle
    if string match --quiet -- "*$needle*" "$haystack"
        printf 'ok - %s\n' "$name"
        return
    end

    printf 'not ok - %s\n  missing: %s\n' "$name" "$needle" >&2
    set -g __test_failures (math $__test_failures + 1)
end

function __test_not_contains --argument-names name haystack needle
    if not string match --quiet -- "*$needle*" "$haystack"
        printf 'ok - %s\n' "$name"
        return
    end

    printf 'not ok - %s\n  unexpected: %s\n' "$name" "$needle" >&2
    set -g __test_failures (math $__test_failures + 1)
end

function __test_matches --argument-names name haystack pattern
    if string match --quiet --regex -- "$pattern" "$haystack"
        printf 'ok - %s\n' "$name"
        return
    end

    printf 'not ok - %s\n  unmatched pattern: %s\n' \
        "$name" "$pattern" >&2
    set -g __test_failures (math $__test_failures + 1)
end

# Removing the continue-on-error path should make this test fail: a failure in
# one independent updater must not prevent later updaters from running.
begin
    __test_reset
    set -g __test_failure 'tldr --update'
    set -g __test_failure_status 17

    set -l output (update_all 2>&1)
    set -l result $status
    set -l output_text (string join \n -- $output)
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_contains 'continues after an independent updater fails' \
        "$calls_text" 'gh extension upgrade --all'
    __test_contains 'continues through the final updater after a failure' \
        "$calls_text" "mise -C $HOME upgrade --yes"
    __test_equal 'returns a non-zero summary status' "$result" 1
    __test_contains 'reports the failed section in the summary' \
        "$output_text" 'Failed: tldr pages (exit 17)'
end

# Restoring unconditional brew cleanup should make this test fail: Homebrew
# already performs install cleanup and periodic full cleanup after upgrades.
begin
    __test_reset

    update_all >/dev/null 2>&1
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_not_contains 'does not run full Homebrew cleanup by default' \
        "$calls_text" 'brew cleanup'
    __test_not_contains 'does not update fish plugins even while pez is installed' \
        "$calls_text" 'pez upgrade'
end

# Ignoring --cleanup should make this test fail: explicit cleanup must remain
# available even though it is no longer part of the default path.
begin
    __test_reset

    update_all --cleanup >/dev/null 2>&1
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_contains 'runs full Homebrew cleanup when requested' \
        "$calls_text" 'brew cleanup'
end

# Dropping the explicit working directory should make this test fail: global
# maintenance must not inherit a project-local mise configuration.
begin
    __test_reset

    update_all >/dev/null 2>&1
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_contains 'upgrades mise tools from the home configuration scope' \
        "$calls_text" "mise -C $HOME upgrade --yes"
end

# Returning immediately when mise self-update fails should make this test fail:
# the installed mise can still upgrade managed tools after its own update fails.
begin
    __test_reset
    set -g __test_failure 'mise self-update --yes'
    set -g __test_failure_status 17

    set -l output (update_all --only mise 2>&1)
    set -l result $status
    set -l output_text (string join \n -- $output)
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_contains 'mise tool upgrades continue after self-update fails' \
        "$calls_text" "mise -C $HOME upgrade --yes"
    __test_contains 'mise failure is retained in the final summary' \
        "$output_text" 'Failed: mise (exit 17)'
    __test_equal 'mise self-update failure remains non-zero' "$result" 1
end

# Continuing after a mise self-update interrupt should make this test fail:
# Ctrl-C is an abort request, not an ordinary recoverable updater failure.
begin
    __test_reset
    set -g __test_failure 'mise self-update --yes'
    set -g __test_failure_status 130

    update_all --only mise >/dev/null 2>&1
    set -l result $status
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_not_contains 'mise self-update interrupt stops tool upgrades' \
        "$calls_text" "mise -C $HOME upgrade --yes"
    __test_equal 'mise self-update interrupt preserves status 130' \
        "$result" 130
end

# Prioritizing an earlier ordinary failure over a later interrupt should make
# this test fail: any status 130 in a compound updater must abort the full run.
begin
    __test_reset
    set -g __test_failure 'mise self-update --yes'
    set -g __test_failure_status 17
    set -g __test_second_failure "mise -C $HOME upgrade --yes"
    set -g __test_second_failure_status 130

    update_all >/dev/null 2>&1
    set -l result $status
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_not_contains 'mise tool-upgrade interrupt stops later sections' \
        "$calls_text" fish_update_completions
    __test_equal 'mise tool-upgrade interrupt takes priority' "$result" 130
end

# Moving completion generation before another updater should make this test
# fail: generated completions should reflect the final updated tool set.
begin
    __test_reset

    update_all >/dev/null 2>&1

    __test_equal 'regenerates fish completions after all other updates' \
        "$__test_calls[-1]" fish_update_completions
end

# Removing wrapper-level progress output should make this test fail: native
# updater output needs concise section boundaries and outcomes.
begin
    __test_reset

    set -l output (update_all 2>&1)
    set -l output_text (string join \n -- $output)

    __test_contains 'prints a section heading' \
        "$output_text" '==> Homebrew'
    __test_contains 'prints a section success result' \
        "$output_text" '✓ Homebrew'
end

# Ignoring section selection should make this test fail: targeted retries must
# run only the requested updater and its dependent substeps.
begin
    __test_reset

    set -l output (update_all --only mise 2>&1)
    set -l result $status
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_equal 'runs only the requested section' \
        "$calls_text" \
        "mise self-update --yes | mise -C $HOME upgrade --yes"
    __test_equal 'returns success for a successful selected section' \
        "$result" 0
end

# Ignoring --fail-fast should make this test fail: callers must be able to
# choose the original stop-on-first-error behavior and receive that status.
begin
    __test_reset
    set -g __test_failure 'tldr --update'
    set -g __test_failure_status 17

    update_all --fail-fast >/dev/null 2>&1
    set -l result $status
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_contains 'fail-fast reaches the failing section' \
        "$calls_text" 'tldr --update'
    __test_not_contains 'fail-fast does not run later sections' \
        "$calls_text" 'gh extension upgrade --all'
    __test_equal 'fail-fast preserves the updater status' "$result" 17
end

# Treating an interrupt like a recoverable updater failure should make this
# test fail: Ctrl-C must abort the whole maintenance run immediately.
begin
    __test_reset
    set -g __test_failure 'tldr --update'
    set -g __test_failure_status 130

    update_all >/dev/null 2>&1
    set -l result $status
    set -l calls_text (string join ' | ' -- $__test_calls)

    __test_not_contains 'an interrupt stops later sections' \
        "$calls_text" 'gh extension upgrade --all'
    __test_equal 'an interrupt preserves status 130' "$result" 130
end

# Ignoring --verbose or forwarding it indiscriminately should make this test
# fail: the wrapper prints commands and maps native verbosity explicitly.
begin
    __test_reset

    set -l output (update_all --verbose \
        --only brew --only rustup --only mise 2>&1)
    set -l result $status
    set -l output_text (string join \n -- $output)
    set -l calls_text (string join ' | ' -- $__test_calls)
    set -l expected_calls (string join ' | ' -- \
        'brew update --verbose' \
        'brew upgrade --verbose' \
        'rustup --verbose update' \
        'mise --verbose self-update --yes' \
        "mise -C $HOME --verbose upgrade --yes")

    __test_equal 'maps verbose flags for supported updaters' \
        "$calls_text" "$expected_calls"
    __test_contains 'verbose output prints the exact command' \
        "$output_text" '$ brew update --verbose'
    __test_matches 'verbose output reports section duration' \
        "$output_text" '✓ Homebrew \([0-9]+s\)'
    __test_equal 'verbose execution preserves success' "$result" 0
end

# Removing skip reporting should make this test fail: optional tools that are
# absent during the default run are not errors, but explicitly selecting one
# means the requested maintenance could not be performed.
begin
    __test_reset
    functions --erase gh
    set -l saved_path $PATH
    set -gx PATH /nonexistent

    set -l default_output (update_all 2>&1)
    set -l default_result $status
    set -l default_output_text (string join \n -- $default_output)

    __test_reset
    set -l selected_output (update_all --only gh 2>&1)
    set -l selected_result $status
    set -l selected_output_text (string join \n -- $selected_output)

    set -gx PATH $saved_path
    function gh
        __test_record gh $argv
    end

    __test_contains 'reports a missing optional updater as skipped' \
        "$default_output_text" '↷ GitHub CLI extensions (not found: gh)'
    __test_contains 'counts a missing updater in the summary' \
        "$default_output_text" '5 succeeded, 1 skipped, 0 failed'
    __test_contains 'names a skipped updater in the summary' \
        "$default_output_text" \
        'Skipped: GitHub CLI extensions (not found: gh)'
    __test_equal 'skipping a missing optional updater succeeds' \
        "$default_result" 0
    __test_contains 'explicitly selected missing updater is a failure' \
        "$selected_output_text" \
        'Failed: GitHub CLI extensions (not found: gh)'
    __test_equal 'explicitly selected missing updater is non-zero' \
        "$selected_result" 1
end

# Treating --help as an unknown option should make this test fail: users need
# discoverable options and section names without running any updater.
begin
    __test_reset

    set -l output (update_all --help 2>&1)
    set -l result $status
    set -l output_text (string join \n -- $output)

    __test_contains 'help documents command usage' \
        "$output_text" 'Usage: update_all [OPTIONS]'
    __test_contains 'help documents selectable sections' \
        "$output_text" 'brew rustup tldr gh mise completions'
    __test_equal 'help does not run updater commands' \
        (count $__test_calls) 0
    __test_equal 'help exits successfully' "$result" 0
end

# Redirecting updater output inside the wrapper should make this test fail:
# native stdout and stderr must remain visible to the caller.
begin
    __test_reset
    set -g __test_output_call 'tldr --update'
    set -g __test_stdout 'native stdout marker'
    set -g __test_stderr 'native stderr marker'

    set -l output (update_all --only tldr 2>&1)
    set -l output_text (string join \n -- $output)

    __test_contains 'preserves native updater stdout' \
        "$output_text" 'native stdout marker'
    __test_contains 'preserves native updater stderr' \
        "$output_text" 'native stderr marker'
end

# Removing section validation should make this test fail: a misspelled retry
# target must be an error rather than a successful no-op.
begin
    __test_reset

    set -l output (update_all --only unknown 2>&1)
    set -l result $status
    set -l output_text (string join \n -- $output)

    __test_contains 'rejects an unknown section with a useful error' \
        "$output_text" 'update_all: unknown section: unknown'
    __test_equal 'an unknown section does not run updater commands' \
        (count $__test_calls) 0
    __test_equal 'an unknown section returns usage status' "$result" 2
end

# Leaving positional arguments after argparse should make this test fail: a
# typo must not silently trigger every updater.
begin
    __test_reset

    set -l output (update_all unexpected 2>&1)
    set -l result $status
    set -l output_text (string join \n -- $output)

    __test_contains 'rejects an unexpected positional argument' \
        "$output_text" 'update_all: unexpected argument: unexpected'
    __test_equal 'an unexpected argument runs no updater commands' \
        (count $__test_calls) 0
    __test_equal 'an unexpected argument returns usage status' "$result" 2
end

# A retired plugin manager must not run even if an old retry command selects it.
begin
    __test_reset

    update_all --only pez >/dev/null 2>&1
    set -l result $status

    __test_equal 'rejects the retired pez section' "$result" 2
    __test_equal 'the retired pez section runs no updater commands' \
        (count $__test_calls) 0
end

# Removing the custom completion should make this test fail: option names and
# section values should be discoverable from the command line.
begin
    set -l completion_file \
        "$repo_root/.config/fish/completions/update_all.fish"
    if test -f "$completion_file"
        source "$completion_file"
    end

    set -l option_output (complete -C 'update_all --')
    set -l option_text (string join ' ' -- $option_output)
    set -l section_output (complete -C 'update_all --only ')
    set -l section_text (string join ' ' -- $section_output)

    __test_contains 'completion exposes --cleanup' \
        "$option_text" --cleanup
    __test_contains 'completion exposes --fail-fast' \
        "$option_text" --fail-fast
    __test_contains 'completion exposes --help' \
        "$option_text" --help
    __test_contains 'completion exposes --only' \
        "$option_text" --only
    __test_contains 'completion exposes --verbose' \
        "$option_text" --verbose

    for section in brew rustup tldr gh mise completions
        __test_matches "completion exposes the $section section" \
            "$section_text" "(^| )$section(\\t|\$)"
    end
    __test_not_contains 'completion omits the retired pez section' \
        "$section_text" pez
end

begin
    __test_reset
    set -l plan (update_all --dry-run --cleanup --except tldr --except gh | string collect)
    __test_equal 'preview does not execute commands' (count $__test_calls) 0
    __test_contains 'preview includes requested cleanup' "$plan" 'brew cleanup'
    __test_contains 'preview includes runtime upgrades' "$plan" 'upgrade --yes'
    __test_not_contains 'preview excludes selected sections' "$plan" 'tldr --update'
    __test_not_contains 'preview excludes multiple sections' "$plan" 'extension upgrade'
    update_all --check >/dev/null
    __test_equal 'checks available commands' $status 0
    __test_equal 'check never updates' (count $__test_calls) 0

    update_all --outdated >/dev/null
    __test_equal 'queries supported sections without installing' (string join ' | ' -- $__test_calls) \
        "brew outdated --verbose | rustup check | gh extension upgrade --all --dry-run | mise -C $HOME outdated"

    __test_reset
    update_all --only brew --versions >/dev/null
    __test_equal 'inventory surrounds actual updates' (string join ' | ' -- $__test_calls) \
        'brew list --versions | brew update | brew upgrade | brew list --versions'

    __test_reset
    for pair in '--only brew --except brew' '--except unknown' '--dry-run --versions' '--check --cleanup' '--outdated --dry-run'
        update_all (string split ' ' -- "$pair") >/dev/null 2>&1
        __test_equal "rejects $pair" $status 2
    end
    __test_equal 'invalid options never execute' (count $__test_calls) 0
end

for position in 1 4
    __test_reset
    set -g __inventory_status 130
    set -g __inventory_call $position
    update_all --versions --only brew --only rustup >/dev/null 2>&1
    set -l result $status
    set -e __inventory_call
    __test_equal "inventory interrupt $position preserves status" $result 130
    __test_equal "inventory interrupt $position stops updates" (count $__test_calls) $position
end

for position in 1 4
    __test_reset
    set -g __inventory_status 7
    set -g __inventory_call $position
    update_all --versions --fail-fast --only brew --only rustup >/dev/null 2>&1
    set -l result $status
    set -e __inventory_call
    __test_equal "failed inventory $position preserves status" $result 7
    __test_equal "failed inventory $position halts a fail-fast run" (count $__test_calls) $position
end

begin
    __test_reset
    set -g __test_failure 'brew list --versions'
    set -g __test_failure_status 7
    set -g __test_second_failure 'brew upgrade'
    set -g __test_second_failure_status 9
    set -l output (update_all --versions --only brew --only rustup 2>&1 | string collect)
    __test_contains 'updater failure has priority over failed inventory' "$output" 'Homebrew (exit 9)'
    __test_contains 'other sections still run' "$output" 'Rust toolchain'
end

if test $__test_failures -gt 0
    printf '%d test assertion(s) failed\n' $__test_failures >&2
    exit 1
end

printf 'all update_all tests passed\n'
