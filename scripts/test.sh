#!/usr/bin/env bash
# Prüft ein fertig gebautes Repository in Containern: Installation, Update und Entfernen auf jeder
# Distribution, dazu je ein veränderter Index und ein verändertes Paket, die abgelehnt werden müssen.
# Braucht docker und python3, aber keinen Schlüssel. Alles läuft parallel.
#
#   scripts/test.sh SITE        (mit RUN=Skript statt docker: RUN IMAGE ORDNER BEFEHL VAR=WERT…)
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
site=$(realpath "$1")
port=${PORT:-8765}
work=$(mktemp -d "$(dirname "$site")/test.XXXXXX")
trap 'kill "${server:-}" 2>/dev/null || true; rm -rf "$work"' EXIT

in_docker() {
    local image=$1 dir=$2 command=$3 args=() v
    shift 3
    for v in "$@"; do args+=(-e "$v"); done
    docker run --rm --network host -v "$dir:/work:ro" -w /work "${args[@]}" "$image" bash -c "$command"
}
run=${RUN:-in_docker}

# Veränderte Kopien: harte Links, nur die betroffenen Dateien sind neu.
for name in ok bad-index bad-package; do cp -al "$site" "$work/$name"; done
append() { # Inhalt ändern, ohne den harten Link anzufassen
    local f=$1
    cp "$f" "$f.new"
    printf '%s' "$2" >>"$f.new"
    mv "$f.new" "$f"
}
flip() { # Ein Byte in der Mitte ändern, Größe bleibt: Nur die Prüfsumme verrät es.
    python3 - "$1" <<'PY'
import os, sys
path = sys.argv[1]
data = bytearray(open(path, "rb").read())
data[len(data) // 2] ^= 1
with open(path + ".new", "wb") as f:
    f.write(data)
os.replace(path + ".new", path)
PY
}
i="$work/bad-index/deb/dists/stable"
sed 's/^Label: rellit/Label: Rellit/' "$i/InRelease" >"$i/InRelease.new"
mv "$i/InRelease.new" "$i/InRelease"
rm "$i/Release.gpg"
for f in "$work"/bad-index/rpm/*/repodata/repomd.xml; do append "$f" "<!-- x -->"; done
for f in "$work"/bad-package/deb/pool/main/*.deb "$work"/bad-package/rpm/*/*.rpm; do flip "$f"; done

python3 -m http.server "$port" --bind 127.0.0.1 --directory "$work" >/dev/null 2>&1 &
server=$!
for _ in $(seq 50); do curl -fso /dev/null "http://127.0.0.1:$port/ok/index.html" && break; sleep 0.1; done

# Pakete und Vorversionen aus den Dateinamen.
projects=() old=()
while read -r p; do
    projects+=("$p")
    mapfile -t versions < <(cd "$site/deb/pool/main" && printf '%s\n' "$p"_*_amd64.deb |
        sed "s/^${p}_//; s/-1_amd64\.deb$//" | sort -V)
    [ "${#versions[@]}" -lt 2 ] || old+=("$p=${versions[0]}")
done < <(cd "$site/deb/pool/main" && printf '%s\n' *_amd64.deb | cut -d_ -f1 | sort -u)

jobs=()
start() { # Image Erwartung
    local log="$work/${1//[:\/]/-}.$2.log"
    "$run" "$1" "$root/scripts" "bash /work/test-install.sh" "BASE=http://127.0.0.1:$port/$2" \
        "EXPECT=$2" "PROJECTS=${projects[*]}" "OLD=${old[*]:-}" \
        "RUN_VERSION=${RUN_VERSION:-1}" >"$log" 2>&1 &
    jobs+=("$!|$1 $2|$log")
}
for image in debian:12 ubuntu:22.04 ubuntu:24.04 fedora:latest opensuse/tumbleweed; do start "$image" ok; done
for image in debian:12 fedora:latest opensuse/tumbleweed; do
    start "$image" bad-index
    start "$image" bad-package
done

failed=0
for job in "${jobs[@]}"; do
    IFS='|' read -r pid name log <<<"$job"
    if wait "$pid"; then result=ok; else result=FEHLER failed=1; fi
    echo "== $name: $result"
    if [ "$result" = ok ]; then tail -n 6 "$log"; else cat "$log"; fi
done
exit "$failed"
