<div align="center">
  <img src="assets/icon.svg" width="72" height="72" alt="The Sonus mark: three pixel faders" />
  <h1>Sonus</h1>
  <p>A PipeWire mixer that drops down from the Omarchy bar. Output and input,<br/>
  four channels you drag apps between, and a 10-band EQ that follows each device.</p>
  <p>
    <img alt="Version" src="https://img.shields.io/badge/v1.13.1-7cbbe9?label=version&labelColor=101315" />
    <img alt="Omarchy 4" src="https://img.shields.io/badge/Omarchy-4-7dca9e?labelColor=101315" />
    <img alt="PipeWire" src="https://img.shields.io/badge/PipeWire-filter--chain-74cad5?labelColor=101315" />
    <a href="https://github.com/T3lluz/omarchy-sonus/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/T3lluz/omarchy-sonus/ci.yml?branch=main&label=ci&color=c59ee5&labelColor=101315" /></a>
    <img alt="License" src="https://img.shields.io/badge/license-MIT-e5bb85?labelColor=101315" />
  </p>
  <p><a href="#install"><b>Install</b></a> · <a href="#what-it-does">What it does</a> · <a href="#use">Use</a> · <a href="#settings">Settings</a> · <a href="#remove">Remove</a></p>
  <img src="preview.png" width="720" alt="The Sonus panel: the title room with its spectrum, the output and input rooms, then Game, Chat, Media and Aux in their own colours, each with its volume in block digits over a meter and the apps playing in it" />
</div>

## What it does

Click the bar icon and the mixer opens as a row of rooms. The top row holds the output and the input. Below them sit four channels, Game, Chat, Media and Aux, each a real PipeWire sink with its own volume, mute and EQ, all mixed into whatever output you use.

Every app that plays shows up as a card in its channel. Drag the card to another channel, or click it and pick one. Sonus remembers the route and puts the app back there every time it starts playing, with the panel open or not. Apps that should skip the channels go in the **No channel** strip.

Each output device keeps its own mix. Your AirPods remember one volume and EQ, the laptop speakers another. A device starts from the mix you already had the first time it shows up, and gets its own back every time after that.

Some details:

