# Real AI (iOS 12 / iPhone 8 / iPad)

Swift-/UIKit-Port von „Real AI (text)“ (Oblivionburn) mit neuer Logik:

* **Jeder Satz, den du schickst, wird gemerkt.** Nachrichten werden an `.` `!` `?` `…` und Zeilenumbrüchen in einzelne
  Sätze geteilt. Es gibt keine Mindestlänge und kein Pflicht-Satzzeichen.
* **Die KI antwortet nur mit ganzen gespeicherten Sätzen.** Ausgewählt wird nach Bewertung, Wortüberschneidung mit
  deiner Nachricht, gelernten Paaren und Frage/Antwort-Passung, ohne Wiederholungen.
* **Nur die Sätze der KI werden bewertet (👍/👎).**
  * Die Bewertung ändert den Score des Satzes. Ab −3 wird er stummgeschaltet und nicht mehr benutzt.
  * Zusätzlich lernt die KI, ob dieser Satz zu deiner Nachricht passt oder nicht.
  * Schreibst du nach einer KI-Antwort etwas, wird das als passende Fortsetzung dieser Antwort gelernt.
* **Chat-Look im festen Dunkelmodus**, mit Tipp-Indikator und Tipp-Verzögerung (Aus/Schnell/Normal/Langsam).
* **Vorlesen** mit der deutschen iOS-Systemstimme.
* Gedächtnis-Liste (sortieren, löschen). `brain.json` und `chat.json` sind in der Dateien-App sichtbar.

## Mindestversion

**iOS 12.0**, iPhone und iPad. Nur UIKit + GCD, kein SwiftUI.

## IPA bauen

Jeder Push startet **Actions → „Build iOS (unsigned IPA)“**. Im fertigen Lauf unter **Artifacts → RealAI-ipa**
herunterladen und entpacken. Installieren mit Sideloadly, AltStore, SideStore, TrollStore oder per Jailbreak.
Schlägt der Build fehl, das Artifact **build-logs** ansehen.

## Nicht übernommen

Bluetooth-KI-zu-KI-Modus, Wort-Statistik-Engine, Android-Brain-Dateien, Aufmerksamkeits-Timer.
