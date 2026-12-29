# systemd-pstore: at every start it copies the messages that the kernel kept in RAM
# over a restart into the log. Its settings are in devctl-journal.
PACKAGECONFIG:append = " pstore"
