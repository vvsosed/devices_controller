# nano is the editor: BusyBox is built without vi (recipes-core/busybox).
# /etc/profile reads this file and then sets EDITOR=vi only if EDITOR is still
# empty. tmux takes VISUAL, then EDITOR, and uses vi's keys when the name
# holds "vi". A ~/.profile, read after this file, can set others.
EDITOR=nano
VISUAL=nano
export EDITOR VISUAL
