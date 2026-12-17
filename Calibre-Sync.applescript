-- Calibre-Sync: Calibre starten, danach Bibliothek nach Google Drive spiegeln
--
-- Im Skripteditor öffnen und über Ablage → Exportieren … mit
-- Dateiformat „Programm“ sichern. Das Programm dann statt Calibre in den Dock legen.
--
-- Konfiguration: ~/Library/Application Support/Calibre-Sync/config.txt
-- Fehlt die Datei, wird sie beim ersten Start mit Standardwerten angelegt.

property dialogTitle : "Calibre-Sync"

-- Bewusst globals statt properties: properties würden im Programm mitgespeichert
global libPath, remoteDir, archivDir, maxDelete, logFile

-- Start per Doppelklick / Dock
on run
	my mainFlow({})
end run

-- Start per „Öffnen mit“ oder Ziehen von Dateien aufs Symbol:
-- die Dateien werden Calibre zum Hinzufügen übergeben
on open theItems
	set filePaths to {}
	repeat with f in theItems
		set end of filePaths to POSIX path of f
	end repeat
	my mainFlow(filePaths)
end open

on mainFlow(filePaths)
	-- Dateien als Shell-Argumente vorbereiten
	set fileArgs to ""
	repeat with fp in filePaths
		set fileArgs to fileArgs & " " & quoted form of (fp as text)
	end repeat

	-- Konfiguration laden
	try
		if not my loadConfig() then return
	on error errMsg number errNum
		if errNum is -128 then return -- Abbrechen gedrückt
		display dialog "Fehler in der Konfiguration:" & return & return & errMsg with title dialogTitle buttons {"OK"} default button 1 with icon stop
		return
	end try

	-- do shell script hat nur einen minimalen PATH – Homebrew ergänzen
	set shPath to "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; "

	-- Vorab: rclone vorhanden?
	try
		do shell script shPath & "command -v rclone"
	on error
		display dialog "rclone wurde nicht gefunden." & return & return & "Bitte installieren (z. B. brew install rclone)." with title dialogTitle buttons {"OK"} default button 1 with icon stop
		return
	end try

	-- 1. Bibliothek verfügbar? („Abbrechen“ beendet das Programm)
	repeat until my fileExists(libPath & "/metadata.db")
		display dialog "Calibre-Bibliothek nicht gefunden:" & return & libPath & return & return & "Ist das Laufwerk angeschlossen?" with title dialogTitle buttons {"Abbrechen", "Erneut prüfen"} default button 2 cancel button 1 with icon caution
	end repeat

	-- Darf das Programm den Ordner lesen? (macOS-Datenschutz, v. a. bei externen Laufwerken)
	if not my canListDir(libPath) then
		with timeout of 86400 seconds
			set antwort to button returned of (display dialog "Calibre-Sync hat keinen Zugriff auf:" & return & libPath & return & return & "Bitte in Systemeinstellungen → Datenschutz & Sicherheit → Dateien und Ordner bei „Calibre-Sync“ den Zugriff auf Wechselmedien (bzw. Netzwerk- oder Wechselmedien) erlauben und das Programm neu starten." with title dialogTitle buttons {"OK", "Einstellungen öffnen"} default button 2 with icon stop)
		end timeout
		if antwort is "Einstellungen öffnen" then do shell script "open 'x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders'"
		return
	end if

	-- 2. Calibre starten und auf das Beenden warten
	if application "calibre" is running then
		if fileArgs is not "" then
			-- Calibre läuft schon: Dateien einfach übergeben, kein Sync aus diesem Aufruf
			do shell script "open -a calibre" & fileArgs
			return
		end if
		display dialog "Calibre läuft bereits." & return & return & "Bitte Calibre beenden und dieses Programm erneut starten, damit danach synchronisiert werden kann." with title dialogTitle buttons {"OK"} default button 1 with icon caution
		return
	end if

	-- open -W kehrt erst zurück, wenn Calibre beendet wurde
	with timeout of 86400 seconds
		do shell script "open -W -a calibre" & fileArgs & " --args --with-library " & quoted form of libPath
	end timeout

	-- 3. Nachfragen (ohne Timeout: der Dialog darf beliebig lange stehen bleiben)
	activate -- nach dem Beenden von Calibre in den Vordergrund holen
	with timeout of 86400 seconds
		set antwort to button returned of (display dialog "Calibre wurde beendet." & return & return & "Bibliothek jetzt mit Google Drive synchronisieren?" with title dialogTitle buttons {"Nicht jetzt", "Synchronisieren"} default button 2)
	end timeout
	if antwort is not "Synchronisieren" then return

	-- Laufwerk könnte inzwischen abgezogen worden sein
	if not my fileExists(libPath & "/metadata.db") then
		display dialog "Bibliothek nicht mehr erreichbar – Synchronisation abgebrochen." with title dialogTitle buttons {"OK"} default button 1 with icon stop
		return
	end if

	-- 4. Synchronisieren
	set stamp to do shell script "date +%F_%H%M%S"
	set cmd to shPath & "rclone sync " & quoted form of libPath & " " & quoted form of remoteDir & ¬
		" --exclude '.caltrash/**'" & ¬
		" --exclude '/.calibre-sync-stamp'" & ¬
		" --backup-dir " & quoted form of (archivDir & "/" & stamp) & ¬
		" --max-delete " & maxDelete & ¬
		" --log-file " & quoted form of logFile & ¬
		" --log-level INFO --stats 10s --stats-one-line"

	-- rclone im Hintergrund starten. PID und Exit-Code landen in Dateien,
	-- damit das Skript währenddessen das Log beobachten kann.
	set tmpDir to do shell script "mktemp -d -t calibre-sync"
	set pidFile to tmpDir & "/pid"
	set rcFile to tmpDir & "/rc"
	my logLine("Sync gestartet")
	do shell script "( " & cmd & " & echo $! > " & quoted form of pidFile & "; wait $!; echo $? > " & quoted form of rcFile & " ) > /dev/null 2>&1 &"
	
	-- Fortschrittsfenster aktualisieren, bis rclone fertig ist
	set progress description to "Synchronisiere mit Google Drive …"
	set progress additional description to "Starte rclone …"
	-- -1 = unbestimmt: Der Balken läuft, bis rclone erstmals eine Restzeit > 0 meldet
	set progress total steps to -1
	set progress completed steps to 0
	set etaKnown to false
	set etaSecs to -1
	set totalSecs to 0 -- voraussichtliche Gesamtdauer
	set lastStat to ""
	set cancelled to false
	set startTime to current date
	repeat until my fileExists(rcFile)
		try
			delay 2
			set elapsed to (current date) - startTime
			set progress description to "Synchronisiere mit Google Drive … (Laufzeit " & my fmtDuration(elapsed) & ")"
			-- letzte Statistikzeile dieses Laufs (nach der Startmarke)
			set stat to do shell script "awk '/=== Sync gestartet ===/{l=\"\"} /ETA/{l=$0} END{print l}' " & quoted form of logFile & " | sed -E 's/^[0-9\\/]+ ([0-9:]+) +INFO +: *(.*)$/Stand \\1 – \\2/'"
			if stat is not "" then
				set progress additional description to stat
				if stat is not lastStat then
					-- Neue Statistik (alle 10 s): Laufzeit + Restzeit = 100 %
					set lastStat to stat
					set etaSecs to my etaSeconds(stat)
					if etaSecs ≥ 0 then set totalSecs to elapsed + etaSecs
					if etaSecs > 0 and not etaKnown then
						set etaKnown to true
						set progress total steps to 1000
					end if
				end if
			end if
			-- Auch zwischen zwei Statistiken weiterrechnen. Ohne aktuelle Restzeit
			-- („ETA -“) bleibt der Balken stehen; voll ist er erst am Ende.
			if etaKnown and etaSecs ≥ 0 then
				set steps to (1000 * elapsed) div totalSecs
				if steps > 990 then set steps to 990
				set progress completed steps to steps
			end if
		on error e number n
			if n is -128 then
				-- „Stopp“ im Fortschrittsfenster gedrückt
				activate
				with timeout of 86400 seconds
					set a to button returned of (display dialog "Synchronisation wirklich abbrechen?" & return & return & "Bereits übertragene Dateien bleiben erhalten, der nächste Sync macht dort weiter." with title dialogTitle buttons {"Sync stoppen", "Weiterlaufen lassen"} default button 2)
				end timeout
				if a is "Sync stoppen" then
					do shell script "kill $(cat " & quoted form of pidFile & ") 2>/dev/null || true"
					set cancelled to true
				end if
			end if
			-- andere Fehler beim Log-Lesen ignorieren und weiter beobachten
		end try
	end repeat
	
	set errNum to (do shell script "cat " & quoted form of rcFile) as integer
	do shell script "rm -rf " & quoted form of tmpDir
	if cancelled then
		my logLine("Sync abgebrochen")
	else
		my logLine("Sync beendet (Code " & errNum & ")")
	end if
	
	-- Erledigt-Marke schreiben: Andere Rechner erkennen daran, dass ein
	-- vollständiger neuer Stand vorliegt (und sparen sich sonst den Sync)
	if errNum is 0 and not cancelled then
		try
			do shell script shPath & "date -u '+%Y-%m-%dT%H:%M:%SZ' | rclone rcat " & quoted form of (remoteDir & "/.calibre-sync-stamp")
		on error e
			my logLine("Erledigt-Marke konnte nicht geschrieben werden: " & e)
		end try
	end if
	
	set progress total steps to 100
	set progress completed steps to 100
	set progress description to ""
	set progress additional description to ""
	
	-- 5. Vollzug melden (Dialog bleibt stehen, bis er bestätigt wird)
	activate -- falls inzwischen ein anderes Programm vorne ist
	with timeout of 86400 seconds
		if cancelled then
			display dialog "Synchronisation abgebrochen." with title dialogTitle buttons {"OK"} default button 1 with icon caution
		else if errNum is 0 then
			display dialog "Synchronisation abgeschlossen ✓" with title dialogTitle buttons {"OK"} default button 1
		else
			set logTail to do shell script "tail -n 5 " & quoted form of logFile & " || true"
			set antwort to button returned of (display dialog "Synchronisation fehlgeschlagen (Code " & errNum & ")." & return & return & logTail & return & return & "Details im Log:" & return & logFile with title dialogTitle buttons {"OK", "Log öffnen"} default button 1 with icon stop)
			if antwort is "Log öffnen" then do shell script "open " & quoted form of logFile
		end if
	end timeout
