---
paths:
  - "**/compose*.yml"
  - "**/compose*.yaml"
  - "**/docker-compose*.yml"
  - "**/docker-compose*.yaml"
---

# Docker Compose files

What a `compose.yml` of mine does by default, one section per concern.

## Ports on 127.0.0.1

**Every published port names the loopback address: `"127.0.0.1:8080:80"`,
never `"8080:80"`.** Without a host address Docker publishes on every interface,
`0.0.0.0` and `[::]`, so a laptop on café Wi-Fi serves its dev database to
everyone on it. The firewall does not stop it: macOS lets Docker Desktop through,
and on Linux Docker's own iptables rules sit ahead of ufw. A dev default such as
`root/rootpassword` or a Redis with no password is only safe while nothing
outside can connect.

- **A port only another container uses is not published at all.** Services on
  one Compose network reach each other by service name.
- **A port another device must reach** (a phone testing the app) is the one
  exception, on its own line with a comment saying why.
- **The same in `docker run`:** `-p 127.0.0.1:8080:80`.
- **A running stack picks it up** after `docker compose up -d --force-recreate`.

`make docker-loopback` sets the daemon's default to 127.0.0.1 on my machines,
as a net under this rule, not instead of it: the compose file also runs on
machines that do not have it.
