#!/bin/sh
# sync.sh – holt die Calibre-Bibliothek aus Google Drive, aber nur, wenn der Mac
# seit dem letzten Lauf einen vollständigen Sync abgeschlossen hat.
# Läuft im Container rclone/rclone (siehe compose.yaml).

SRC="${SRC:-gdrive:Calibre}"
DST="${DST:-/data/calibre}"
STAMP=".calibre-sync-stamp"        # vom Mac nach jedem erfolgreichen Sync geschrieben
LAST="${LAST:-/data/.last-sync-stamp}"  # zuletzt übernommene Marke

log() { echo "$(date '+%Y/%m/%d %H:%M:%S') $*"; }

remote=$(rclone cat "$SRC/$STAMP" 2>/dev/null)
last=$(cat "$LAST" 2>/dev/null)

if [ -n "$remote" ] && [ "$remote" = "$last" ]; then
  log "Kein neuer Stand (Mac-Sync vom $remote bereits übernommen) – nichts zu tun."
  exit 0
fi

log "Neuer Stand: ${remote:-unbekannt (keine Marke gefunden)} – starte Sync."
rclone sync "$SRC" "$DST" \
  --exclude ".caltrash/**" \
  --exclude "/$STAMP" \
  --log-level INFO
rc=$?

if [ $rc -eq 0 ] && [ -n "$remote" ]; then
  printf '%s\n' "$remote" > "$LAST"
fi
log "Sync beendet (Code $rc)"
exit $rc
