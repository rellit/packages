#!/usr/bin/env bash
# Prüft das Flatpak-Repository einer fertig gebauten Site: Installation über die .flatpakref, Start
# mit --version und Entfernen; ein veränderter Index und veränderte Inhalte müssen scheitern.
# Installiert nur in einen Wegwerf-Ordner. Braucht flatpak, python3 und Netz: Ohne NO_DEPS=1 lädt
# Flatpak die Laufzeit von Flathub (rund 300 MB).
#
#   scripts/test-flatpak.sh SITE
set -euo pipefail

site=$(realpath "$1")
port=${PORT:-8766}
if [ ! -d "$site/flatpak" ]; then
    echo "Kein Flatpak in $site, nichts zu prüfen"
    exit 0
fi
work=$(mktemp -d)
trap 'kill "${server:-}" 2>/dev/null || true; rm -rf "$work"' EXIT
www="$work/www"
export FLATPAK_USER_DIR="$work/flatpak" HOME="$work/home"
mkdir -p "$HOME" "$FLATPAK_USER_DIR"
options=(--user -y --noninteractive)
[ -z "${NO_DEPS:-}" ] || options+=(--no-deps)

flip() { # Ein Byte in der Mitte ändern.
    python3 - "$@" <<'PY'
import sys
for path in sys.argv[1:]:
    data = bytearray(open(path, "rb").read())
    data[len(data) // 2] ^= 1
    open(path, "wb").write(data)
PY
}
fresh() {
    rm -rf "$www"
    cp -r "$site" "$www"
    sed -i "s|^Url=.*|Url=http://127.0.0.1:$port/flatpak/|" "$www"/*.flatpakref
}
rejected() { # Name; danach darf nichts installiert sein.
    if flatpak install "${options[@]}" "$ref" >"$work/log" 2>&1; then
        echo "::error::$1 wurde angenommen"
        exit 1
    fi
    tail -n 1 "$work/log"
    ! flatpak info --user "$id" >/dev/null 2>&1
    echo "== flatpak $1: abgelehnt"
}

mkdir "$www"
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$www" >/dev/null 2>&1 &
server=$!
[ -n "${NO_DEPS:-}" ] ||
    flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo

for file in "$site"/*.flatpakref; do
    id=$(sed -n 's/^Name=//p' "$file")
    ref="$www/${file##*/}"

    fresh
    flip "$www/flatpak/summary" "$www/flatpak/summary.idx"
    rejected bad-index
    fresh
    mapfile -t objects < <(find "$www/flatpak/objects" -name '*.filez')
    flip "${objects[@]}"
    rejected bad-package

    fresh
    flatpak install "${options[@]}" "$ref"
    version=$(flatpak run --user "$id" --version)
    flatpak uninstall --user -y --noninteractive "$id"
    echo "== flatpak $id: ok ($version)"
done
