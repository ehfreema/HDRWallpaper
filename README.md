# HDR Wallpaper

HDR photo wallpapers for macOS.

macOS draws every wallpaper in SDR, so HDR photos look flat on the desktop. HDR Wallpaper fixes that and stays out of the way otherwise.

## How it works

- **Keep using the native wallpaper settings.** The app reads the wallpaper macOS has set. When it's an HDR still photo, the app draws that photo in true HDR (EDR), just above the system wallpaper and below your desktop icons and widgets. When it's anything else, the app stays hidden.
- **Same fill modes.** Fill, Fit, Stretch, Center and the fill color all come from macOS, so the HDR version lines up exactly with the native one.
- **Optional picker.** The menu bar item opens a picker laid out like the System Settings Wallpaper pane. It sets wallpapers through the public macOS API, so both stay in sync.

Supported photos: gain-map JPEG and HEIC (Apple or ISO 21496-1, the format iPhone and Lightroom export) and PQ/HLG images. Dynamic and aerial wallpapers are left to macOS.

## Requirements

- macOS 15 or later
- A display that can show HDR (EDR), such as a MacBook Pro XDR display, a Pro Display XDR or an HDR external monitor

## Build

Requires Xcode (`actool` compiles the Icon Composer icon).

```sh
./build.sh            # → build/HDR Wallpaper.app
./build.sh --install  # also copies to /Applications and launches it
```

The app turns on Open at Login the first time it runs. You can turn it off from the menu bar item.

## Limitations

- Mission Control, switching Spaces and the lock screen show the SDR wallpaper, because macOS draws those itself.
- macOS has no public "wallpaper changed" notification, so the app checks once a second.
- Builds are ad-hoc signed. If you download a build instead of building it yourself, right-click → Open the first time.

## Uninstall

Quit from the menu bar, then delete `/Applications/HDR Wallpaper.app`.

## License

MIT