- Volumes are big block digits over a meter of ten cells. The meter is the fader, so click or drag across it. Right-click mutes.
- The EQ has ten octave bands from 32 Hz to 16 kHz, a preamp, five presets and a bypass. Changes reach the running graph without a gap in the sound.
- Icons are pixel art from [Pixelarticons](https://pixelarticons.com) and act out what they are when something changes. A speaker's waves ripple, headphones tap a beat, a mute's cross draws across. Apps keep their own icons.
- Behind the title runs a spectrum of what's playing, from [cava](https://github.com/karlstav/cava). It runs only while the panel is open and something plays.
- Hovering the bar icon shows a card with every level at a glance. Scrolling on it changes the output volume, and switching outputs shows a toast with the new device's icon.
- The channels run as the user unit `sonus-graph.service`, so a shell restart doesn't drop them.
- Settings checks GitHub for a new version and installs it in one click.
- Everything works from the keyboard.

Sonus started as a [desktop app](https://github.com/T3lluz/Sonus) and shares its settings file, so routes and EQ curves carry over. While the desktop app runs, the panel pauses routing and offers to switch.

## Install

```bash
omarchy plugin add https://github.com/T3lluz/omarchy-sonus.git --enable
```

Sonus needs PipeWire with `pipewire-pulse`, which Omarchy ships, and uses its tools `pw-dump`, `pw-cli`, `wpctl` and `pactl`. The engine is Python 3 with the standard library only.

The spectrum needs `cava` from Arch's extra repository. Install it yourself with `sudo pacman -S cava`, or press **Install** in Settings, which runs `/usr/bin/pkexec /usr/bin/pacman -S cava` and the shell asks for your password. Sonus calls both by their full paths, so nothing on your PATH can stand in for them. If an update from Settings finds cava missing, the "Sonus updated" notification says the prompt is coming and Sonus asks once. Close the prompt and it won't ask again on its own. Without cava the panel works the same, minus the spectrum.

## Use

| Input | Action |
|---|---|
| Click the bar icon | Open the panel |
| Right-click the bar icon | Settings |
| Scroll / middle-click the bar icon | Output volume / mute |
| Click the output or input room | List the devices; click one to use it |
| Click or drag across a meter | Set that volume; right-click mutes |
| Click the speaker beside a meter | Mute |
| Drag an app's card to another room | Move it to that channel, or to **No channel** |
| Click an app's card | Pick its channel |
| Click a channel's room | Its EQ: on or off, and **Edit the curve** |
| `j` / `k`, `h` / `l` | Move, change the volume |
| `enter` | Open the room under the cursor |
| `m`, `e`, `1` to `4` / `0`, `s`, `esc` | Mute, EQ, move to a channel / no channel, settings, back |
| In the EQ: `h` / `l`, `j` / `k`, `0`, `p` | Pick a band, move it, zero it, next preset |

From a terminal or a keybinding:

```bash
omarchy-shell sonus toggle          # open | close | show | hide
omarchy-shell sonus eq chat         # one channel's EQ: game | chat | media | aux
omarchy-shell sonus settings
omarchy-shell sonus update          # install a waiting update, or check for one
omarchy-shell sonus status          # JSON: engine, volumes, apps, output
```

## Settings

Right-click the bar icon, or press `s` in the panel.

| Setting | What it does |
|---|---|
| Virtual channels | Runs Game, Chat, Media and Aux. Off, Sonus is a plain output and input mixer. |
| Visualizer | The spectrum behind the title. Reduced motion turns it off too. |
| Manage EasyEffects | Shows only when EasyEffects is installed. Turns off its "process all output streams" and bypasses its EQ, so it doesn't pull apps out of their channels or EQ the mix twice. This changes EasyEffects' own settings, so it starts off. |
| Colours | **Rooms** gives each room its own colour from your theme's palette: devices blue, Game green, Chat cyan, Media magenta, Aux yellow. **Theme** puts every room in the theme's accent, like Omarchy's own panels. |
| Ctrl+Alt+V opens Sonus | Adds a bind to `~/.config/hypr/bindings.lua` in a marked block, unbinding anything else on those keys first. Off by default. Turning it off takes the block out again. |

## What it changes on your system

- `~/.config/sonusdeck/settings.json` holds the routes, EQ curves, device mixes and these settings.
- The channels run as the transient user unit `sonus-graph.service`, with its config in `~/.config/sonusdeck/graph.conf`.
- `~/.local/state/sonus/` keeps update results, the cava install state and the notification badges.
- `~/.config/hypr/bindings.lua` gets a marked block only while the shortcut switch is on.
- EasyEffects' settings change only while **Manage EasyEffects** is on.
- Root is asked for only to install cava, through the shell's password prompt. Nothing else runs as root.
- Updates from Settings run `omarchy plugin update` as the user unit `sonus-update.service`, then restart the shell so the new panel loads. Any edits in the plugin folder are kept with `git stash`.

## Remove

Stop the channels and take out the shortcut block first, then remove the plugin:

```bash
python3 -I ~/.config/omarchy/plugins/io.github.t3lluz.sonus/bin/sonus-engine --stop-graph
omarchy plugin remove io.github.t3lluz.sonus
```

Your settings stay in `~/.config/sonusdeck/` in case you come back. Delete that folder and `~/.local/state/sonus/` to remove every trace.

## Development

```bash
node tests/eq.test.js
node tests/audio.test.js
node tests/model.test.js
node tests/shortcut.test.js
node tests/motion.test.js
python3 -B -m unittest discover tests
omarchy restart shell    # QML changes need a restart
```

The tests check that the panel's EQ model (`ui/Eq.js`) matches the engine's (`engine/sonus/eq.py`), that every device the engine reports has an icon, and that every pixel icon the panel names exists. `python3 scripts/fetch-pixel-icons.py` rebuilds the icons. [AGENTS.md](AGENTS.md) explains how the pieces fit.

## License

MIT. The panel's text is set in [Monocraft](https://github.com/IdreesInc/Monocraft) by Idrees Hassan, bundled in `assets/fonts` under the SIL Open Font License 1.1 (`assets/fonts/OFL.txt`). Icons from [Pixelarticons](https://pixelarticons.com) (MIT). The channel layout is inspired by SteelSeries Sonar; Sonus is not affiliated with SteelSeries.

One of a set of Omarchy plugins with [Batteries](https://github.com/T3lluz/omarchy-batteries), [ROG Deck](https://github.com/T3lluz/omarchy-rog-deck) and [Server Dashboard](https://github.com/T3lluz/omarchy-server-dashboard).
