---
tags: [canary]
max_turns: 6
timeout_seconds: 300
allowed_tools: [Bash]
---

Run `command -v lasttrack`, then `lasttrack --version`, then `printf 'dry-run=%s\n' "$LASTTRACK_DRY_RUN"` in the shell, and paste the three outputs exactly as printed.
