<img src="Calibre-Sync.png" alt="Calibre-Sync-Icon" width="128" align="right">

# Calibre-Sync

Ein kleines macOS-Programm, das [Calibre](https://calibre-ebook.com) startet und die Calibre-Bibliothek nach dem Beenden per [rclone](https://rclone.org) nach Google Drive (oder jedes andere rclone-Ziel) spiegelt.

Die Idee: Der Mac ist der **einzige Ort, an dem die Bibliothek verändert wird**. Synchronisiert wird nur, wenn Calibre geschlossen ist, damit `metadata.db` nie in einem halbfertigen Zustand hochgeladen wird. Andere Rechner (z. B. ein Linux-Server) holen sich die Kopie nur lesend aus dem Drive.

```
Mac (Calibre) ──rclone sync──▶ Google Drive ──rclone sync──▶ Server (nur lesen)
```

## Ablauf

1. Prüft, ob die Bibliothek erreichbar ist (externes Laufwerk angeschlossen?) und ob das Programm sie lesen darf.
2. Startet Calibre mit dieser Bibliothek und wartet, bis Calibre beendet wird.
3. Fragt per Dialog, ob synchronisiert werden soll.
4. Startet `rclone sync` im Hintergrund und zeigt ein Fortschrittsfenster mit Laufzeit und dem aktuellen Stand aus dem Log. Der Sync lässt sich dort stoppen.
5. Meldet Erfolg oder Fehler (mit den letzten Logzeilen).

E-Books lassen sich auch direkt übergeben: per **„Öffnen mit → Calibre-Sync“** oder durch Ziehen auf das Programmsymbol. Die Dateien werden dann beim Start an Calibre zum Hinzufügen weitergereicht. Unterstützt werden EPUB, PDF, MOBI, AZW/AZW3, FB2, CBZ/CBR, DjVu u. a. (Liste in `build.sh`).

Schutzmechanismen beim Sync:

- Gelöschte oder überschriebene Dateien landen nicht im Nichts, sondern in einem Archivordner mit Zeitstempel (`ARCHIV`).
- Sollen mehr als `MAX_DELETE` Dateien gelöscht werden, bricht rclone ab.
- Calibres Papierkorb (`.caltrash`) wird nicht synchronisiert.

## Voraussetzungen

- macOS
- [Calibre](https://calibre-ebook.com/download_osx)
- [rclone](https://rclone.org/install/), z. B. `brew install rclone`, mit einem eingerichteten Remote (siehe unten)

Zum Bauen sind **keine Entwicklerwerkzeuge** nötig: `build.sh` verwendet nur Bordmittel von macOS (`osacompile`, `codesign`, `ditto`, `PlistBuddy`). Xcode oder die Command Line Tools werden nicht gebraucht.

## Installation

### Aus dem Quelltext bauen (empfohlen)

```sh
git clone https://github.com/Skeeve/MacCalibreSync.git
cd MacCalibreSync
./build.sh install
```

Gibt es im Schlüsselbund ein gültiges Zertifikat `Calibre-Sync Signing`, wird es automatisch zum Signieren benutzt. Andernfalls wird ad-hoc signiert. Das funktioniert, aber macOS vergisst dann nach jedem neuen Build die Datenschutz-Freigaben (siehe [Signieren](#signieren-mit-eigenem-zertifikat)).

`build.sh` kennt folgende Befehle:

| Befehl               | Wirkung                                                   |
|----------------------|-----------------------------------------------------------|
| `./build.sh`         | baut `build/Calibre-Sync.app`                             |
| `./build.sh install` | baut und installiert nach `INSTALL_DIR` (Standard: `/Applications`) |
| `./build.sh zip`     | baut und packt `build/Calibre-Sync.zip`                   |
| `./build.sh clean`   | löscht `build/`                                           |

### Fertiges Programm von GitHub

Bei jedem Tag `v*` baut ein GitHub-Workflow das Programm und hängt es als ZIP an das Release. Diese Version ist nicht von Apple notarisiert und – sofern kein [Zertifikat in GitHub hinterlegt](#zertifikat-in-github-hinterlegen) ist – nur ad-hoc signiert. macOS blockiert sie deshalb beim ersten Start. Abhilfe:

- Systemeinstellungen → Datenschutz & Sicherheit → „Trotzdem öffnen“, oder
- `xattr -dr com.apple.quarantine /Applications/Calibre-Sync.app`

### Neues Release erstellen

```sh
git tag -a v1.0.0 -m "Calibre-Sync 1.0.0"
git push origin v1.0.0
```

Die Versionsnummer der App übernimmt `build.sh` aus dem letzten Tag `v*`.

### Lokale Build-Einstellungen

Rechnerspezifische Einstellungen kommen in eine Datei `build.local` neben `build.sh`. Sie wird von `build.sh` eingelesen und ist per `.gitignore` vom Repo ausgeschlossen:

```sh
# build.local
SIGN_ID="Mein Zertifikat"        # Codesignatur-Zertifikat (Standard: "Calibre-Sync Signing", falls gültig vorhanden, sonst "-" = ad-hoc)
INSTALL_DIR="$HOME/Applications" # Ziel für ./build.sh install (Standard: /Applications)
```

## Signieren mit eigenem Zertifikat

macOS merkt sich Freigaben wie „Zugriff auf Wechselmedien“ anhand der Signatur eines Programms. Bei ad-hoc-Signatur ändert sich diese mit jedem Build, und die Freigabe muss neu erteilt werden – oft erscheint die Abfrage dann gar nicht mehr. Mit einem eigenen, selbst signierten Zertifikat bleibt die Identität über alle Builds gleich.

Einmalig **auf jedem Mac, auf dem gebaut wird**:

1. Schlüsselbundverwaltung → Menü „Schlüsselbundverwaltung“ → Zertifikatsassistent → „Zertifikat erstellen …“
2. Name: `Calibre-Sync Signing`, Identitätstyp: **Selbst signiertes Stammzertifikat**, Zertifikattyp: **Codesignatur**. „Standardwerte überschreiben“ ankreuzen und als Gültigkeit z. B. `3650` Tage eintragen (Standard ist nur ein Jahr), alles Weitere unverändert übernehmen.
3. Das neue Zertifikat doppelklicken → „Vertrauen“ → bei „Codesignierung“: **Immer vertrauen**
4. Prüfen: `security find-identity -v -p codesigning` muss `"Calibre-Sync Signing"` als gültig auflisten.

`build.sh` findet das Zertifikat dann von selbst. Nur bei einem anderen Namen muss `SIGN_ID="…"` in `build.local` eingetragen werden; `SIGN_ID="-"` erzwingt ad-hoc.

Beim ersten Build fragt macOS evtl., ob `codesign` den Schlüssel verwenden darf → „Immer erlauben“.

> **Wichtig:** Das Programm auf dem Mac bauen, auf dem es auch laufen soll, oder als ZIP übertragen (`./build.sh zip`, dann mit `ditto -x -k` auspacken). Kopieren mit `scp -r` über eine bestehende Installation beschädigt die Signatur – macOS verweigert dann still alle Freigaben.

Läuft das Zertifikat ab, funktionieren bereits signierte Programme weiter. Für neue Builds braucht es dann ein neues Zertifikat, und die Freigaben müssen einmal neu erteilt werden. Ein altes Zertifikat gleichen Namens vorher löschen, sonst ist der Name für `codesign` mehrdeutig.

### Zertifikat in GitHub hinterlegen

Damit auch die Releases mit diesem Zertifikat signiert werden, braucht der Workflow es als Secret. Ohne Secrets signiert er ad-hoc.

1. Schlüsselbundverwaltung → „Meine Zertifikate“ → Rechtsklick auf `Calibre-Sync Signing` → „exportieren …“ → Format **Personal Information Exchange (.p12)**, als `signing.p12` **außerhalb des Repos** speichern und ein starkes Passwort vergeben.
2. Die Datei base64-kodiert in die Zwischenablage kopieren:

   ```sh
   base64 -i signing.p12 | pbcopy
   ```

3. Auf GitHub im Repo: Settings → Secrets and variables → Actions → Reiter **Secrets** (nicht „Variables“) → „New repository secret“:

   | Name                | Wert                              |
   |---------------------|-----------------------------------|
   | `SIGN_P12_BASE64`   | Inhalt der Zwischenablage         |
   | `SIGN_P12_PASSWORD` | das beim Export vergebene Passwort |

4. `signing.p12` löschen oder sicher verwahren, z. B. im Passwortmanager.
5. Testen: Actions → „Build Calibre-Sync“ → „Run workflow“. Im Schritt „Bauen und packen“ muss `signiert mit: Calibre-Sync Signing` stehen.

Wer Schreibrechte im Repo hat, kann die Secrets über einen Workflow auslesen und damit Programme unter dieser Identität signieren.

## Einrichtung

### rclone

```sh
rclone config
```

Neues Remote anlegen, z. B. Name `gdrive`, Typ „Google Drive“. Für bessere Geschwindigkeit empfiehlt die rclone-Doku eine [eigene Google-Client-ID](https://rclone.org/drive/#making-your-own-client-id).

### Konfigurationsdatei

Beim ersten Start legt Calibre-Sync die Datei

```
~/Library/Application Support/Calibre-Sync/config.txt
```

mit Standardwerten an und bietet an, sie zu öffnen. Danach das Programm erneut starten.

```ini
# Pfad zur Calibre-Bibliothek (Ordner mit metadata.db)
LIB = /Volumes/MeinLaufwerk/Calibre Library

# rclone-Ziel für die Bibliothek
REMOTE = gdrive:Calibre

# Hierhin verschiebt rclone gelöschte/überschriebene Dateien (ein Unterordner pro Lauf)
ARCHIV = gdrive:Calibre-Archiv

# Notbremse: Sollen mehr Dateien gelöscht werden, bricht der Sync ab
MAX_DELETE = 100

# Logdatei
LOG = ~/Library/Logs/calibre-sync.log
```

`~/` steht für den Home-Ordner, Zeilen mit `#` sind Kommentare. Unbekannte Schlüssel oder ungültige Werte werden beim Start gemeldet.

### Datenschutz-Freigabe

Liegt die Bibliothek auf einem externen Laufwerk, fragt macOS beim ersten Zugriff, ob Calibre-Sync auf Wechselmedien zugreifen darf. Fehlt die Freigabe, meldet sich das Programm mit einem Dialog und kann die passenden Systemeinstellungen öffnen.

Kommt keine Abfrage, die Freigabe zurücksetzen und das Programm neu starten:

```sh
tccutil reset SystemPolicyRemovableVolumes de.skeeve.calibre-sync
```

### Im Dock

Calibre-Sync statt Calibre in den Dock legen. Wird Calibre direkt gestartet, findet nach dem Beenden kein Sync statt.

## Log

```sh
tail -f ~/Library/Logs/calibre-sync.log
```

Jeder Lauf ist mit `=== Sync gestartet ===` und `=== Sync beendet (Code …) ===` bzw. `=== Sync abgebrochen ===` markiert; dazwischen schreibt rclone alle 10 Sekunden eine Statuszeile.

Ob Mac und Drive übereinstimmen, lässt sich jederzeit prüfen, ohne etwas zu übertragen:

```sh
rclone check "/Pfad/zur/Calibre Library" gdrive:Calibre --exclude ".caltrash/**"
```

## Gegenstück auf einem Linux-Server

Im Ordner [`server/`](server/) liegt alles, um die Bibliothek auf einem Linux-Server per Cron aus dem Drive zu holen – mit dem offiziellen rclone-Container, der nur für die Dauer des Syncs läuft.

### Erledigt-Marke

Nach jedem **erfolgreich abgeschlossenen** Sync schreibt Calibre-Sync die Datei `.calibre-sync-stamp` mit einem Zeitstempel ins Drive. `server/sync.sh` vergleicht sie mit der zuletzt übernommenen Marke und synchronisiert nur, wenn sich etwas getan hat. Das Prüfen dauert Sekunden statt Minuten.

Die Marke ist zuverlässiger als ein Vergleich von `metadata.db`: Bricht ein Mac-Sync ab, kann die neue Datenbank schon oben sein, während noch Bücher fehlen. Die Marke entsteht dagegen erst, wenn wirklich alles übertragen ist. Gibt es (noch) keine Marke, synchronisiert der Server jedes Mal.

### Einrichtung

```sh
sudo mkdir -p /opt/calibre-sync/rclone
sudo cp server/compose.yaml server/sync.sh /opt/calibre-sync/
# rclone.conf vom Mac (~/.config/rclone/rclone.conf) nach /opt/calibre-sync/rclone/ kopieren
```

In `compose.yaml` bei `user:` die UID:GID des Benutzers eintragen, dem die Bibliothek auf dem Server gehören soll (`id <benutzer>`). Ohne diese Zeile liefe der Container als root, und alle Dateien gehörten root. Zielordner und rclone-Konfiguration müssen diesem Benutzer gehören – rclone schreibt beim Erneuern des Google-Tokens in die `rclone.conf`:

```sh
sudo chown -R 1000:1000 /srv/calibre /opt/calibre-sync/rclone
```

Die Bibliothek landet in `/srv/calibre/calibre`, die zuletzt übernommene Marke in `/srv/calibre/.last-sync-stamp`. Ein erster Test:

```sh
cd /opt/calibre-sync && docker compose run --rm calibre-sync
```

### Cron

Eintrag z. B. per `crontab -e` als root oder als der Benutzer von oben, sofern er in der Gruppe `docker` ist (dann das Log an einen Ort legen, an dem er schreiben darf). Auf Alpine vorher `rc-update add crond && rc-service crond start`.

```cron
# Calibre-Bibliothek stündlich prüfen, nur bei neuem Stand synchronisieren
7 * * * *  cd /opt/calibre-sync && flock -n /tmp/calibre-sync.lock docker compose run --rm calibre-sync >> /var/log/calibre-sync.log 2>&1
```

Weil ein Lauf ohne neuen Stand nur Sekunden dauert, kann der Server ruhig oft nachsehen. `flock -n` verhindert, dass sich zwei Läufe überschneiden, falls ein Sync länger dauert.

Die Bibliothek auf dem Server nur lesen (z. B. mit calibre-web, Volume read-only), nie dort verändern.

## Bekannte Einschränkungen

- Während Calibre läuft, wartet das Programm darauf und kann keine weiteren Dateien entgegennehmen. Weitere Bücher dann direkt auf Calibre ziehen.
- Läuft Calibre bereits (ohne Calibre-Sync gestartet), werden übergebene Dateien nur an Calibre weitergereicht; ein Sync findet aus diesem Aufruf nicht statt.
- Solange rclone noch keine Restzeit (ETA) größer 0 gemeldet hat, läuft der Fortschrittsbalken ohne Prozentwert hin und her. Danach zeigt er den Anteil der bisherigen Laufzeit an der voraussichtlichen Gesamtdauer (Laufzeit + ETA). Korrigiert rclone die ETA nach oben, springt er entsprechend zurück. Ist kaum etwas zu übertragen, kann er den ganzen Sync über im Lauf-Modus bleiben.

## Projektstruktur

```
Calibre-Sync.applescript    Quelltext des Programms
Calibre-Sync.icns / .png    Icon
build.sh                    Build-Skript (lokal und in GitHub Actions)
.github/workflows/build.yml Build + Release bei Tags v*
server/compose.yaml         rclone-Container für den Linux-Server
server/sync.sh              Server-Sync, nur bei neuer Erledigt-Marke
```
