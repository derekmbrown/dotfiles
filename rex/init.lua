-- Rex config. Linked to ~/.config/rex/init.lua by zsh/install.zsh.
-- Check with: rex config check
-- Apply with: rex config reload
-- See all active bindings with: rex keymap

-- cmd+k clears the screen, like iTerm.
rex.bind("cmd+k", "com.superlogical.terminal.clear")

-- cmd+p opens the session navigator ("Change Session…").
rex.bind("cmd+p", "session.switch")