end mainFlow


-- Liest die Konfiguration. Gibt false zurück, wenn das Programm enden soll
-- (Datei gerade erst angelegt). Wirft einen Fehler bei ungültigen Einträgen.
on loadConfig()
	set homeDir to POSIX path of (path to home folder) -- endet mit "/"
	set cfgDir to (POSIX path of (path to application support folder from user domain)) & "Calibre-Sync/"
	set cfgFile to cfgDir & "config.txt"

	-- Standardwerte
	set libPath to homeDir & "Calibre Library"
	set remoteDir to "gdrive:Calibre"
	set archivDir to "gdrive:Calibre-Archiv"
	set maxDelete to 100
	set logFile to homeDir & "Library/Logs/calibre-sync.log"

	-- Erster Start: Vorlage anlegen und zum Bearbeiten öffnen
	if not my fileExists(cfgFile) then
		do shell script "mkdir -p " & quoted form of cfgDir
		set lf to linefeed
		set defaultText to ¬
			"# Calibre-Sync – Konfiguration" & lf & ¬
			"# Format: SCHLÜSSEL = Wert" & lf & ¬
			"# Zeilen mit # sind Kommentare, ~/ steht für den Home-Ordner." & lf & lf & ¬
			"# Pfad zur Calibre-Bibliothek (Ordner mit metadata.db)" & lf & ¬
			"LIB = ~/Calibre Library" & lf & lf & ¬
			"# rclone-Ziel für die Bibliothek" & lf & ¬
			"REMOTE = gdrive:Calibre" & lf & lf & ¬
			"# Hierhin verschiebt rclone gelöschte/überschriebene Dateien (ein Unterordner pro Lauf)" & lf & ¬
			"ARCHIV = gdrive:Calibre-Archiv" & lf & lf & ¬
			"# Notbremse: Sollen mehr Dateien gelöscht werden, bricht der Sync ab" & lf & ¬
			"MAX_DELETE = 100" & lf & lf & ¬
			"# Logdatei" & lf & ¬
			"LOG = ~/Library/Logs/calibre-sync.log" & lf
		my writeUTF8(cfgFile, defaultText)

		set antwort to button returned of (display dialog "Die Konfigurationsdatei wurde neu angelegt:" & return & cfgFile & return & return & "Bitte prüfen und anpassen, dann das Programm erneut starten." with title dialogTitle buttons {"OK", "Datei öffnen"} default button 2)
		if antwort is "Datei öffnen" then do shell script "open -e " & quoted form of cfgFile
		return false
	end if

	-- Datei einlesen
	set cfgText to read (POSIX file cfgFile) as «class utf8»
	set oldTID to AppleScript's text item delimiters
	repeat with rawLine in paragraphs of cfgText
		set ln to my trim(rawLine as text)
		if ln is not "" and ln does not start with "#" then
			if ln does not contain "=" then
				set AppleScript's text item delimiters to oldTID
				error "Zeile ohne „=“: " & ln
			end if
			set AppleScript's text item delimiters to "="
			set parts to text items of ln
			set k to my trim(item 1 of parts)
			set v to my trim((items 2 thru -1 of parts) as text) -- weitere "=" im Wert bleiben erhalten
			set AppleScript's text item delimiters to oldTID

			-- umschließende Anführungszeichen entfernen
			if (length of v) ≥ 2 and v starts with "\"" and v ends with "\"" then set v to text 2 thru -2 of v
			-- ~/ expandieren
			if v starts with "~/" then set v to homeDir & (text 3 thru -1 of v)
			-- abschließenden Schrägstrich entfernen
			if (length of v) > 1 and v ends with "/" then set v to text 1 thru -2 of v

			if k is "LIB" then
				set libPath to v
			else if k is "REMOTE" then
				set remoteDir to v
			else if k is "ARCHIV" then
				set archivDir to v
			else if k is "MAX_DELETE" then
				try
					set maxDelete to v as integer
				on error
					error "MAX_DELETE muss eine Zahl sein, nicht „" & v & "“."
				end try
			else if k is "LOG" then
				set logFile to v
			else
				error "Unbekannter Schlüssel „" & k & "“ in" & return & cfgFile
			end if
		end if
	end repeat
	return true
