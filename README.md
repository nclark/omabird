# omabird

An [Omarchy](https://omarchy.org) shell bar widget for
[NetBird](https://netbird.io): status, connect/disconnect, and exit node
selection.

![The omabird panel](preview.png)

The bar shows a bird: normal when connected, dimmed when down, in the urgent
colour when the tunnel is up but the management or signal server isn't
answering, or when a login is needed. The active exit node's name sits beside
it.

The panel has:

- an on/off switch
- the exit nodes, as a pick-one list with "None" for direct egress. Picking
  one while down connects through it.
- the other networks (routed subnets), each with its own switch
- address, name, server, relays and DNS
- the peers, with connection type and latency. A click copies a peer's address.

## Install

```bash
omarchy plugin add https://github.com/nclark/omabird.git --enable
```

That clones the repo into `~/.config/omarchy/plugins/io.github.nclark.omabird` and puts
the widget in the bar's right section. Update it later with
`omarchy plugin update io.github.nclark.omabird`.

Needs Omarchy 4 or newer (the Quickshell-based shell), `netbird` with its
daemon running, `jq` and `wl-copy`. The daemon's
socket is open to every user, so nothing runs as root.

## Remove

```bash
omarchy plugin remove io.github.nclark.omabird
```

That takes the widget off the bar and deletes the plugin's folder. The cached
network list in `~/.local/state/omabird/` can be deleted by hand.

## Using it

| On the bar | |
|---|---|
| Left click | open the panel |
| Right click | connect / disconnect |
| Middle click | refresh now |

| In the panel | |
|---|---|
| `t` | connect / disconnect |
| `1`–`9` | use that exit node |
| `0` | no exit node |
| `c` | copy this machine's NetBird address |
| `r` | refresh |

From scripts and keybindings:

```bash
omarchy-shell io.github.nclark.omabird toggle       # open/close the panel
omarchy-shell io.github.nclark.omabird toggleConnection
omarchy-shell io.github.nclark.omabird up           # also: down
omarchy-shell io.github.nclark.omabird exit Home    # or: exit none
omarchy-shell io.github.nclark.omabird status
```

The bundled script works on its own too:

```bash
./omabird json
./omabird up                 # also: down
./omabird exit Home          # or: exit none
./omabird route office off   # or: on
```

## Settings

On the widget's entry in `~/.config/omarchy/shell.json`:

| Key | Default | Meaning |
|---|---|---|
| `refreshSeconds` | `5` | Poll interval while the panel is closed (2 s while open). |
| `showExitName` | `true` | Show the active exit node's name on the bar. |

## How it works

`Panel.qml` polls `omabird json`, which reads
`netbird status --json` and `netbird networks list`. An exit node is any
network that carries `0.0.0.0/0` or `::/0`.

- NetBird only lists networks while connected, so the script keeps the last
  list in `~/.local/state/omabird/networks.json`. That is how the panel can
  offer exit nodes while down.
- NetBird also only changes the selection while connected. Picking an exit
  node from down therefore connects first, then switches. For about a second
  the previously selected exit node carries the traffic.
- Switching selects the new exit node before deselecting the old one, so
  traffic never falls back to the direct route in between.
- If the daemon needs a login, the panel says so. Run `netbird up` in a
  terminal for the SSO flow.

## Working on it

The shell reloads a plugin whenever a file under its folder changes, so edit
in a separate checkout, not in the installed clone. Check a change without
touching the running bar:

```bash
omarchy plugin validate .
omarchy agent look plugin .
```

Then push, and run `omarchy plugin update io.github.nclark.omabird`.

omabird is not affiliated with NetBird.

## License

[WTFPL](LICENSE).
