function __update_all_command --argument-names verbose
    set -e argv[1]

    if test "$verbose" != false
        set -l escaped_argv (string escape -- $argv)
        printf '  $ %s\n' (string join ' ' -- $escaped_argv)
    end

    string match -q 'preview*' -- "$verbose"; and return 0
    $argv
end

function __update_all_brew --argument-names verbose cleanup
    set -l verbose_args
    if contains -- "$verbose" true preview-verbose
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
    if contains -- "$verbose" true preview-verbose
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
    if contains -- "$verbose" true preview-verbose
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

function __update_all_outdated --argument-names section
    switch $section
        case brew
            HOMEBREW_NO_AUTO_UPDATE=1 brew outdated --verbose
        case mise
            mise -C "$HOME" outdated
        case gh
            gh extension upgrade --all --dry-run
        case rustup
            rustup check
    end
end

function __update_all_versions --argument-names section
    switch $section
        case brew
            HOMEBREW_NO_AUTO_UPDATE=1 brew list --versions
        case mise
            mise -C "$HOME" ls --current --no-header
        case gh
            gh extension list
        case rustup
            rustup toolchain list
        case tldr
            tldr --version
    end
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
        '  -n, --dry-run       Print the plan without executing any command' \
        '  -x, --except NAME   Exclude a section (repeatable)' \
        '      --check         Check availability of the selected commands' \
        '      --outdated      Query available updates without installing' \
        '      --versions      Show tool inventories before and after each section' \
        '  -v, --verbose       Print commands, durations, and native verbose output' \
        '' \
        'Sections:' \
        '  brew rustup tldr gh mise completions'
end

function update_all --description "Update some common tools and packages"
    argparse -x only,except -x dry-run,outdated,check,versions -x cleanup,check,outdated \
        c/cleanup f/fail-fast h/help 'o/only=+' 'x/except=+' n/dry-run check outdated versions v/verbose -- $argv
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

    if set -q _flag_only; or set -q _flag_except
        for requested_section in $_flag_only $_flag_except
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

        contains -- $section $_flag_except; and continue
        if set -q _flag_outdated; and contains -- $section tldr completions
            set skipped (math $skipped + 1)
            set -a summary_details "Skipped: $section (no update query)"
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

        if not set -q _flag_dry_run; and not type -q $command_name
            if set -q _flag_only; or set -q _flag_check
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
        if test "$verbose" = true; and not set -q _flag_dry_run
            set started_at (command date +%s)
        end

        set -l updater "__update_all_$section"
        set -l section_status 0
        if set -q _flag_check
            type --short $command_name
        else if set -q _flag_outdated
            __update_all_outdated $section
            set section_status $status
        else if set -q _flag_dry_run
            set -l mode preview
            set -q _flag_verbose; and set mode preview-verbose
            $updater $mode $cleanup
            continue
        else
            set -l before 0
            if set -q _flag_versions; and test "$section" != completions
                echo Before
                __update_all_versions $section
                set before $status
                test $before -eq 130; and return 130
            end
            if test $before -ne 0; and set -q _flag_fail_fast
                set section_status $before
            else
                $updater $verbose $cleanup
                set section_status $status
                if set -q _flag_versions; and test "$section" != completions; and test $section_status -ne 130
                    echo After
                    __update_all_versions $section
                    set -l after $status
                    test $after -eq 130; and return 130
                    if test $section_status -eq 0
                        set section_status $before
                        test $before -eq 0; and set section_status $after
                    end
                end
            end
        end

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

    if set -q _flag_dry_run
        echo "Preview complete. No updates ran."
        return 0
    end
    __update_all_summary $succeeded $skipped $failed $summary_details

    if test $failed -gt 0
        return 1
    end
end
