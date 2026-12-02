# Agent Instructions

## Safety rules for this fork (read first)

Before you build, run or reconfigure CloakBrowser Manager, read [SAFE-USE.md](SAFE-USE.md) and follow it. Its rules take priority over finishing a task quickly. If a task needs one broken, stop and ask the user.

In short:

1. Publish ports on `127.0.0.1` only.
2. Mount nothing from the host: no home directory, no Docker socket, no `--privileged`.
3. Never start the Manager without `AUTH_TOKEN`.
4. Build from this fork or pin images by digest, and leave `CLOAKBROWSER_AUTO_UPDATE=false` alone once it is set.
5. No real email for the license key and no real accounts in the browser.

## Issue tracking

This project uses **bd** (beads) for issue tracking. Run `bd onboard` to get started.

## Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --status in_progress  # Claim work
bd close <id>         # Complete work
bd sync               # Sync with git
```

## Landing the Plane (Session Completion)

**When ending a work session**, you MUST complete ALL steps below. Work is NOT complete until `git push` succeeds.

**MANDATORY WORKFLOW:**

1. **File issues for remaining work** - Create issues for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **PUSH TO REMOTE** - This is MANDATORY:
   ```bash
   git pull --rebase
   bd sync
   git push
   git status  # MUST show "up to date with origin"
   ```
5. **Clean up** - Clear stashes, prune remote branches
6. **Verify** - All changes committed AND pushed
7. **Hand off** - Provide context for next session

**CRITICAL RULES:**
- Work is NOT complete until `git push` succeeds
- NEVER stop before pushing - that leaves work stranded locally
- NEVER say "ready to push when you are" - YOU must push
- If push fails, resolve and retry until it succeeds

