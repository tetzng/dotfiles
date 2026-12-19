function abbrs --description 'Find a fish abbreviation'
    abbr --show | fzf --prompt='Abbreviation> ' --no-multi
end
