#!/usr/bin/env bash
# Läuft im Container (siehe test.sh): richtet das Repository wie in der Anleitung ein, installiert
# alle Pakete, aktualisiert von der Vorversion und entfernt sie wieder.
#
#   BASE    Adresse des Repositorys
#   EXPECT  ok | bad-index | bad-package: verändertes Repository, muss abgelehnt werden
#   PROJECTS, OLD (Liste projekt=version der Vorversionen), RUN_VERSION=0 ohne --version
set -euo pipefail
: "${BASE:?}" "${EXPECT:=ok}" "${PROJECTS:?}" "${OLD:=}" "${RUN_VERSION:=1}"
log=$(mktemp)
address() { sed "s|https://packages.rellit.de|$BASE|g"; }

if command -v apt-get >/dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends curl ca-certificates >/dev/null
    install -d -m 0755 /etc/apt/keyrings
    curl -fsSLo /etc/apt/keyrings/rellit-packages.asc "$BASE/rellit-packages.asc"
    curl -fsSL "$BASE/rellit.sources" | address >/etc/apt/sources.list.d/rellit.sources
    refresh() { apt-get update; }
    add() { apt-get install -y --no-install-recommends "$@"; }
    versioned() { echo "$1=$2-1"; }
    upgrade() { apt-get install -y --no-install-recommends --only-upgrade "$@"; }
    remove() { apt-get purge -y "$@"; }
    current() { dpkg-query -W -f '${Version}' "$1"; }
    rejected='BADSIG|invalid|not signed|Hash Sum mismatch|unexpected size'
elif command -v dnf >/dev/null; then
    curl -fsSL "$BASE/rellit.repo" | address >/etc/yum.repos.d/rellit.repo
    refresh() { dnf -y makecache --repo rellit; }
    add() { dnf -y install --setopt=install_weak_deps=False "$@"; }
    versioned() { echo "$1-$2-1"; }
    upgrade() { dnf -y upgrade "$@"; }
    remove() { dnf -y remove "$@"; }
    current() { rpm -q --qf '%{VERSION}-%{RELEASE}' "$1"; }
    rejected='[Bb]ad PGP signature|[Cc]hecksum (does|doesn|mism)|checksum does'
else
    command -v curl >/dev/null || zypper -q -n install curl >/dev/null
    # Wie `zypper addrepo <Adresse>/rellit.repo`, nur mit der Testadresse.
    curl -fsSL "$BASE/rellit.repo" | address >/tmp/rellit.repo
    zypper -n addrepo /tmp/rellit.repo
    zyp() { zypper -n --gpg-auto-import-keys "$@"; }
    refresh() { zyp refresh rellit; }
    add() { zyp install --no-recommends --oldpackage "$@"; }
    versioned() { echo "$1=$2-1"; }
    upgrade() { zyp update --no-recommends "$@"; }
    remove() { zyp remove "$@"; }
    current() { rpm -q --qf '%{VERSION}-%{RELEASE}' "$1"; }
    rejected='Signature verification failed|Digest verification failed|[Ww]rong digest|checksum'
fi

read -ra projects <<<"$PROJECTS"
if [ "$EXPECT" != ok ]; then
    (refresh && add "${projects[0]}") >"$log" 2>&1 </dev/null || true
    if [ -e "/usr/bin/${projects[0]}" ]; then
        cat "$log"
        echo "FEHLER: verändertes Repository ($EXPECT) wurde angenommen"
        exit 1
    fi
    # Abgelehnt, und zwar wegen Signatur oder Prüfsumme, nicht aus anderem Grund.
    grep -Em3 "$rejected" "$log" || { cat "$log"; exit 1; }
    echo "OK: abgelehnt ($EXPECT)"
    exit 0
fi

run() { "$@" >"$log" 2>&1 </dev/null || { cat "$log"; echo "FEHLER: $*"; exit 1; }; }
run refresh
for p in "${projects[@]}"; do
    for old in $OLD; do
        if [ "${old%%=*}" = "$p" ]; then
            run add "$(versioned "$p" "${old#*=}")"
            [ "$(current "$p")" = "${old#*=}-1" ]
            run upgrade "$p"
            [ "$(current "$p")" != "${old#*=}-1" ]
            echo "$p: Update von ${old#*=} auf $(current "$p")"
        fi
    done
    run add "$p"
    if ldd "/usr/bin/$p" | grep 'not found'; then exit 1; fi
    if [ "$RUN_VERSION" = 1 ]; then "/usr/bin/$p" --version; fi
    grep -qE '^(deb|rpm)$' "/usr/share/$p/package-format"
    test -f "/usr/share/applications/$p.desktop"
    echo "$p $(current "$p") installiert"
    run remove "$p"
    test ! -e "/usr/bin/$p"
done
echo OK
