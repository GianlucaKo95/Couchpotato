# Einstellungen – eine Gliederung für alle drei Apps

Fire TV, iPhone und Samsung zeigen dieselben Gruppen in derselben Reihenfolge mit denselben Namen.
Neue Einstellungen kommen in die passende Seite unten, nicht in eine neue Seite. Eine neue Seite
braucht einen guten Grund und wird dann in allen drei Apps gleich angelegt.

| Gruppe     | Seite                  | Inhalt |
|------------|------------------------|--------|
| Familie    | Profile & Kinderschutz | Profile anlegen/bearbeiten, Eltern-PIN, Fernsehzeit, Freigaben für Kinder (iPhone: zwei Zeilen „Profile“ und „Kinderschutz“) |
| Fernsehen  | Startbildschirm        | Reihen der Startseite, Kategorien Filme/Serien, Bildformat, Bilder vom Anbieter, „Weiterschauen“/„Für dich“ zurücksetzen |
| Fernsehen  | Live-TV                | Kategorien der Sender, Programminfos, MPEG-TS |
| Verbindung | IPTV-Zugang            | Zugangsdaten (nur auf ausdrücklichen Wunsch geteilt), Katalog, Anfrage-Bremse |
| Verbindung | Geräte & Haushalt      | Haushalt-Code (Ende-zu-Ende verschlüsselt, ohne Konto), Hausgeist |
| Mehr       | System & Info          | Version, Updates, und nur was das Gerät kann (DeviceFeatures.kt): Sleep-Timer/Standby, HDMI-Eingang, Sonos |

Unter jeder Seite steht im Menü eine Zeile, wie es gerade steht („2 Profile · PIN an“, „verbunden“).

## Bedienung mit der Fernbedienung (Fokus-Bereiche)

Jeder Bildschirm besteht aus festen Bereichen – Leiste oben, Seitenliste, Inhalt, Dialog – mit
denselben Regeln auf Fire TV (`FocusZones.kt`) und Samsung (`focus.js`, `data-zone`):

- ▲ aus einem Bereich führt zum aktiven Reiter der Leiste, ▼ aus der Leiste zurück an die Stelle, an der man war.
- Zurück in einen Bereich führt immer an das zuletzt gewählte Element.
- Ein gesperrter Bereich hält den Fokus fest (Kategorien beim Bearbeiten), bis „Fertig“ oder Zurück.

## Gemeinsame Werte

- Farben, Fokus, Größen für 3 m Abstand: `shared/design/tokens.json`
- Namensregeln und Testfälle: `shared/names/`
- Nach einer Änderung: `node shared/generate.mjs` – die CI („Shared“) prüft, dass nichts veraltet ist,
  und alle drei Apps prüfen dieselben Testfälle.
