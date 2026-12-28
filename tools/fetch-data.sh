#!/usr/bin/env bash
# Downloads the raw map/flag sources into data/raw/ (gitignored). The app
# never reads these directly: tools/build-data.sh turns them into the small
# bundled files under apple/MiMundo/Resources/ (which ARE committed).
#
# Sources (all free to use):
#   Natural Earth admin-0 countries, 1:110m and 1:50m — public domain
#     https://www.naturalearthdata.com  (GeoJSON mirror: nvkelso/natural-earth-vector)
#   flag-icons SVG flags — MIT  https://github.com/lipis/flag-icons
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RAW="$ROOT/data/raw"
NE_BASE="https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson"
FLAG_ICONS_VERSION="7.10.0"

mkdir -p "$RAW/naturalearth" "$RAW/flag-icons"

# Retries cover a passing server error (503 and the like). The checksums below
# are the real guard: macOS's curl 8.14 exits 0 on a 404 when --retry is set.
RETRY=(--retry 5 --retry-delay 5)

for layer in ne_110m_admin_0_countries ne_50m_admin_0_countries \
    ne_50m_rivers_lake_centerlines ne_50m_lakes \
    ne_50m_geography_regions_polys ne_50m_geography_regions_elevation_points; do
  echo "==> $layer"
  curl -fsSL "${RETRY[@]}" "$NE_BASE/$layer.geojson" -o "$RAW/naturalearth/$layer.geojson"
done

echo "==> flag-icons $FLAG_ICONS_VERSION"
curl -fsSL "${RETRY[@]}" "https://registry.npmjs.org/flag-icons/-/flag-icons-$FLAG_ICONS_VERSION.tgz" \
  -o "$RAW/flag-icons/flag-icons.tgz"

echo "==> Verifying checksums (tools/data.sha256)"
# Pinned versions can still be re-tagged or re-published; fail on any change,
# before unpacking anything. After deliberately bumping a version:
#   (cd data/raw && shasum -a 256 <files> > ../../tools/data.sha256)
(cd "$RAW" && shasum -a 256 -c "$ROOT/tools/data.sha256")

rm -rf "$RAW/flag-icons/package"
tar -xzf "$RAW/flag-icons/flag-icons.tgz" -C "$RAW/flag-icons" package/flags/4x3 package/LICENSE

echo "==> Done. Raw data in data/raw/"
ls -la "$RAW/naturalearth" "$RAW/flag-icons/package/flags/4x3" | head -8
