# Go To Next Field (FS25_GoToNextField)

Zeigt auf Knopfdruck, **welches eigene Feld als nächstes** mit dem angebauten
Gerät bearbeitet werden soll — und warum. Für Farming Simulator 25.

![Mod-Icon](modIcon.png)

> [!IMPORTANT]
> 🔀 **Dieser Mod wird demnächst in [FarmAssistant](https://github.com/LazyChilla/FS25_FarmAssistant) integriert** und als eigenständiger Mod eingestellt — die Funktion bleibt dir erhalten, künftig gebündelt im Dach-Mod FarmAssistant. Bis zur Umstellung kannst du GoToNextField ganz normal weiter nutzen und herunterladen.
>
> 🔀 **This mod will soon be merged into [FarmAssistant](https://github.com/LazyChilla/FS25_FarmAssistant)** and retired as a standalone mod — the feature stays, bundled from now on in the FarmAssistant umbrella mod. Until the switch, you can keep using and downloading GoToNextField as usual.

> ⭐ **Gefällt dir der Mod? Lass oben rechts einen Stern da** — ein Klick, und andere finden ihn leichter. · **Like it? Leave a star (top right)** — one click helps others discover it.

---

## Was der Mod macht

Ein Druck auf **Shift + N** blendet eine Liste deiner eigenen Felder ein, sortiert
nach dem, was das gerade angebaute Gerät kann:

- **Pflug, Grubber, Säen, Walze** — Bodenbearbeitung
- **Spritze** — Kalk, Dünger, Herbizid (jeweils nach Bedarf)
- **Striegel / Hacke** — nur wo Unkraut *und* die Frucht jung genug ist
- **Steine sammeln, Mähen/Ernte, Pressen/Schwaden/Wenden**

### Die zwei Farben
- **Blau = Giants** — die rohe Sicht der spieleigenen Bodenbeschaffenheits-Karte.
- **Gelb = GoTo** — die verfeinerte Empfehlung des Mods.
- **Grün = beide** stimmen überein.

So entscheidest du selbst, welcher Wahrheit du glaubst.

### Pflegereifen-Warnung
Ein rotes **[!]** an einem Feld heißt: Die Frucht würde beim Befahren zerstört —
hier nur mit **Pflegereifen** fahren.

### Einstellungen
Im Spiel-Einstellungsmenü unter **„Allgemeine Einstellungen"** gibt es einen
Abschnitt **„GoTo – Anzeige-Schwellen"**: Dünger-N-Schwelle, Kalk-pH-Schwelle,
Steine-Prozent, Pflegereifen-Warnung an/aus und die Karten-Marker an/aus. Die
Einstellungen gelten pro Spieler und bleiben über Spielstände hinweg erhalten.

### Bedienung
- **Shift + N** kurz: Anzeige ein/aus
- **Shift + N** lang halten: Auswahlmodus (Felder per Links-/Rechtsklick
  aus-/einblenden bzw. als erledigt quittieren)

---

## Multiplayer

Als reiner **Anzeige-Mod** unterstützt (`<multiplayer supported="true"/>`) — jeder
Spieler sieht seine eigenen Felder. **Hinweis:** im Mehrspieler noch **nicht
vollständig getestet**. Feldzustands-Werte wie Kalk sind im MP client-seitig nicht
immer zuverlässig (Engine-Grenze) — der Mod weist bei Kalk auf dem Client
ehrlich darauf hin.

Precision Farming wird berücksichtigt (pH-/Stickstoff-Werte).

---

## Changelog

### v1.0.0.0 — 2026-07-30 — Erst-Release
- Feld-Empfehlung je angebautem Gerät (Boden, Spritze, Striegel/Hacke, Walze,
  Steine, Mähen/Ernte, Pressen) mit Zwei-Farben-System (Giants / GoTo / beide).
- Pflegereifen-Warnung **[!]** (rot) bei Fruchtzerstörungs-Gefahr.
- Grünlandwalze und Saat-/Ackerwalze korrekt unterschieden.
- Einstellbare Anzeige-Schwellen (Dünger, Kalk, Steine), Pflegereifen-Warnung
  und Karten-Marker im Spiel-Einstellungsmenü (pro Spieler, dauerhaft).
- Rechtsklick „erledigt bis zur nächsten Frucht", Feld-Ausschluss mit
  Sicherheitsabfrage.
- Universal-Autoload-/Ballenlader-Erkennung für die Ballen-Anzeige.
- Sechs Sprachen (DE/EN/FR/IT/PT/ES).

---

## Fehler melden

Bitte **ausschließlich über GitHub** und **immer mit `log.txt`**:

➡️ **[Neues Issue anlegen](../../issues/new/choose)**

- Die `log.txt` liegt unter
  `Dokumente\My Games\FarmingSimulator2025\log.txt` — bitte die **ganze** Datei
  anhängen (ins Textfeld ziehen).
- Steht darin **nicht** die Zeile `[GoToNextField] Mod geladen v...`, war der Mod
  gar nicht aktiv — das ist schon die halbe Diagnose.
- Bilder einfach ins Textfeld ziehen.

Kein Support über Kommentare auf Download-Seiten.

---

## Lizenz

Siehe [LICENSE.md](LICENSE.md). Kurz: privat frei nutzbar (SP+MP), Übernahme mit
Nennung, kein Geld, gleiche Bedingungen weitergeben; kompletter Reupload nur nach
Nachfrage. © 2026 LazyChilla.
