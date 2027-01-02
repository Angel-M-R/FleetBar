#!/bin/bash
# Renders the launcher icons from the Mac app's icon. Needs rsvg-convert and ImageMagick 7.
set -euo pipefail
cd "$(dirname "$0")/.."
source=../mac/Resources/Icon.svg
res=android/app/src/main/res
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
render() { rsvg-convert -w "$2" -h "$2" "$1" -o "$3"; }
glyph='/<path\|<circle/p'

# iOS masks the corners itself and rejects transparency.
{
    sed -n '/<svg/,/<\/defs>/p' "$source"
    echo '<rect width="1024" height="1024" fill="url(#depth)"/>'
    sed -n "$glyph" "$source"
    echo '</svg>'
} > "$stage/ios.svg"
for file in ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png; do
    name=$(basename "$file" .png)
    points=${name#Icon-App-}; points=${points%%x*}; scale=${name##*@}; scale=${scale%x}
    size=$(awk "BEGIN { print $points * $scale }")
    render "$stage/ios.svg" "$size" "$stage/icon.png"
    magick "$stage/icon.png" -alpha off -strip "$file"
done

# Android crops the outer third of an adaptive icon.
{
    echo '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><g transform="translate(31 54) scale(0.92)">'
    sed -n "$glyph" "$source" | grep -v 'M238'
    echo '</g></svg>'
} > "$stage/foreground.svg"
for density in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
    folder=$res/mipmap-${density%:*}; size=${density#*:}
    render "$source" "$size" "$folder/ic_launcher.png"
    render "$stage/foreground.svg" $((size * 9 / 4)) "$folder/ic_launcher_foreground.png"
done
