function paths --description 'List executable search paths in priority order'
    for i in (seq (count $PATH))
        set -l dir "$PATH[$i]"
        set -l owner other
        switch "$dir"
            case '*/mise/shims' '*/mise/installs/*'
                set owner mise
            case '/opt/homebrew/*' '/usr/local/Cellar/*'
                set owner brew
            case "$HOME/*"
                set owner user
            case /bin /sbin /usr/bin /usr/sbin
                set owner system
        end
        printf '%2d  %-7s  %s\n' $i "$owner" "$dir"
    end
end