end loadConfig


-- Schreibt eine Markierungszeile mit Zeitstempel ins Log
on logLine(msg)
	do shell script "printf '%s %s\\n' \"$(date '+%Y/%m/%d %H:%M:%S')\" " & quoted form of ("=== " & msg & " ===") & " >> " & quoted form of logFile
end logLine


-- Restzeit aus einer rclone-Statistikzeile in Sekunden ("ETA 1h2m3s" → 3723),
-- -1, wenn rclone keine nennt ("ETA -")
on etaSeconds(stat)
	return (do shell script "printf '%s\\n' " & quoted form of stat & " | awk '{
		n = split(\"y w d h m s\", u, \" \"); split(\"31536000 604800 86400 3600 60 1\", f, \" \")
		r = -1
		if (match($0, /ETA [0-9][0-9.ywdhms]*/)) {
			t = substr($0, RSTART + 4, RLENGTH - 4); r = 0
			for (i = 1; i <= n; i++) if (p = index(t, u[i])) { r += substr(t, 1, p - 1) * f[i]; t = substr(t, p + 1) }
		}
		printf \"%d\", r
	}'") as integer
end etaSeconds


-- Sekunden → "m:ss" bzw. "h:mm:ss"
on fmtDuration(secs)
	set h to secs div 3600
	set m to (secs mod 3600) div 60
	set sec to secs mod 60
	set ss to text -2 thru -1 of ("0" & sec)
	if h > 0 then
		return (h as text) & ":" & (text -2 thru -1 of ("0" & m)) & ":" & ss
	else
		return (m as text) & ":" & ss
	end if
end fmtDuration


-- true, wenn der Ordnerinhalt gelesen werden darf
on canListDir(p)
	try
		do shell script "ls " & quoted form of p & " > /dev/null"
		return true
	on error
		return false
	end try
end canListDir


on fileExists(p)
	try
		do shell script "test -f " & quoted form of p
		return true
	on error
		return false
	end try
end fileExists


on writeUTF8(p, txt)
	set fh to open for access (POSIX file p) with write permission
	try
		set eof fh to 0
		write txt to fh as «class utf8»
		close access fh
	on error errMsg number errNum
		close access fh
		error errMsg number errNum
	end try
end writeUTF8


on trim(s)
	set ws to {space, tab, return, linefeed, character id 65279} -- inkl. BOM
	repeat while (length of s) > 0 and (character 1 of s) is in ws
		if (length of s) = 1 then return ""
		set s to text 2 thru -1 of s
	end repeat
	repeat while (length of s) > 0 and (character -1 of s) is in ws
		if (length of s) = 1 then return ""
		set s to text 1 thru -2 of s
	end repeat
	return s
end trim
