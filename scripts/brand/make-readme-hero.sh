#!/usr/bin/env bash
# Renders the README banner (.github/readme/hero-light.png, hero-dark.png) from
# scripts/brand/readme-hero/hero.html, the app icon and three App Store screenshots
# (library, viewer, export; English, iPhone 6.9″) of a `screens` run.
#
#   bash scripts/brand/make-readme-hero.sh build/screens/<run-id>
#
# Needs chromium (headless) and magick (ImageMagick 7). Text font: Adwaita Sans, else Noto Sans.
set -euo pipefail
run="${1:?usage: make-readme-hero.sh build/screens/<run-id>}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
src="$root/scripts/brand/readme-hero"
work="$(mktemp -d)"; trap 'rm -rf "$work" "$src/shots" "$src"/hero-*.html' EXIT
mkdir -p "$src/shots" "$root/.github/readme"
for theme in light dark; do
  for shot in library viewer export; do
    magick "$run/iphone69-en-$theme-$shot.png" -resize 660x "$src/shots/$theme-$shot.png"
  done
  sed "s/THEME/$theme/g" "$src/hero.html" > "$src/hero-$theme.html"
  chromium --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1.5 \
    --window-size=1280,640 --screenshot="$work/$theme.png" "file://$src/hero-$theme.html" 2>/dev/null
  magick "$work/$theme.png" -strip -define png:compression-level=9 "$root/.github/readme/hero-$theme.png"
  echo "readme-hero: .github/readme/hero-$theme.png"
done
