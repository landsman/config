# Omarchy caveats

What bites on the Omarchy side of the [T480](../../devices/t480/README.md), and
what to do about it. What this repo sets up is in [README.md](README.md). This
file is for what it does not, or cannot, fix.

## "Oopsie daisy, the lockscreen app died" flashes on wake

Suspend docked with the lid closed, wake undocked, and Hyprland shows its
lock-died picture (`/usr/share/hypr/lockdead.png`) for a second or two before
the password field. **The lock did not die and the session stays locked.**
Nothing to do but wait for it.

The external monitor is gone on wake and the laptop panel comes up a moment
later, so for that moment no screen has a lock window on it. Hyprland draws the
picture on any such screen once the session has been locked for longer than
`misc:lockdead_screen_delay` (1 s by default). It counts from when the session
was locked, not from when the screen came back, so **raising the delay alone
does not help**. Seen on Omarchy 4.6.3 with Hyprland 0.57.2.

Hyprland does not log the picture. These two lines from `omarchy-shell`, right
after the wake in `journalctl -b`, are the sign of it:

```
There are no outputs - creating placeholder screen
Not creating lock surface for screen ... as it is not backed by a valid wayland output.
```

If the picture stays, the lock really is gone: follow the instructions on it.

Known upstream, not fixed as of 2027-01-02:

| Where | What |
|-------|------|
| [omarchy#17798](https://github.com/omacom/omarchy/issues/17798) | The main report: a monitor waking from standby |
| [omarchy#16657](https://github.com/omacom/omarchy/issues/16657) | The same flash after suspend |
| [omarchy-pkgs#2280](https://github.com/omacom/omarchy-pkgs/pull/2280) | The fix: a Hyprland patch that counts the delay per monitor. A draft |
| [omarchy#18071](https://github.com/omacom/omarchy/pull/18071) | Raises the delay to 3 s, which works only with that patch |

Once both pull requests ship, delete this section. If it still flashes then,
raise the delay: one tester there needed 5 s.

## The dock is a patched copy

The tooltips come from `landsman.dock`, a copy of the packaged dock that
`make omarchy` patches (see [README.md](README.md)). So:

- **After an Omarchy update the dock stays at the old version** until
  `make omarchy` runs again. If the patch no longer fits, the script says so and
  keeps the old copy: remake `patches/landsman.dock.patch` against the new dock.
- **No "Launching…" message** for an app that takes over two seconds to open.
  The shell does not let a cloned dock show it.
- **A plain `omarchy plugin clone omarchy.dock` is broken**: it loses the pins and
  position, and clicking an app launches nothing. The shell gives a clone neither
  the dock settings nor the app library, so half of the patch reads `shell.json`
  and runs a library itself. Seen on Omarchy 4.6.3.

Known upstream, not fixed as of 2027-01-02:

| Where | What |
|-------|------|
| [omarchy#22639](https://github.com/omacom/omarchy/pull/22639) | The tooltip itself, as a setting |
| [omarchy#22137](https://github.com/omacom/omarchy/issues/22137) | A cloned dock launches nothing |
| [omarchy#22164](https://github.com/omacom/omarchy/pull/22164) | Gives a cloned dock its settings |

Once #22639 ships, run `omarchy plugin disable landsman.dock`, which brings the
packaged dock back, and `omarchy dock tooltips name`. Then delete the copy in
`~/.config/omarchy/plugins/`, the patch, its two lines in `install-plugins.sh` and
this section.
