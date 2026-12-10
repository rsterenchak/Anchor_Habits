# App icon sources

The three SVGs here are the sources of the app icon in
`Anchor/Anchor/Assets.xcassets/AppIcon.appiconset/`. Each is the anchor mark the
Stats heading draws (`AnchorMark` in `StatsView.swift`), scaled to a 1024 square.

- `AppIcon.svg`: the default icon, a graphite anchor on green. No transparency.
- `AppIcon-dark.svg`: the dark icon, a green anchor on a transparent background. iOS draws the dark background itself.
- `AppIcon-tinted.svg`: the tinted icon, a white anchor on black. iOS applies the tint.

To change the icon, edit the SVGs, render each to a 1024 by 1024 PNG with the same
name, and replace the PNGs in the icon set. The default and tinted PNGs must have
no alpha channel.
