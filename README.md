# Glimmer

A small menu bar app for Mac that switches your Philips Hue lights. The sibling of [Afterglow](https://github.com/KiruKiril/afterglow).

<img src="docs/glimmer.png" width="320" alt="The Glimmer panel with rooms, brightness sliders, scenes and colors">

## Download

**[Download Glimmer.dmg](https://github.com/KiruKiril/glimmer/releases/latest/download/Glimmer.dmg)** (macOS 14 or later)

1. Open the DMG and drag Glimmer into the Applications folder.
2. Open Glimmer. macOS blocks the first launch because the app isn't notarized by Apple. Close the message.
3. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Glimmer.
4. Allow access to the local network, click **Connect** and press the round button on your Hue Bridge.

## How to use it

- **Right-click** the bulb in the menu bar, or press **⌃⌥L** in any app, to switch the lights of the rooms in the panel. In the settings you can pick a single room instead.
- **Click** the bulb to open the panel with a switch and a brightness slider for every room and zone.
- **Click a room's name** for its scenes, colors and individual lights.
- **Settings → Rooms in the panel** picks the rooms you see right away and that the big switch controls. The others stay reachable under "Other rooms".
- Changes made elsewhere, such as in the Hue app or with a wall switch, show up right away.
- Icon hidden behind the notch? Open Glimmer again and the panel appears.

## Privacy

Glimmer only talks to your bridge, over your local network. It never connects to the internet and collects no data.

The access key is stored in `~/Library/Application Support/Glimmer/bridge.json`, readable only by your user account. When connecting, Glimmer remembers the bridge's certificate key and refuses any other device from then on. **Forget Bridge** deletes the file; to revoke the key itself, remove Glimmer in the Hue app.

## Known limits

- One bridge at a time.
- Needs a Hue Bridge (square) or Bridge Pro. The old round bridge and lights paired only via Bluetooth don't work.
- Finding and reaching the bridge is tested with a Bridge Pro; the rest is tested against a simulated bridge.
- Intel Macs and older macOS versions are untested.

## Build it yourself

Requires Xcode 26 or later.

```bash
./build.sh            # builds build/Glimmer.app and build/Glimmer.dmg
./build.sh test       # runs the tests, including against a simulated bridge
./build.sh snapshot   # redraws the picture above
```

`Glimmer.app/Contents/MacOS/Glimmer --check` looks for bridges and prints whether they answer.

Not affiliated with Philips Hue or Signify.
