# HDR Wallpaper

macOS renders wallpapers in SDR. This renders HDR photo wallpapers in HDR.

Set wallpapers in System Settings as usual. These are shown in HDR:

- Gain-map JPEG or HEIC (iPhone, Lightroom, ISO 21496-1)
- PQ or HLG images (HEIC, AVIF)

## Requirements

- macOS 15+
- HDR display

## Build

```sh
./build.sh --install
```

Turn off in System Settings → General → Login Items & Extensions.

## Limitations

- Mission Control, switching Spaces and the lock screen show the SDR wallpaper, because macOS draws those itself.

## License

MIT
