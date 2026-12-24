#!/usr/bin/env bash
# Baut das signierte apt-, dnf/zypper- und Flatpak-Repository samt Startseite vollständig neu.
#
#   GNUPGHOME=… scripts/build-repo.sh IN OUT
#
#   IN         Ordner mit .deb, .rpm und .flatpak (fetch-releases.sh)
#   OUT        Zielordner, wird ersetzt
#   GNUPGHOME  enthält genau den privaten Signierschlüssel
#
# Der Schlüssel muss zu rellit-packages.asc im Repo passen (Tests: PUBLIC_KEY=Datei).
# Braucht apt-utils, rpm, createrepo-c, gpg; für Flatpak-Bündel flatpak und ostree.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
in=$(realpath "$1")
S=$(realpath -m "$2")
: "${GNUPGHOME:?GNUPGHOME fehlt}"
public_key=${PUBLIC_KEY:-$root/rellit-packages.asc}
max_mb=800 # GitHub Pages erlaubt 1 GB je Site.

fingerprint() { awk -F: '/^fpr/ { print $10; exit }'; }
secret=$(gpg --batch --list-secret-keys --with-colons)
FPR=$(fingerprint <<<"$secret")
created=$(awk -F: '/^sec/ { print $6; exit }' <<<"$secret")
expected=$(gpg --batch --show-keys --with-colons "$public_key" | fingerprint)
if [ -z "$FPR" ] || [ "$FPR" != "$expected" ]; then
    echo "::error::Der Signierschlüssel passt nicht zu $(basename "$public_key") im Repo"
    exit 1
fi

rm -rf "$S"
mkdir -p "$S/deb/pool/main" "$S/deb/dists/stable"
cp "$public_key" "$S/rellit-packages.asc"
cp "$root/site/rellit.sources" "$root/site/rellit.repo" "$S/"

# apt
cp "$in"/*.deb "$S/deb/pool/main/"
(
    cd "$S/deb"
    for a in amd64 arm64; do
        d=dists/stable/main/binary-$a
        mkdir -p "$d/by-hash/SHA256"
        apt-ftparchive --arch "$a" packages pool >"$d/Packages"
        gzip -9kn "$d/Packages"
        # by-hash: apt lädt den Index unter seiner Prüfsumme. So passt er auch dann zum Release,
        # wenn der Zwischenspeicher von Pages unter „Packages“ noch den alten Stand liefert.
        for f in Packages Packages.gz; do
            cp "$d/$f" "$d/by-hash/SHA256/$(sha256sum "$d/$f" | cut -d' ' -f1)"
        done
    done
    o=APT::FTPArchive::Release
    # Außerhalb von dists/ schreiben, sonst nähme apt-ftparchive die halbe Datei mit auf.
    apt-ftparchive -o $o::Origin=rellit -o $o::Label=rellit -o $o::Suite=stable \
        -o $o::Codename=stable -o "$o::Architectures=amd64 arm64" -o $o::Components=main \
        -o $o::Acquire-By-Hash=yes release dists/stable >"$S/Release.tmp"
    mv "$S/Release.tmp" dists/stable/Release
    # by-hash-Dateien selbst gehören nicht in die Liste.
    sed -i '/\/by-hash\//d' dists/stable/Release
    gpg --batch --yes -u "$FPR" --clearsign -o dists/stable/InRelease dists/stable/Release
    gpg --batch --yes -u "$FPR" -abo dists/stable/Release.gpg dists/stable/Release
)

# dnf und zypper
for a in x86_64 aarch64; do
    d="$S/rpm/$a"
    mkdir -p "$d"
    for f in "$in"/*."$a".rpm; do
        cp "$f" "$d/"
        # Feste Signaturzeit: Jeder Lauf baut alles neu, dieselbe Datei muss aber dieselbe
        # Prüfsumme behalten. Sonst passen die Metadaten, die dnf und zypper tagelang
        # zwischenspeichern, nach dem nächsten Lauf nicht mehr zum Paket.
        time=$(rpm -qp --nosignature --qf '%{BUILDTIME}' "$f")
        [ "$time" -ge "$created" ] || time=$created
        # __gpg: Das rpm von Ubuntu ruft sonst gpg2 auf, das es dort nicht immer gibt.
        rpmsign --define "__gpg $(command -v gpg)" --define "_gpg_name $FPR" --define "_gpg_path $GNUPGHOME" \
            --define "_gpg_sign_cmd_extra_args --faked-system-time $time!" \
            --addsign "$d/${f##*/}"
    done
    createrepo_c -q "$d"
    gpg --batch --yes -u "$FPR" --armor --detach-sign "$d/repodata/repomd.xml"
done

# Flatpak: nur die neueste Version. Der Import übernimmt den Commit aus dem Bündel unverändert,
# jeder Lauf ergibt also denselben; neu ist nur die Signatur.
if compgen -G "$in/*.flatpak" >/dev/null; then
    f="$S/flatpak"
    ostree init --repo="$f" --mode=archive-z2
    sign=(--gpg-sign="$FPR" --gpg-homedir="$GNUPGHOME")
    for p in $(cd "$in" && printf '%s\n' *.flatpak | sed 's/-[0-9].*//' | sort -u); do
        for a in x86_64 aarch64; do
            newest=$(printf '%s\n' "$in/$p"-*-linux-"$a".flatpak | sort -V | tail -n 1)
            flatpak build-import-bundle "${sign[@]}" "$f" "$newest"
        done
        cp "$root/site/$p.flatpakref" "$S/"
        # Die Datei bringt den öffentlichen Schlüssel mit, Flatpak fragt deshalb nicht danach.
        echo "GPGKey=$(gpg --batch --yes --dearmor <"$public_key" | base64 -w0)" >>"$S/$p.flatpakref"
    done
    flatpak build-update-repo --title=rellit --default-branch=stable "${sign[@]}" "$f"
    # Nur zum Bauen; veröffentlicht würden sie als leere Ordner.
    rm -rf "$f/tmp" "$f/state"
fi

# Startseite
versions=$(
    cd "$S/deb/pool/main"
    for f in *_amd64.deb; do
        v=${f#*_}
        echo "<li>${f%%_*} ${v%-1_amd64.deb}</li>"
    done | sort -V
)
pretty=$(sed 's/..../& /g; s/ $//' <<<"$FPR")
awk -v fpr="$pretty" -v versions="${versions//$'\n'/ }" \
    '{ gsub(/@FINGERPRINT@/, fpr); gsub(/@VERSIONS@/, versions); print }' \
    "$root/site/index.html" >"$S/index.html"
# Den Abschnitt zu Flatpak nur zeigen, wenn es das Repository gibt.
if [ -d "$S/flatpak" ]; then
    sed -i '/^<!--\/\?flatpak-->$/d' "$S/index.html"
else
    sed -i '/^<!--flatpak-->$/,/^<!--\/flatpak-->$/d' "$S/index.html"
fi

if grep -rqs 'PRIVATE KEY' "$S"; then
    echo "::error::Privater Schlüssel im Ergebnis"
    exit 1
fi
mb=$(du -sm "$S" | cut -f1)
echo "Repository: $mb MB"
if [ "$mb" -gt "$max_mb" ]; then
    echo "::error::$mb MB, erlaubt sind $max_mb. Weniger Versionen vorhalten (fetch-releases.sh)."
    exit 1
fi
