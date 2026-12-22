# OpenCode v2 server manager

Opened Chat speaks the documented OpenCode v2 API (`/api/info`, `/api/project`, `/api/session`, etc.), verified previously against v2.5.0. A working compatible `opencode` executable must already be installed. This manager deliberately does **not** install an arbitrary current OpenCode release: its API may differ.

Use a dedicated unprivileged Linux account with Bash, curl, flock, setsid, Python 3 and GNU coreutils. Run:

```sh
bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/opencode-setup.sh)"
```

Enter the public HTTPS origin of your already-configured reverse proxy and a private password (not echoed). The manager starts OpenCode on 127.0.0.1:4096, checks the authenticated v2 endpoints, and retains its last origin and password in a private directory (0700, password file 0600). Configure your trusted proxy to forward that port; do not publish plaintext HTTP or the port directly. The startup command does not create a Docker tunnel or automatically resume a stopped container; configure auto-start or wake behavior at your hosting service separately.

Run the same command again while running to choose stop or keep running. The manager only stops a process it owns. For scripting, add `-- start`, `-- stop` or `-- status` to the command. Set `OPENCODE_PUBLIC_URL`, `OPENCODE_PASSWORD`, and `OPENED_PROJECTS_ROOT` explicitly if needed; workspace defaults to `$HOME/work`, and port can be changed with `OPENCODE_PORT`. Keep the password in a secret manager instead of a shell command history.

Existing projects/history stay untouched. New Opened Chat projects are direct children of the dedicated directory; existing folders under that directory can also be opened as projects. In Files, the current project is the default folder. Select its parent, the dedicated projects directory, or explicitly confirm full-server mode to explore elsewhere. Outside project mode, agent attachment is not exposed. Files and shell remain subject to the server user's operating-system permissions. Do not use OpenCode with privileged accounts or untrusted projects.
