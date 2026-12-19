complete -c update_all -f
complete -c update_all -s c -l cleanup \
    -d 'Run a full brew cleanup after upgrading'
complete -c update_all -s f -l fail-fast \
    -d 'Stop after the first failed section'
complete -c update_all -s h -l help \
    -d 'Show help'
complete -c update_all -s o -l only -x \
    -a 'brew rustup tldr gh mise completions' \
    -d 'Run only a section; may be repeated'
complete -c update_all -s v -l verbose \
    -d 'Print commands, durations, and native verbose output'
complete -c update_all -s n -l dry-run -d 'Print a plan without running updates'
complete -c update_all -s x -l except -x -a 'brew rustup tldr gh mise completions' -d 'Exclude a section'
complete -c update_all -l check -d 'Check selected commands'
complete -c update_all -l outdated -d 'List available updates'
complete -c update_all -l versions -d 'Show versions before and after'
