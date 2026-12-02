# Safe-use rules

These rules apply to anyone running CloakBrowser Manager from this fork, and they are binding for AI agents. If a task cannot be done without breaking one, stop and ask the user. Do not work around it.

The Manager drives a closed-source browser binary that runs without Chromium's sandbox, so the container is treated as possibly hostile. The rules assume it runs in that container: do not install or launch the Manager or the browser directly on the host.

`docker-compose.yml` in this repository already applies rules 1 to 3. Start the Manager with it (`docker compose up --build`) instead of writing your own `docker run` command, and do not loosen it.

## 1. Publish ports on 127.0.0.1 only

- Never publish a port without the loopback address: no `-p 8080:8080`, no `-p 9222:9222`, no `0.0.0.0`.
- Keep the `127.0.0.1:` prefix on the `ports:` entry. If 8080 is taken, change the host port with `MANAGER_PORT` in `.env`.
- When it runs on a server, reach it through an SSH tunnel (`ssh -L 8080:127.0.0.1:8080 user@server`). Do not change the binding to make it reachable.
- Do not expose the Manager beyond the machine by any other route, such as a public tunnel or a reverse proxy.

## 2. Mount nothing from the host

- State lives in the named volumes `manager-data` and `browser-cache`. Do not replace them with host paths.
- Never mount the home directory or anything under it, and never mount the Docker socket.
- Never use `--privileged`, and do not remove the hardening in the compose file: the unprivileged `user`, `cap_drop`, `read_only`, `security_opt`, the `host-addresses` helper, and the `egress-firewall` service the Manager's network runs through.
- Do not add a `restart:` policy. After a daemon restart Docker would start the container without waiting for the firewall. Start the stack with `docker compose up -d`, from a systemd unit if it should come up at boot.
- The one exception is the read-only Windows fonts folder described in the README, and only when the user asks for it.

## 3. Always set AUTH_TOKEN

- The compose file refuses to start without `AUTH_TOKEN` in `.env`. Generate one with `openssl rand -hex 32`. Do not use a guessable value and do not remove the check.
- The token protects the API, which can launch a browser with arbitrary flags. Keep it out of commits, logs and chat.
- Do not run the published `cloakhq/cloakbrowser-manager` image as a shortcut. It does not include this fork's fixes.

## 4. Pin what you run

- Build from this fork. If the user explicitly asks for a published image, reference it by digest (`name@sha256:...`), never by `latest` or a bare tag.
- The browser binary is downloaded into the `browser-cache` volume, and by default each launch moves to the newest build the vendor has published. Once the user has accepted a build, `CLOAKBROWSER_AUTO_UPDATE=false` in `.env` keeps the cached build and skips update checks.
- After that, do not unset the variable, change the release channel, run `cloakbrowser update` or `cloakbrowser clear-cache`, or delete the `browser-cache` volume (`docker compose down -v` deletes it) without asking. Each of those fetches whatever build is current.

## 5. Keep real identities out

- The license key is tied to the email address used to obtain it. Do not request or claim a key yourself, and never enter the user's personal or work email anywhere. Ask the user for a key they obtained with a dedicated address, then put it in `.env` or the Manager's Settings.
- Use throwaway accounts in profiles. Never sign in to the user's real accounts, and never import cookies, passwords or sessions from their everyday browser.
- Treat everything typed into a profile, proxy credentials included, as visible to the browser binary and to any page that compromises it.
