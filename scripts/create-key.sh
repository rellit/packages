#!/usr/bin/env bash
# Einmalig auf dem eigenen Rechner, nie in CI: erzeugt den Signierschlüssel für dieses Repository
# (RSA 4096, ohne Ablaufdatum, ohne Passphrase, weil CI ihn ohne Eingabe braucht).
#
#   scripts/create-key.sh ~/rellit-packages-schluessel
#
# Danach liegen im Ordner private.asc und widerruf.rev: offline sichern. Der öffentliche Schlüssel
# landet als rellit-packages.asc im Repo.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(realpath -m "${1:?Zielordner fehlt}")
case $dir/ in
    "$root"/*) echo "Der Ordner darf nicht im Repo liegen." >&2; exit 1 ;;
esac
if [ -e "$dir" ] || [ -e "$root/rellit-packages.asc" ]; then
    echo "$dir oder rellit-packages.asc gibt es schon; nichts geändert." >&2
    exit 1
fi
umask 077
mkdir -p "$dir"
home=$(mktemp -d)
trap 'GNUPGHOME=$home gpgconf --kill all; rm -rf "$home"' EXIT
export GNUPGHOME=$home
gpg --batch --quiet --passphrase '' --quick-generate-key \
    'rellit packages <info@rellit.de>' rsa4096 sign never
fpr=$(gpg --batch --list-keys --with-colons | awk -F: '/^fpr/ { print $10; exit }')
gpg --batch --armor --export-secret-keys "$fpr" >"$dir/private.asc"
cp "$home/openpgp-revocs.d/$fpr.rev" "$dir/widerruf.rev"
(umask 022; gpg --batch --armor --export "$fpr" >"$root/rellit-packages.asc")
echo "Fingerabdruck: $(sed 's/..../& /g; s/ $//' <<<"$fpr")"
echo "Privat (offline sichern): $dir"
echo "Öffentlich (ins Git):     $root/rellit-packages.asc"
