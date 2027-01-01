# Remote illustrations

These three SVG files are original schematic drawings distributed under the
project's GPL-3.0-only license. Matching transparent PNGs in the parent directory
are the app's thumbnails for the schematic assets (`SiriRemoteA2854Illustration.png`
and `T1RemoteIllustration.png`). They contain no copied manufacturer photographs,
logos, or traced image paths. Buttons use generic symbols or short text labels.

The Siri drawing depicts the third-generation USB-C remote (A2854); it does not
claim that all Siri Remote generations share its layout. Google replacement
units may have different layouts. These drawings are not to scale and do not
establish connection or audio compatibility.

Official visual and button-layout references:

- [Chromecast Voice Remote G9N9N](https://support.google.com/chromecast/answer/10116742?hl=en)
- [Google TV Streamer Voice Remote GY3LE](https://support.google.com/googletv/answer/15323195?hl=en)
- [Siri Remote third-generation USB-C](https://support.apple.com/en-us/111844)
  and [model identification](https://support.apple.com/en-au/103233)

Planned device illustrations are original schematic assets. The G9N9N photo is supplied by the project owner.

`T1RemoteIllustration.svg` provides the editable geometric front layout for `T1-Remote`, paired with original GPL-3.0-only studio renders (`T1RemoteIllustration.png` for the button-mapping canvas and `T1RemoteSetupIllustration.png` combining front and rear QWERTY layouts for device setup).

To regenerate a thumbnail from its editable vector source, from the repo root:

```sh
rsvg-convert Resources/RemoteIllustrations/SiriRemoteA2854Illustration.svg -o Resources/SiriRemoteA2854Illustration.png
rsvg-convert Resources/RemoteIllustrations/T1RemoteIllustration.svg -o Resources/T1RemoteIllustration.png
```

`rsvg-convert` is only an artwork regeneration tool; normal application builds
use the checked-in PNGs and do not require it.

The app and website use the original transparent Xiaomi RC001 / RC003 PNG
(1016 × 2060). Keep its full RGBA color depth to avoid vertical banding in the
metal gradient. The mapping connectors use a 508 × 1030 logical canvas at 2×.
The AppKit drawing script generates only a layout reference.

```sh
cp assets/XiaomiRemoteIllustration.png Resources/XiaomiRemoteIllustration.png
cp assets/XiaomiRemoteIllustration.png pages/assets/devices/xiaomi.png
# Rebuild both comparison PNGs from the current device artwork with librsvg.
scripts/render-remote-comparisons.sh
```

The app uses the supplied real photograph in `Resources/ChromecastG9N9NPhoto.png`, with its background removed and small “Remote Buddy / 遥控搭子” text on the lower body. The website uses the supplied handheld and side-by-side photographs. It has no SVG source. Button connector anchors follow the photograph.

`Resources/GoogleStreamerGY3LEIllustration.png` (`460 × 1380`) is likewise processed from `assets/gy3le.jpg` with a transparent background and centered “Remote Buddy / 遥控搭子” text along the remote body; `GY3LEMappingLayout` button connector anchors follow this processed PNG rather than `GoogleStreamerGY3LEIllustration.svg`.

`Resources/G10SProBTIllustration.png` (`290 × 872`) is processed from `assets/g10s-pro-bt.jpg` with a transparent background and centered “Remote Buddy / 遥控搭子” text on the lower chin; `G10SProBTDescriptor.mappingLayout` anchors follow this processed PNG.
