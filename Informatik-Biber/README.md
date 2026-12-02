# Informatik-Biber (Prototyp)

Aufgaben aus dem Wettbewerb [Informatik-Biber](https://www.informatik-biber.ch/) (Bebras Schweiz, SVIA) als FreeFlower-Aufgabensammlung. Der Ordner ist ein Prototyp: Er zeigt an einer Aufgabe (2026-CH-08 "Biberdamm"), wie die vom Biber generierten LaTeX-Dateien mit der FreeFlower-Präambel kompiliert werden können.

## Aufbau

- `Aufgabensammlung.tex`: Sub-Main (Klasse `book`), wird in `main.tex` eingebunden.
- `biber_kompatibilitaet.tex`: stellt die Makros, Zähler und Schalter bereit, die die generierten `_brochure.tex`-Dateien erwarten (Altersstufen, `\newchapter`, `BrochureNoBreak`, `\BrochureAddTaskAuthor` usw.).
- `<Jahr>/<taskid>_<Name>/<taskid>-deu_freeflower.tex`: generierte Aufgabe, eingebunden mit `\BiberAufgabe{<Ordner>}{<taskid>}{<Datei>}`.
- `<Jahr>/<taskid>_<Name>/graphics/*.pdf`: Grafiken, aus den SVG-Dateien mit `rsvg-convert -f pdf` umgewandelt.

## Unterschiede zu `<taskid>_brochure.tex`

Die Datei `_freeflower.tex` entsteht aus `_brochure.tex` mit wenigen Änderungen, die der Generator des Bibers übernehmen könnte:

1. Nach `\newchapter{\taskTitle}` beginnt `\begin{myexercise}`.
2. `\ifthenelse{\boolean{solutions}}{\clearpage … }{}` wird zu `\end{myexercise}` `\begin{myanswer} … \end{myanswer}`. Die Fassung ohne Lösungen entsteht mit der Klassenoption `exerciseonly`.
3. `\section*{…}` in der Lösung wird zu `\BrochureHeading{…}` (Zwischentitel in der Lösungsbox).
4. `\includesvg[…]{….svg}` wird zu `\includegraphics[…]{….pdf}`.

Die Altersfilter bleiben unverändert, alle Schalter sind in FreeFlower wahr: Die Sammlung nimmt Aufgaben aller Stufen auf, Stufe und Schwierigkeit stehen als Text unter dem Titel. Die Lösung beginnt auf einer neuen Seite, "Das ist Informatik!" und die Stichwörter stehen in einer eigenen Box. Mailadressen der Autorinnen und Autoren werden nicht gedruckt, nur die Namen.

## Lizenz

Die Aufgaben und Grafiken stammen vom Informatik-Biber (Bebras) und stehen laut den generierten Dateien unter [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), nicht unter der CC BY-NC-SA-Lizenz der übrigen FreeFlower-Materialien. Die Lizenz für eine Aufnahme in FreeFlower ist noch mit dem Biber zu klären. Grafiken der Aufgabe 2026-CH-08: Susanne Falkenberg-Thut.
