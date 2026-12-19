function recent --description 'Choose a recent directory'
    zoxide query --list | string join0 | __dot_pick_dir Recent
end
