# Einrichtung und Betrieb

Einmalig, in dieser Reihenfolge. Danach läuft alles von selbst.

## 1. Signierschlüssel (auf dem eigenen Rechner)

```bash
scripts/create-key.sh ~/rellit-packages-schluessel
```

Das legt `private.asc` und `widerruf.rev` in den Ordner und `rellit-packages.asc` (öffentlich) ins Repo. Den Ordner offline sichern, zum Beispiel auf zwei USB-Sticks. Der Schlüssel hat keine Passphrase, weil CI ihn ohne Eingabe braucht: Wer die Datei hat, kann signieren. Geht er verloren, muss jeder Nutzer einen neuen Schlüssel von Hand holen.

Den öffentlichen Schlüssel committen und pushen. `build-repo.sh` bricht ab, wenn das Secret nicht dazu passt.

## 2. Environment und Secret

Unter *Settings → Environments* das Environment `signing` anlegen, *Deployment branches and tags* auf *Selected branches and tags* mit der Regel `main` stellen. Dann nur dort das Secret setzen, nicht als Repository-Secret:

```bash
gh secret set PACKAGES_GPG_KEY --env signing -R rellit/packages < ~/rellit-packages-schluessel/private.asc
```

## 3. Pages

*Settings → Pages*: Source „GitHub Actions“, Custom domain `packages.rellit.de`, *Enforce HTTPS* an.

## 4. Anstoß aus Strax und Franko

Feingranulares Token nur für `rellit/packages` mit *Contents: Read and write*, als Secret `PACKAGES_TOKEN` in beiden Projekten, dazu dort die Variable `PACKAGES_PUBLISH` = `true`. Ablaufdatum notieren: Läuft das Token ab, schlägt nach einem Release der Job „packages“ fehl, und das neue Paket kommt erst mit dem wöchentlichen Lauf.

## Betrieb

- **Von Hand:** *Actions → Publish → Run workflow*. Jeder Lauf baut alles neu, ein fehlgeschlagener ändert nichts am veröffentlichten Stand.
- **Wochenlauf:** GitHub schaltet Zeitpläne in öffentlichen Repos nach 60 Tagen ohne Aktivität ab und schickt vorher eine Mail. Der Anstoß nach Releases läuft trotzdem.
- **Grenzen von GitHub Pages** (gelesen am 24.12.2026): 1 GB je Site, 100 GB Datenverkehr im Monat als Richtwert, 10 Minuten je Veröffentlichung, keine kommerziellen Angebote. `build-repo.sh` bricht ab 800 MB ab. Wird es eng, in `fetch-releases.sh` nur noch eine Version vorhalten. Die Domain bleibt auch bei einem Umzug zu einem anderen Anbieter gleich.
- **Zwischenspeicher:** Pages liefert Dateien bis zu etwa zehn Minuten alt aus. apt ist über `by-hash` geschützt; dnf und zypper können in dieser Zeit einmal eine falsche Signatur von `repomd.xml` melden.
- **Lokal testen:** Schritte aus `publish.yml` mit einem Wegwerf-Schlüssel, `PUBLIC_KEY=<Datei> scripts/build-repo.sh out public`, dann `scripts/test.sh public` (braucht docker).
