function __update_all_command --argument-names verbose
    set -e argv[1]

    if test "$verbose" = true
        set -l escaped_argv (string escape -- $argv)
        printf '  $ %s\n' (string join ' ' -- $escaped_argv)
    end

    $argv
end

function __update_all_brew --argument-names verbose cleanup
    set -l verbose_args
    if test "$verbose" = true
        set verbose_args --verbose
    end

    __update_all_command $verbose brew update $verbose_args
    or return

    __update_all_command $verbose brew upgrade $verbose_args
    or return

    if test "$cleanup" = true
        __update_all_command $verbose brew cleanup $verbose_args
    end
end

function __update_all_rustup --argument-names verbose
    set -l verbose_args
    if test "$verbose" = true
        set verbose_args --verbose
    end

    __update_all_command $verbose rustup $verbose_args update
end

function __update_all_tldr --argument-names verbose
    __update_all_command $verbose tldr --update
end

function __update_all_completions --argument-names verbose
    __update_all_command $verbose fish_update_completions
end

function __update_all_gh --argument-names verbose
    __update_all_command $verbose gh extension upgrade --all
end

function __update_all_mise --argument-names verbose
    set -l verbose_args
    if test "$verbose" = true
        set verbose_args --verbose
    end

    __update_all_command $verbose mise $verbose_args self-update --yes
    set -l self_update_status $status

    if test $self_update_status -eq 130
        return 130
    end

    __update_all_command $verbose mise -C "$HOME" $verbose_args upgrade --yes
    set -l upgrade_status $status

    if test $upgrade_status -eq 130
        return 130
    end

    if test $self_update_status -ne 0
        return $self_update_status
    end

    return $upgrade_status
end

function __update_all_summary --argument-names succeeded skipped failed
    set -e argv[1..3]

    printf '\nSummary: %d succeeded, %d skipped, %d failed\n' \
        $succeeded $skipped $failed

    for detail in $argv
        printf '  %s\n' "$detail"
    end
end

function __update_all_help
    printf '%s\n' \
        'Usage: update_all [OPTIONS]' \
        '' \
        'Update Homebrew and common user-level tool ecosystems.' \
        '' \
        'Options:' \
        '  -c, --cleanup       Run a full brew cleanup after upgrading' \
        '  -f, --fail-fast     Stop after the first failed section' \
        '  -h, --help          Show this help' \
        '  -o, --only SECTION  Run only a section; may be repeated' \
        '  -v, --verbose       Print commands, durations, and native verbose output' \
        '' \
        'Sections:' \
        '  brew rustup tldr gh mise completions'
end

function update_all --description "Update some common tools and packages"
    argparse c/cleanup f/fail-fast h/help 'o/only=+' v/verbose -- $argv
    or return

    if set -q _flag_help
        __update_all_help
        return 0
    end

    if test (count $argv) -gt 0
        printf 'update_all: unexpected argument: %s\n' "$argv[1]" >&2
        return 2
    end

    set -l cleanup false
    set -q _flag_cleanup
    and set cleanup true

    set -l verbose false
    set -q _flag_verbose
    and set verbose true

    set -l all_sections brew rustup tldr gh mise completions

    if set -q _flag_only
        for requested_section in $_flag_only
            if not contains -- $requested_section $all_sections
                printf 'update_all: unknown section: %s\n' \
                    "$requested_section" >&2
                return 2
            end
        end
    end

    set -l succeeded 0
    set -l skipped 0
    set -l failed 0
    set -l summary_details

    for section in $all_sections
        if set -q _flag_only; and not contains -- $section $_flag_only
            continue
        end

        set -l command_name
        set -l label

        switch $section
            case brew
                set command_name brew
                set label Homebrew
            case rustup
                set command_name rustup
                set label 'Rust toolchain'
            case tldr
                set command_name tldr
                set label 'tldr pages'
            case completions
                set command_name fish_update_completions
                set label 'fish completions'
            case gh
                set command_name gh
                set label 'GitHub CLI extensions'
            case mise
                set command_name mise
                set label mise
        end

        if not type -q $command_name
            if set -q _flag_only
                set failed (math $failed + 1)
                set -a summary_details \
                    "Failed: $label (not found: $command_name)"
                printf '✗ %s (not found: %s)\n' \
                    "$label" "$command_name" >&2

                if set -q _flag_fail_fast
                    __update_all_summary \
                        $succeeded $skipped $failed $summary_details
                    return 127
                end
            else
                set skipped (math $skipped + 1)
                set -a summary_details \
                    "Skipped: $label (not found: $command_name)"
                printf '↷ %s (not found: %s)\n' "$label" "$command_name"
            end
            continue
        end

        printf '\n==> %s\n' "$label"

        set -l started_at 0
        if test "$verbose" = true
            set started_at (command date +%s)
        end

        set -l updater "__update_all_$section"
        $updater $verbose $cleanup
        set -l section_status $status

        set -l elapsed_seconds 0
        if test "$verbose" = true
            set elapsed_seconds (math (command date +%s) - $started_at)
        end

        if test $section_status -eq 0
            set succeeded (math $succeeded + 1)
            if test "$verbose" = true
                printf '✓ %s (%ds)\n' "$label" $elapsed_seconds
            else
                printf '✓ %s\n' "$label"
            end
        else
            set failed (math $failed + 1)
            set -a summary_details "Failed: $label (exit $section_status)"
            if test "$verbose" = true
                printf '✗ %s (exit %d, %ds)\n' \
                    "$label" $section_status $elapsed_seconds >&2
            else
                printf '✗ %s (exit %d)\n' "$label" $section_status >&2
            end

            if test $section_status -eq 130
                return 130
            end

            if set -q _flag_fail_fast
                __update_all_summary \
                    $succeeded $skipped $failed $summary_details
                return $section_status
            end
        end
    end

    __update_all_summary $succeeded $skipped $failed $summary_details

    if test $failed -gt 0
        return 1
    end
end
