#!/usr/bin/env bash
# Lädt deb, rpm und (wenn vorhanden) Flatpak-Bündel der zwei neuesten Versionen jedes Projekts
# nach OUT und prüft sie gegen die
# SHA256SUMS ihres Releases. Entwürfe, Vorabversionen und Releases ganz ohne Pakete bleiben außen
# vor; fehlt nur ein Teil der Pakete oder stimmt eine Summe nicht, bricht alles ab.
#
#   scripts/fetch-releases.sh OUT        (braucht gh, angemeldet oder mit GH_TOKEN)
set -euo pipefail

out=$1
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for project in strax franko; do
    mapfile -t tags < <(
        gh api --paginate "repos/rellit/$project/releases?per_page=100" \
            --jq '.[] | select((.draft or .prerelease) | not) | .tag_name' |
            grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 2
    )
    for tag in "${tags[@]}"; do
        v=${tag#v}
        files=(
            "${project}_$v-1_amd64.deb" "${project}_$v-1_arm64.deb"
            "$project-$v-1.x86_64.rpm" "$project-$v-1.aarch64.rpm"
        )
        assets=$(gh release view "$tag" -R "rellit/$project" --json assets --jq '.assets[].name')
        if ! grep -qE '\.(deb|rpm)$' <<<"$assets"; then
            echo "$project $tag: keine Pakete, übersprungen"
            continue
        fi
        # Flatpak gibt es nicht für jedes Projekt; wenn, dann für beide Architekturen.
        if grep -q '\.flatpak$' <<<"$assets"; then
            files+=("$project-$v-linux-x86_64.flatpak" "$project-$v-linux-aarch64.flatpak")
        fi
        d="$work/$project-$v"
        mkdir "$d"
        args=(-p SHA256SUMS)
        for f in "${files[@]}"; do args+=(-p "$f"); done
        gh release download "$tag" -R "rellit/$project" -D "$d" "${args[@]}"
        for f in "${files[@]}"; do
            # Genau diese Datei muss da sein und in den Summen stehen.
            line=$(awk -v f="$f" '$2 == f || $2 == "*" f' "$d/SHA256SUMS")
            if [ ! -f "$d/$f" ] || [ "$(grep -c . <<<"$line")" != 1 ]; then
                echo "::error::$project $tag: $f fehlt im Release oder in SHA256SUMS"
                exit 1
            fi
            (cd "$d" && sha256sum --check --strict <<<"$line")
            mv "$d/$f" "$out/"
        done
    done
done

if ! compgen -G "$out/*.deb" >/dev/null; then
    echo "::error::Kein Release enthält Pakete; das veröffentlichte Repository bleibt, wie es ist."
    exit 1
fi
