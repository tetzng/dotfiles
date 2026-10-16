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
