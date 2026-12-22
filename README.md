# Real AI (iOS 12 / iPhone 8 / iPad)

Swift-/UIKit-Port von „Real AI (text)“ (Oblivionburn) mit neuer Logik:

* **Nur ganze Sätze des Nutzers** werden gemerkt: endet mit `.` `!` `?` und hat mindestens 3 Wörter.
  Alles andere wird im Chat angezeigt, aber **nicht** gespeichert („nicht gemerkt“).
* **Jeder Satz einzeln 👍/👎**: Unter jeder Blase (deine und die der KI). Die Bewertung ändert den Score des Satzes.
  * Score ≤ −3 → Satz wird stummgeschaltet (die KI benutzt ihn nicht mehr).
  * 👍/👎 auf eine KI-Antwort stärkt/schwächt zusätzlich die Zuordnung „dein Satz → diese Antwort“.
  * Schreibst du nach einer KI-Antwort einen Satz, wird er als passende Fortsetzung dieser Antwort gelernt.
* **Antworten** bestehen immer aus ganzen gespeicherten Sätzen (kein Zusammenwürfeln von Wörtern), gewählt nach
  Bewertung, Wortüberschneidung mit deiner Nachricht, gelernten Paaren, Frage/Antwort-Passung, ohne Wiederholungen.
* **Chat-Look** mit Blasen, Tipp-Indikator (drei Punkte) und Tipp-Verzögerung (Einstellungen: Aus/Schnell/Normal/Langsam).
* **Sprachausgabe Deutsch**: Supertonic 3 (ONNX, auf dem Gerät). Rückfall: iOS-Systemstimme `de-DE`.
* Gedächtnis-Liste (Sortieren, bewerten, löschen), Dateien `brain.json` / `chat.json` sind in der Dateien-App sichtbar.

## Mindestversion

**iOS 12.0** (iPhone 5s … iPhone 8 … ). Kein SwiftUI/Combine/async-await, nur UIKit + GCD.
Supertonic läuft nur, wenn ONNX Runtime 1.16.x (CocoaPods `onnxruntime-objc`) auf iOS 12 gelinkt werden kann – sonst baut der Workflow
automatisch eine Version nur mit Systemstimme (siehe `tools/build.sh`). In den Einstellungen steht, was aktiv ist.

## IPA bauen (ohne Mac)

1. Neues GitHub-Repo anlegen, **den Inhalt dieses Ordners** hochladen (inkl. `.github/`).
2. Tab **Actions** → „Build iOS (unsigned IPA)“ → läuft bei jedem Push (oder „Run workflow“).
3. Fertigen Lauf öffnen → **Artifacts → RealAI-ipa** herunterladen → ZIP entpacken → `RealAI.ipa`.
4. Installieren: Sideloadly / AltStore / SideStore (kostenlose Apple-ID, 7 Tage) oder TrollStore / Jailbreak.

Schlägt der Build fehl: Artifact **build-logs** herunterladen.

## Sprachmodell

Beim ersten Einschalten: Einstellungen → Sprachmodell → Laden (mehrere hundert MB, WLAN). Quelle:
`huggingface.co/supertone-oss-archive/supertonic-3` (fixierte Revision). Die Gewichte stehen unter **OpenRAIL-M**;
die Sprachausgabe ist maschinell erzeugt und wird in der App so gekennzeichnet. Beim iPhone 8 (2 GB RAM) kann das
erste Vorlesen einige Sekunden dauern.

## Nicht übernommen

Bluetooth-KI-zu-KI-Modus, Wort-Statistik-Engine, Android-Brain-Dateien (neues Format), Aufmerksamkeits-Timer.
