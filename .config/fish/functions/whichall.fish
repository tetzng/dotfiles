function whichall --description 'Show all command definitions and executable paths'
    test (count $argv) -gt 0; or return 2
    type --all -- $argv
end
