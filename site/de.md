---
tagline: Starte, beobachte und gruppiere viele Claude-Code-Sitzungen in einer nativen Mac-App.
summary: Stellwerk ist eine kostenlose, quelloffene macOS-App für Entwickler, die viele Claude-Code-CLI-Sitzungen parallel in ihren Projekten laufen lassen.
---

## features

- **Eingebettetes Terminal:** Jede Sitzung läuft mit der installierten `claude`-CLI in einem eigenen Terminal in der App.
- **Gruppen und Seitenleiste:** Sitzungen sind nach Gruppe, Projekt oder Status sortiert, mit Suche und Ziehen zwischen Gruppen.
- **Viele auf einmal:** Tabs, Spalten nebeneinander und eine Übersicht zeigen viele Sitzungen gleichzeitig.
- **Wartet auf dich:** Eine Warteliste, Mitteilungen und der Zähler am Dock-Symbol zeigen dir, welche Sitzungen dich brauchen.
- **Verlauf und Wiederherstellen:** Beendete Sitzungen kannst du fortsetzen, und offene Sitzungen lassen sich nach einem Neustart wiederherstellen.
- **Änderungen und Worktrees:** Eine Änderungsansicht zeigt, was eine Sitzung geändert hat, und eine Sitzung kann in einem eigenen git-Worktree starten.

## problem

Mit vielen Claude-Code-Sitzungen in einzelnen Terminalfenstern über mehrere Projekte siehst du kaum, welche gerade arbeitet, welche auf eine Antwort wartet und welche fertig ist.

## solution

Stellwerk sammelt alle Sitzungen in einem Fenster, zeigt den Status jeder Sitzung aus den Signalen von Claude Code selbst und führt dich zu den Sitzungen, die dich brauchen.

## how-it-works

1. **Nur die installierte CLI:** Stellwerk startet nur die installierte `claude`-CLI und übergibt Hooks pro Sitzung über `--settings`.
2. **Status von Claude Code:** Hooks, die Statuszeile und `claude agents --json` sagen Stellwerk, was jede Sitzung gerade tut.
3. **Das Terminal bestimmt:** Du tippst in die Terminaloberfläche von Claude Code selbst; Stellwerk sendet nur, was du dort tippst, einfügst oder ablegst (eine abgelegte Datei kommt als ihr Pfad an).

## install

1. Installiere die `claude`-CLI und melde dich einmal in einem Terminal an.
2. Lade die neueste Stellwerk-ZIP von der Release-Seite und entpacke sie.
3. Zieh `Stellwerk.app` in deinen Programme-Ordner und starte sie.

## requirements

- macOS 15 oder neuer
- Die `claude`-CLI, installiert und angemeldet
- git 2.45 oder neuer, für die Änderungsansicht und Worktrees

## faq

### Ist Stellwerk von Anthropic?

Nein. Stellwerk ist ein unabhängiges Open-Source-Projekt und steht in keiner Verbindung zu Anthropic, wird von Anthropic weder unterstützt noch gesponsert.

### Liest oder sendet Stellwerk meine Anmelde-Tokens?

Nein. Stellwerk liest, speichert und sendet nie Anmelde-Tokens und hat keine Telemetrie. Die Designansicht meldet sich, wenn du sie öffnest, in ihrer eigenen Webansicht bei claude.ai an; diese Daten kannst du in den Einstellungen entfernen.

### Ändert Stellwerk meine Claude-Code-Konfiguration?

Nein. In ein Projekt schreibt es nur, wenn du dort ein Design verknüpfst (`.claude/design.json` und eine Zeile in gits `info/exclude`), und es führt `git worktree add` aus, wenn du einen eigenen Worktree anlegen lässt.
