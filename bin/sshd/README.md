# SSH over the tailnet: `make sshd`

So Rex and `ssh` on one machine can reach the other over Tailscale: the Mac
drives the T480's Arch install (`rex -S t480-omarchy ...`), and the T480
drives the Mac. Windows does the same in
[its own script](../../os/windows/README.md#rex-from-the-mac).
[`sshd.sh`](sshd.sh) runs on Arch and macOS and is skipped anywhere else. It
starts sshd only once it is locked down:

- **Key login only**, from [`sshd_config`](sshd_config), installed as a
  drop-in in `/etc/ssh/sshd_config.d/`: no passwords, no root, and one keys
  file owned by root instead of each user's `~/.ssh`, which any process running
  as that user could add a key to. The run fails if the main config does not
  include that folder, since the drop-in would then be ignored.
- **The keys** from [`os/windows/authorized_keys`](../../os/windows/authorized_keys),
  the one list for every install, written over `/etc/ssh/authorized_keys`. A key
  added on the machine is dropped on the next run. Each key carries `from=`
  with Tailscale's address ranges.
- **Tailscale's addresses only, in sshd itself.** The drop-in's `AllowUsers`
  refuses a login from anything outside `100.64.0.0/10` and
  `fd7a:115c:a1e0::/48`, whatever the key.
- **On Arch, the firewall too.** Omarchy turns `ufw` on with incoming traffic
  denied; the run fails if it is off, then adds `sshd-tailnet`, a rule that
  lets port 22 in on `tailscale0` alone. Any other rule that opens port 22 (the
  port, the `OpenSSH` profile, an all-ports rule) fails the run before sshd
  starts.
- **Not bound to the Tailscale address.** sshd can start before tailscaled has
  one, and would then not start at all, leaving the box unreachable until
  someone is at it. On the Mac it cannot be bound anyway: launchd listens for
  it on every interface.

## The Mac: open, but refusing

The Mac has no firewall this repo manages, so port 22 answers on whatever
network the Mac is on: anyone there can see that an SSH server runs. Logging in
is still refused before the key is even looked at, by `AllowUsers`. Closing the
port itself would take `pf`, whose `/etc/pf.conf` macOS rewrites on updates, so
it would need an anchor and a LaunchDaemon to load it. Not done until the
visible port is worth that.

The same line locks out everything off the tailnet on both machines, the owner
included: `ssh localhost` and a login from the local network are refused too.
With Tailscale down, the way back in is the machine's own keyboard.

`apply` turns Remote Login on through `launchctl`, which needs no Full Disk
Access, unlike `systemsetup -setremotelogin`. launchd starts one sshd per
connection, so a changed config is read by the next login without a reload.
Tailscale's own SSH server would do all of this, but the Mac runs the
`Tailscale.app` build, which does not have it.

## Re-running and first connection

Re-running is safe: ufw skips a rule it has, and sshd is reloaded rather than
restarted on Arch, so open sessions, Rex's included, survive it.

Once from each side, so the first connection, which trusts whatever host key it
is shown, goes over Tailscale:

```sh
ssh <user>@<host>
rex hosts add <host> ssh://<user>@<host>
rex hosts check
```

The machine that connects needs the private half of a key in
`os/windows/authorized_keys`. A new machine's key is added there, not on the
target.
