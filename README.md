<p align="center">
  <img src="docs/app-icon.png" width="128" alt="Party Bar icon">
</p>

<h1 align="center">Party Bar</h1>

<p align="center">Party parrots for your MacBook Pro's Touch Bar.</p>

![Tapping the parrot in the Control Strip opens the party](docs/tap-to-party.gif)

## What it does

- **A white party parrot dances in the Control Strip.** It's styled to match the system's own buttons, so it sits seamlessly next to them.

  ![The white party parrot in the Control Strip](docs/control-strip.gif)

- **Tap it to party.** A parade of party parrots from [cultofthepartyparrot.com](https://cultofthepartyparrot.com) fills the whole Touch Bar:
  - **far left, always:** the Bosnian flag parrot;
  - **far right, always:** the original party parrot;
  - **in between:** a random mix from 280 parrots, weighted toward the original;
  - every parrot is trimmed to fill the bar's full height, and a wave runs down the line.

  ![The full party](docs/party.gif)

- **It reshuffles by itself.** Every 10 seconds by default, or tap the parade to shuffle right away. The ✕ on the right brings your normal Touch Bar back.
- **Hold and drag a parrot.** Hold a parrot in the party for about a third of a second to pick it up, then drag it along the bar. When you let go it springs back as a new random parrot. The Bosnian and original parrots spring back as themselves.
- **It turns off with the Touch Bar.** When the Touch Bar switches itself off, the parrots switch off too, and they dance again when it comes back.
- **It dances in the menu bar too.** It uses the same white party parrot, sized and spaced like the system icons.

  ![The party parrot in the menu bar](docs/menu-bar.png)

- **It's light on resources.** Core Animation plays every frame, so CPU use is 0% with the party closed. While the party is open, preparing each new line-up averages about 2%.

A real Touch Bar screenshot of the party:

![Touch Bar screenshot](docs/touchbar-party.png)

## Requirements

- A MacBook Pro with a Touch Bar.
- macOS 13 or later.
- It's a universal app for Apple silicon and Intel. So far it's only been tested on Intel: a 16" 2019 MacBook Pro (`MacBookPro16,1`) with macOS 26.7.

## Install the release

1. Download the latest `PartyBar-<version>.dmg` from the [Releases](../../releases) page and open it.
2. Drag **PartyBar** onto **Applications**.
3. Open Party Bar. The app isn't notarized by Apple, so the first time macOS says it can't check it for malicious software. To open it anyway:
   - **macOS 15 or later:** open System Settings › Privacy & Security, scroll down and click **Open Anyway** next to Party Bar, then confirm.
   - **macOS 13–14:** right-click (or Control-click) PartyBar in Applications, choose **Open**, then click **Open**.
4. On first launch, Party Bar offers to download the party parrots: about 280 GIFs, around 8 MB, from cultofthepartyparrot.com. You can also do this later with **Download Party Parrots…** in the menu bar.

## Build from source

You'll need Apple's Command Line Tools:

```bash
xcode-select --install
```

1. Get the parrots. This downloads every parrot listed on cultofthepartyparrot.com (HD where available), plus the Bosnian flag parrot. They go into `~/Library/Application Support/PartyBar/Parrots/`, and it only downloads the ones you don't have yet:

   ```bash
   ./fetch-parrots.sh
   ```

2. Build and install. This builds `build/PartyBar.app`, copies it to `~/Applications/PartyBar.app` and launches it:

   ```bash
   ./build.sh --install
   ```

The app icon is made from the original party parrot during the build, so run `fetch-parrots.sh` first. Without it, the build uses a built-in drawn parrot.

To make the release disk image, run:

```bash
./build.sh --dmg
```

This writes `build/PartyBar-<version>.dmg`, with the app and an Applications shortcut to drag it onto. The version comes from `Resources/Info.plist`.

## Settings

Click the parrot in the menu bar:

| Setting | Options |
| --- | --- |
| Party! / Shuffle Parrots / Calm Down | Open, reshuffle or close the party |
| Parrots | 5, 10 or Fill the Bar |
| Speed | Chill, Party or Turbo |
| Original Parrot Chance | 25%, 50% or 75% of the random spots |
| Auto Shuffle | Off, 5 s, 10 s, 30 s or 1 minute |
| Hold & Drag Parrots | Pick up and drag parrots in the party (on by default) |
| Style | Party Parrots (random mix) or the built-in drawn parrot |
| Download Party Parrots… / Get New Party Parrots | Download the parrots from cultofthepartyparrot.com, or only the ones you don't have yet |
| Open My GIFs Folder… / Reload Parrots | Add your own GIFs and pick them up |
| Open at Login | Start Party Bar when you log in |

## Shortcuts

You can trigger the party from Shortcuts, scripts or a launcher:

```bash
open partybar://party
```

```bash
open partybar://shuffle
```

```bash
open partybar://calm
```

## If nothing shows up

Go to System Settings › Keyboard › Touch Bar Settings. Set **Touch Bar shows** to *App Controls* and turn **Show Control Strip** on.

## How it works

Party Bar uses the same private Touch Bar calls as MTMR and Pock:

- `DFRElementSetControlStripPresenceForIdentifier`
- `+[NSTouchBarItem addSystemTrayItem:]`
- `+[NSTouchBar presentSystemModalTouchBar:placement:systemTrayItemIdentifier:]`

They're looked up at runtime, so if a future macOS removes them, the menu says "Touch Bar API unavailable" instead of the app crashing. Because of those private calls, it can't go on the Mac App Store.

A few Touch Bar quirks it works around:

- **Turning off.** When the Touch Bar switches itself off, macOS blanks its own content and stops drawing, but it doesn't blank custom Core Animation content or tell apps. Party Bar reads the Touch Bar's on/off state (`DFRGetStatus()`, a 0.4 µs call) ten times a second, and switches its parrots off the moment the bar goes off.
- **Login.** A Control Strip button added while the Control Strip is still starting shows up but never gets taps. Party Bar waits until the Control Strip has run for 15 seconds, and re-adds its button if the Control Strip restarts.
- **Tappable buttons.** A borderless button with no title or image has nothing in it that accepts a press, so the Control Strip button is bordered but transparent. The parade handles its own touches: a tap shuffles, and holding a parrot drags it.

| File | What's in it |
| --- | --- |
| `Sources/TouchBarPrivate.swift` | Runtime bridge to the private Touch Bar API |
| `Sources/TouchBarController.swift` | Control Strip button, party bar, ✕, auto-shuffle |
| `Sources/ParrotView.swift` | Rows of Core Animation parrots and the parade layout |
| `Sources/GifParrots.swift` | Loads and trims GIFs; builds the random parade |
| `Sources/ParrotDownloader.swift` | Downloads the parrots from inside the app |
| `Sources/ParrotTint.swift` | Makes the white tray parrot |
| `Sources/MenuBarParrotView.swift` | Animated menu bar icon |
| `Sources/StripSegmentButton.swift` | Flat Control Strip-style button |
| `Sources/DemoRenderer.swift` | Draws the GIFs in this README |

### About the GIFs in this README

macOS can only capture the Touch Bar as still images, so the GIFs are drawn by `PartyBar --render-demo` with the app's own frames, layout and timing. The Control Strip GIFs use a real Touch Bar screenshot as their background. The two PNGs are real screenshots.

## Credits

The party parrot GIFs come from [Cult of the Party Parrot](https://cultofthepartyparrot.com) and belong to their creators. They're not included in this repository or the release: the app (or `fetch-parrots.sh`) downloads them from the site.
