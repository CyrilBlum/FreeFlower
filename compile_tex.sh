#!/bin/bash
# At the top of compile_tex.sh
CHANGED_FILES_CSV="$1"
CLASS_FILTER="$2"

if [ -n "$CLASS_FILTER" ]; then
    case "$CLASS_FILTER" in
        book|article|beamer)
            echo "::notice::Running compile_tex.sh with class filter: $CLASS_FILTER"
            ;;
        *)
            echo "::error::Invalid class filter '$CLASS_FILTER'. Allowed values: book, article, beamer"
            exit 1
            ;;
    esac
else
    echo "::notice::Running compile_tex.sh for all document classes."
fi

# Parse changed files into an array (if provided)
IFS=',' read -r -a RAW_CHANGED_FILES <<<"$CHANGED_FILES_CSV"
CHANGED_FILES=()
for f in "${RAW_CHANGED_FILES[@]}"; do
    # Strip optional surrounding quotes if present
    f="${f#\"}"
    f="${f%\"}"
    # Strip optional trailing slash
    f="${f%/}"
    [ -n "$f" ] && CHANGED_FILES+=("$f")
done

# Return success if a path appears in the changed-files list.
path_changed_in_commit() {
    local candidate="$1"
    for changed in "${CHANGED_FILES[@]}"; do
        if [[ "$candidate" == "$changed" ]] || [[ "$candidate" == */"$changed" ]] || [[ "$changed" == */"$candidate" ]] || [[ "$candidate" == "$changed"/* ]] || [[ "$candidate" == *"/$changed/"* ]]; then
            return 0
        fi
    done
    return 1
}

# Resolve the TeX root input file path to an existing .tex file when possible.
resolve_root_tex_file() {
    local input_path="$1"
    if [ -f "$input_path" ]; then
        echo "$input_path"
        return
    fi
    if [ -f "${input_path}.tex" ]; then
        echo "${input_path}.tex"
        return
    fi
    echo "$input_path"
}

# Print direct TeX dependencies referenced via \input{...} or \include{...}.
collect_direct_tex_dependencies() {
    local root_tex_file="$1"
    local line include_path candidate root_dir

    [ -f "$root_tex_file" ] || return 0
    root_dir="$(dirname "$root_tex_file")"

    while IFS= read -r line; do
        # Ignore comments after '%'
        line="${line%%\%*}"

        if [[ "$line" =~ \\input\{([^}]*)\} ]]; then
            include_path="${BASH_REMATCH[1]}"
        elif [[ "$line" =~ \\include\{([^}]*)\} ]]; then
            include_path="${BASH_REMATCH[1]}"
        else
            continue
        fi

        if [[ "$include_path" != *.tex ]]; then
            include_path="${include_path}.tex"
        fi

        if [ -f "$include_path" ]; then
            candidate="$include_path"
        else
            candidate="$root_dir/$include_path"
        fi

        candidate="${candidate#./}"
        if [ -f "$candidate" ]; then
            echo "$candidate"
        fi
    done <"$root_tex_file"
}

# Build a consistent folder name from an input path segment.
# Pass "keep_prefix" as second argument to keep a leading order number (e.g. "03_").
normalize_folder_segment() {
    local segment="$1"
    local keep_prefix="$2"
    segment="$(echo "$segment" | sed -e 's/Ä/Ae/g' -e 's/Ö/Oe/g' -e 's/Ü/Ue/g' -e 's/ä/ae/g' -e 's/ö/oe/g' -e 's/ü/ue/g' -e 's/ß/ss/g')"
    if [ "$keep_prefix" != "keep_prefix" ]; then
        segment="$(echo "$segment" | sed -E 's/^[0-9]+_//')"
    fi
    segment="$(echo "$segment" | sed -E 's/[[:space:]]+/_/g')"
    segment="$(echo "$segment" | sed -E 's/([a-z])([A-Z])/\1_\2/g')"
    segment="$(echo "$segment" | sed -E 's/Und/und/g')"
    echo "$segment"
}

# Derive the collection folder from the second path segment for all topics.
derive_collection_folder() {
    local input_path="$1"
    local second_segment
    second_segment="$(echo "$input_path" | cut -d'/' -f2)"

    if [ -z "$second_segment" ]; then
        second_segment="$(echo "$input_path" | cut -d'/' -f1)"
    fi

    normalize_folder_segment "$second_segment"
}

# Helper to check if PDF exists in target folder
target_pdf_exists() {
    local target_pdf_path="$1"
    # Only check on Linux (not macOS)
    if [[ "$OSTYPE" == *darwin* ]]; then
        echo "::notice::Skipping target folder PDF check on macOS."
        return 1 # Always "not found" on macOS
    fi
    # Convert target_pdf_path to absolute path
    local abs_target_path="/home/leetex/PDFs/$target_pdf_path"
    echo "::group::Checking target folder PDF existence"
    echo "::notice:: abs_target_path: $abs_target_path"
    if [ -f "$abs_target_path" ]; then
        echo "::notice:: File $abs_target_path exists in target folder."
        echo "::endgroup::"
        return 0
    else
        echo "::notice:: File $abs_target_path does not exist in target folder."
        echo "::endgroup::"
        return 1
    fi
}

# Function to determine if a topic should be built based on changed files in latest commit
should_build_topic() {
    local input_path="$1"
    local target_pdf_path="$2"
    local root_tex_file dep_file
    echo "::group::Check if topic should be built (PDF does not exist or input changed)"
    echo "::notice::should_build_topic called with:"
    echo "::notice::  input_path: $input_path"
    echo "::notice::  target_pdf_path: $target_pdf_path"
    echo "::notice::  CHANGED_FILES_CSV: $CHANGED_FILES_CSV"
    echo "::notice::  CHANGED_FILES array: ${CHANGED_FILES[*]}"
    # If no changed files are specified, always build
    if [ -z "$CHANGED_FILES_CSV" ]; then
        echo "::notice::  No changed files specified, will build."
        echo "::endgroup::"
        return 0
    fi

    root_tex_file="$(resolve_root_tex_file "$input_path")"
    echo "::notice::  resolved root tex file: $root_tex_file"

    if path_changed_in_commit "$input_path" || path_changed_in_commit "$root_tex_file"; then
        echo "::notice::  Root input changed: $input_path"
        echo "::endgroup::"
        return 0
    fi

    while IFS= read -r dep_file; do
        [ -n "$dep_file" ] || continue
        echo "::notice::    Checking dependency: $dep_file"
        if path_changed_in_commit "$dep_file"; then
            echo "::notice::    Dependency changed: $dep_file"
            echo "::endgroup::"
            return 0
        fi
    done < <(collect_direct_tex_dependencies "$root_tex_file")

    # If not in changed files, check if PDF exists in target folder
    if target_pdf_exists "$target_pdf_path"; then
        echo "::notice::  PDF exists in target folder, skipping build."
        echo "::endgroup::"
        return 1
    else
        echo "::notice::  PDF does not exist in target folder, will build."
        echo "::endgroup::"
        return 0
    fi
}

# This script is POSIX-compatible and works on macOS (Bash 3.x), Ubuntu, and Zsh.

# Define array of document classes and their toggle positions
# uncomment the following two lines and comment the two lines after if you want to compile documents of a selected documentclass only
# classes=("beamer") # document classes
# toggles=("3")                # documentclass toggles
classes=("book" "book" "article" "beamer") # document classes
toggles=("0" "0" "1" "3")                  # documentclass toggles

class_commands=(
    "\\\\documentclass[a4paper,11pt,svgnames,oneside]{book}"
    "\\\\documentclass[a4paper,11pt,svgnames,exerciseonly,oneside]{book}"
    "\\\\documentclass[svgnames,hyphens]{article}"
    # "\\\\documentclass[11pt,addpoints,svgnames]{exam}"
    "\\\\documentclass[aspectratio=169,xcolor={table,dvipsnames,svgnames},hyphens]{beamer}"
)

# Topics and their input files for each document class (as flat arrays: topic:path)
book_topics=(
    # Grundlagenfach Informatik
    "Programmieren:Grundlagen_Info/00_Programmieren/Skript/Skript.tex"
    "Zahlendarstellungen_und_Kodierungen:Grundlagen_Info/13_ZahlendarstellungenUndKodierungen/Skript/Skript.tex"
    "Computer_und_Kodierungen:Grundlagen_Info/16_ComputerUndKodierungen/Skript/Skript.tex"
    "Kryptologie:Grundlagen_Info/03_Kryptologie/Skript/Skript.tex"
    "Kompression:Grundlagen_Info/04_Kompression/Skript.tex"
    "Datenintegrität:Grundlagen_Info/05_Datenintegritaet/Skript/Skript.tex"
    "Datenbanken:Grundlagen_Info/06_Datenbanken/Skript/Skript.tex"
    "Datenbanken_Cheatsheet:Grundlagen_Info/06_Datenbanken/Skript/Skript_Cheatsheet.tex"
    # "Netzwerke:Grundlagen_Info/07_Netzwerke/Skript/Skript.tex"
    "Netzwerke:Grundlagen_Info/07_Netzwerke/Skript/Skript.tex"
    "Tabellenkalkulation:Grundlagen_Info/09_Tabellenkalkulation/skript_tabellenkalkulation.tex"
    "KI_und_Algorithmen:Grundlagen_Info/10_KI_und_Algorithmen/Skript/Skript.tex"
    "KI_und_Prompting:Grundlagen_Info/14_KI_und_Prompting/Skript/Skript.tex"
    
    # Ergänzungsfach Informatik
    "Endliche_Automaten:EF/Endliche_Automaten/skript_EA.tex"
    "Induktion_und_Rekursion:EF/Induktion_und_Rekursion/skript_induktion_rekursion.tex"
    "Randomisierte_Algorithmen:Grundlagen_Info/01_TheoretischeInformatik/Randomisierte_Algorithmen/Skript/Skript.tex"
    "Kolmogorov_Komplexitaet:EF/Kolmogorov/skript_kolmogorov.tex"
    #"Physikalische_Simulation:EF/physikalische_simulation/skript_simulation.tex"
    # "LaTeX:EF/LaTeX/skript_latex.tex"
    
    # Geographie
    "Stadtgeografie:Geografie/Stadtgeografie/Skript/Skript.tex"
    "Geomorphologie:Geografie/Geomorphologie/Skript/Skript.tex"

    # Various
    "Wahlpflichtmodul_Statistik:Various/Wahlpflichtmodul Statistik/Skript.tex"
)

article_topics=(
    # Grundlagenfach Informatik
    "Excel-Projekte:Grundlagen_Info/06_Datenbanken/Excel-Projekte"
    "HannahFry:Grundlagen_Info/08_Gesellschaft/HannahFry"
    "Vertiefungsthema:Grundlagen_Info/08_Gesellschaft/Vertiefungsthema"

    # Ergänzungsfach Informatik
    "Ergaenzungsfach_Ausschreibungstext:EF/Ausschreibung/ausschreibungstext.tex"

    # Freifach Applied Data Analysis
    "Freifach-GitHub:FF/ADA/tutorial_git.tex"
    "Freifach-Auftrag:FF/ADA/Auftrag.tex"

    # Various
    "Semesterplanung:Grundlagen_Info/Various/Semesterplanung"
    "Semesterplanung_FDU:Grundlagen_Info/Various/Semesterplanung_FDU"
    "Benotung:Grundlagen_Info/Various/Benotung"
    "Benotung_FDU:Grundlagen_Info/Various/Benotung_FDU"
    "Interessenwoche_Ablauf:Interessenwochen/Wn_Gf_Web/Beschreibung"
    "Interessenwoche_Auftrag:Interessenwochen/Wn_Gf_Web/Auftrag"
    "MA_Thesis_Guidelines:Various/MA Thesis/MA Thesis Guidelines.tex"
    "MA_Thesis_Guidelines_de:Various/MA Thesis/MA Thesis Guidelines de.tex"
    "MA_Thesis_Ideas:Various/MA Thesis/Ideas MA Projects.tex"
    "Filme:Various/Filme.tex"
    "Tabu:Various/Tabu/Tabu.tex"
    "Fun_Quotes:Various/Fun_Quotes"
)

# Slide keys must start with a two-digit order prefix within their topic ("NN_Name");
# the prefix is kept in the output folder name so that decks sort in teaching order.
beamer_topics=(
    # Grundlagenfach Informatik
    # Programmieren
    "01_K01K02Intro:Grundlagen_Info/00_Programmieren/Slides/K01K02Intro"
    "02_K03aVariablen:Grundlagen_Info/00_Programmieren/Slides/K03aVariablen"
    "03_K03bInput:Grundlagen_Info/00_Programmieren/Slides/K03bInput"
    "04_K03cModulo:Grundlagen_Info/00_Programmieren/Slides/K03cModulo"
    "05_K04aFunktionen:Grundlagen_Info/00_Programmieren/Slides/K04aFunktionen"
    "06_K04bParameter:Grundlagen_Info/00_Programmieren/Slides/K04bParameter"
    "07_K04cFunktionenEinzelne:Grundlagen_Info/00_Programmieren/Slides/K04cFunktionenEinzelne"
    "08_K04cFunktionenMehrere:Grundlagen_Info/00_Programmieren/Slides/K04cFunktionenMehrere"
    "09_K04ZeitTabellen:Grundlagen_Info/00_Programmieren/Slides/K04ZeitTabellen"
    "10_K05aIfElifElse:Grundlagen_Info/00_Programmieren/Slides/K05aIfElifElse"
    "11_K05bLogischeOperatoren:Grundlagen_Info/00_Programmieren/Slides/K05bLogischeOperatoren"
    "12_K05cNegation:Grundlagen_Info/00_Programmieren/Slides/K05cNegation"
    "13_K05dBreakWhile:Grundlagen_Info/00_Programmieren/Slides/K05dBreakWhile"
    "14_K06aListen:Grundlagen_Info/00_Programmieren/Slides/K06aListen"
    "15_K06bBubbleSort:Grundlagen_Info/00_Programmieren/Slides/K06bBubbleSort"
    "16_K06cBinarySearch:Grundlagen_Info/00_Programmieren/Slides/K06cBinarySearch"
    "17_K06dListenTeil2:Grundlagen_Info/00_Programmieren/Slides/K06dListenTeil2"
    "18_K06eDictionaries:Grundlagen_Info/00_Programmieren/Slides/K06eDictionaries"
    "19_K06fSets:Grundlagen_Info/00_Programmieren/Slides/K06fSets"
    "20_K07Klassen:Grundlagen_Info/00_Programmieren/Slides/K07Klassen"
    "21_TurtleGrafik:Grundlagen_Info/00_Programmieren/Slides/TurtleGrafik"

    # Zahlendarstellungen und Kodierungen
    "01_Zahlensysteme_L01:Grundlagen_Info/13_ZahlendarstellungenUndKodierungen/Slides/Zahlensysteme_L01"
    "02_Zahlensysteme_L02:Grundlagen_Info/13_ZahlendarstellungenUndKodierungen/Slides/Zahlensysteme_L02"
    "03_Zahlensysteme_L03:Grundlagen_Info/13_ZahlendarstellungenUndKodierungen/Slides/Zahlensysteme_L03"
    "04_Zahlensysteme_L04:Grundlagen_Info/13_ZahlendarstellungenUndKodierungen/Slides/Zahlensysteme_L04"
    "05_Zahlensysteme_L05:Grundlagen_Info/13_ZahlendarstellungenUndKodierungen/Slides/Zahlensysteme_L05"
    "01_Graphen_L01:Grundlagen_Info/02_Graphen/Graphen_L01"
    "02_Graphen_L02:Grundlagen_Info/02_Graphen/Graphen_L02"
    "03_Graphen_L03:Grundlagen_Info/02_Graphen/Graphen_L03"
    "04_AbstraktionDurchGraphen_Kapitel01:Grundlagen_Info/02_Graphen/AbstraktionDurchGraphen/Slides_Kapitel01"
    "05_AbstraktionDurchGraphen_Kapitel02:Grundlagen_Info/02_Graphen/AbstraktionDurchGraphen/Slides_Kapitel02"
    "01_Slides_Kryptologie_Gf:Grundlagen_Info/03_Kryptologie/Slides/Slides_Kryptologie_Gf"
    "02_Kryptologie_L01:Grundlagen_Info/03_Kryptologie/Slides/Kryptologie_L01"
    "03_Kryptologie_L01prog:Grundlagen_Info/03_Kryptologie/Slides/Kryptologie_L01prog"
    "04_L02a_Kryptoanalyse_Caesar:Grundlagen_Info/03_Kryptologie/Slides/L02a_Kryptoanalyse_Caesar"
    "05_L02b_Kryptoanalyse_Monoalph:Grundlagen_Info/03_Kryptologie/Slides/L02b_Kryptoanalyse_Monoalph"
    "06_L02c_Kryptoanalyse_Vigenere:Grundlagen_Info/03_Kryptologie/Slides/L02c_Kryptoanalyse_Vigenere"
    "07_L02d_Kryptoanalyse_Vigenere_Kasiski:Grundlagen_Info/03_Kryptologie/Slides/L02d_Kryptoanalyse_Vigenere_Kasiski"
    "08_L02e_Kryptoanalyse_Vigenere_Friedman:Grundlagen_Info/03_Kryptologie/Slides/L02e_Kryptoanalyse_Vigenere_Friedman"
    "09_L02f_Bin_OTP:Grundlagen_Info/03_Kryptologie/Slides/L02f_Bin_OTP"
    "10_L03a_Drei_Wege_Schluesseltausch:Grundlagen_Info/03_Kryptologie/Slides/L03a_Drei_Wege_Schluesseltausch"
    "11_L03b_Diffie_Hellman_Merkle:Grundlagen_Info/03_Kryptologie/Slides/L03b_Diffie_Hellman_Merkle"
    "12_Kryptologie_L04:Grundlagen_Info/03_Kryptologie/Slides/Kryptologie_L04"
    "13_L04a_Asymmetrische_Kryptosysteme_RSA:Grundlagen_Info/03_Kryptologie/Slides/L04a_Asymmetrische_Kryptosysteme_RSA"
    "14_L04b_Digitale_Signaturen_RSA:Grundlagen_Info/03_Kryptologie/Slides/L04b_Digitale_Signaturen_RSA"
    "15_Kryptologie_L05:Grundlagen_Info/03_Kryptologie/Slides/Kryptologie_L05"
    "16_L05_Digitale_Zertifikate_PKI:Grundlagen_Info/03_Kryptologie/Slides/L05_Digitale_Zertifikate_PKI"
    "17_Appendix:Grundlagen_Info/03_Kryptologie/Slides/Appendix"
    "01_Intro:Grundlagen_Info/04_Kompression/Slides/Kompression_L01_Intro"
    "02_ShannonFano:Grundlagen_Info/04_Kompression/Slides/Kompression_L02_ShannonFano"
    "03_Huffman:Grundlagen_Info/04_Kompression/Slides/Kompression_L03_Huffman"
    "04_Arithm:Grundlagen_Info/04_Kompression/Slides/Kompression_L04_Arithm"
    "01_Intro:Grundlagen_Info/05_Datenintegritaet/Slides/01_Intro"
    "02_Fehlererkennung:Grundlagen_Info/05_Datenintegritaet/Slides/02_Fehlererkennung"
    "03_Fehlerkorrektur:Grundlagen_Info/05_Datenintegritaet/Slides/03_Fehlerkorrektur"
    "04_Kartentrick:Grundlagen_Info/05_Datenintegritaet/Slides/04_Kartentrick"
    "05_Hamming:Grundlagen_Info/05_Datenintegritaet/Slides/05_Hamming"
    "06_RAID:Grundlagen_Info/05_Datenintegritaet/Slides/06_RAID"
    "01_Intro:Grundlagen_Info/06_Datenbanken/Slides/01_Slides_Intro"
    "02_SELECT:Grundlagen_Info/06_Datenbanken/Slides/02_Slides_SELECT"
    "03_Subqueries:Grundlagen_Info/06_Datenbanken/Slides/02b_Slides_Subqueries"
    "04_JOIN:Grundlagen_Info/06_Datenbanken/Slides/03_Slides_JOIN"
    "05_DML:Grundlagen_Info/06_Datenbanken/Slides/04_Slides_DML"
    "06_Game:Grundlagen_Info/06_Datenbanken/Slides/05_Slides_Game"
    "00_Geschichte:Grundlagen_Info/07_Netzwerke/Slides/00_Netzwerke_Geschichte"
    "01_Schichtenmodell:Grundlagen_Info/07_Netzwerke/Slides/01_Schichtenmodell"
    "02_Netzzugangsschicht:Grundlagen_Info/07_Netzwerke/Slides/02_Netzzugangsschicht"
    "03_Vermittlungsschicht:Grundlagen_Info/07_Netzwerke/Slides/03_Vermittlungsschicht"
    "04_Transportschicht:Grundlagen_Info/07_Netzwerke/Slides/04_Transportschicht"
    "05_Anwendungsschicht:Grundlagen_Info/07_Netzwerke/Slides/05_Anwendungsschicht"
    "06_Chat_Sockets:Grundlagen_Info/07_Netzwerke/Slides/06_Chat_Sockets"
    "01_correlation_causation:Grundlagen_Info/10_KI_und_Algorithmen/Slides/correlation_causation"
    "02_linear_regression:Grundlagen_Info/10_KI_und_Algorithmen/Slides/linear_regression"
    "03_markov_chains:Grundlagen_Info/10_KI_und_Algorithmen/Slides/markov_chains"
    "04_markov_appendix:Grundlagen_Info/10_KI_und_Algorithmen/Slides/markov_appendix"

    # Computer und Kodierungen
    "01_WasIstInformatik:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L01_WasIstInformatik"
    "02_BasisgroessenUndStellenwert:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L02_BasisgroessenUndStellenwert"
    "03_UmrechnungUndHex:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L03_UmrechnungUndHex"
    "04_BinaerRechnenUndBits:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L04_BinaerRechnenUndBits"
    "05_ASCIIUndUTF8:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L05_ASCIIUndUTF8"
    "06_BilderUndFarben:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L06_BilderUndFarben"
    "07_DateiformateUndSpeicher:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L07_DateiformateUndSpeicher"
    "08_LogischeGatterI:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L08_LogischeGatterI"
    "09_LogischeGatterII:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L09_LogischeGatterII"
    "10_AufbauComputerI:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L10_AufbauComputerI"
    "11_AufbauComputerII:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L11_AufbauComputerII"
    "12_Betriebssystem:Grundlagen_Info/16_ComputerUndKodierungen/Slides/L12_Betriebssystem"

    # Ergänzungsfach Informatik #
    "01_complexity:EF/Complexity/complexity"
    # LaTeX
    "01_LaTeX:EF/LaTeX/Slides/Slides_0"

    # Various
    "01_Semesterplanung_Slides:Grundlagen_Info/Various/Semesterplanung_Slides.tex"
    "02_Intro_FDU:Grundlagen_Info/Various/Intro_FDU.tex"
    "01_Deskriptive_Statistik:Various/Wahlpflichtmodul Statistik/K01_Deskriptive_Statistik.tex"
)

root_dir=$(pwd)
latex_dir="${root_dir}/PDFs/"

# Remove all formerly compiled files
if [ -d "$latex_dir" ]; then
    cd "$latex_dir"
    rm -Rf *.bcf *.ist *.log *.aux *.xml *.idx *.glo *.toc *.gz *.nav *.snm *vrb *.pdf *.bbl *.blg *.lot *.lof *.gls *glg
    cd "$root_dir"
fi

# Detect OS for sed in-place flag
if [[ "$OSTYPE" == "darwin"* ]]; then
    SED_INPLACE=(-i '')
else
    SED_INPLACE=(-i)
fi

# Loop over each document class
for i in "${!classes[@]}"; do
    class="${classes[$i]}"

    if [ -n "$CLASS_FILTER" ] && [ "$class" != "$CLASS_FILTER" ]; then
        continue
    fi

    toggle="${toggles[$i]}"
    class_command="${class_commands[$i]}"
    topics_var="${class}_topics[@]"
    topics=("${!topics_var}")

    if [ ${#topics[@]} -eq 0 ]; then
        echo "::warning:: No topics defined for $class, skipping..."
        continue
    fi

    for entry in "${topics[@]}"; do
        topic="${entry%%:*}"
        input_path="${entry#*:}"
        topic_folder="$(normalize_folder_segment "$topic")" # example: "Grundlagen_Info/00_Programmieren/Skript/Skript.tex" -> "Programmieren"
        if [ "$class" = "beamer" ]; then
            # Slide decks keep their order prefix so that they sort by teaching order, e.g. "03_Huffman"
            topic_folder="$(normalize_folder_segment "$topic" keep_prefix)"
        fi
        collection_folder="$(derive_collection_folder "$input_path")" # example: "Grundlagen_Info" from "Grundlagen_Info/00_Programmieren/Skript/Skript.tex"
        # Extract LEVEL as the first directory in input_path
        LEVEL=$(echo "$input_path" | cut -d'/' -f1) # example: "Grundlagen_Info" from "Grundlagen_Info/00_Programmieren/Skript/Skript.tex"
        # Determine output directory and file names, distinguishing between book variants
        if [ "$class" = "book" ]; then
            # Check if this is the exerciseonly variant
            if echo "$class_command" | grep -q "exerciseonly"; then
                book_variant="ohne_loesungen"
                latex_dir="${root_dir}/PDFs/${LEVEL}/${topic_folder}/Skript_${book_variant}/"
                output_file="${root_dir}/output_${class}_${book_variant}_${topic_folder}.tex"
            else
                book_variant="mit_loesungen"
                latex_dir="${root_dir}/PDFs/${LEVEL}/${topic_folder}/Skript_${book_variant}/"
                output_file="${root_dir}/output_${class}_${book_variant}_${topic_folder}.tex"
            fi
        elif [ "$class" != "book" ]; then
            # Group all beamer outputs by a single generic path rule.
            if [ "$class" = "beamer" ]; then
                latex_dir="${root_dir}/PDFs/${LEVEL}/${collection_folder}/Slides/${topic_folder}/"
            else
                latex_dir="${root_dir}/PDFs/${LEVEL}/${class}/${topic_folder}/"
            fi
            output_file="${root_dir}/output_${class}_${topic_folder}.tex"
        else
            latex_dir="${root_dir}/PDFs/${LEVEL}/${topic_folder}/${class}/"
            output_file="${root_dir}/output_${class}_${topic_folder}.tex"
        fi
        mkdir -p "$latex_dir"

        # Print current values for debugging
        echo "::group::Processing entry $entry"
        echo "::notice::Processing entry: $entry"
        echo "::notice::  topic: $topic"
        echo "::notice::  input_path: $input_path"
        echo "::notice::  output_file: $output_file"
        echo "::notice::  output_dir: $latex_dir"

        cp "${root_dir}/main.tex" "$output_file"

        # Replace the document class line
        sed "${SED_INPLACE[@]}" "s/\\\\\documentclass.*{.*}/$class_command/" "$output_file"
        # Replace the document class toggle line
        sed "${SED_INPLACE[@]}" "s/\\\\\def\\\\\documentToggle{[0-9]}/\\\\def\\\\documentToggle{$toggle}/" "$output_file"
        # Replace the topic line (if present)
        sed "${SED_INPLACE[@]}" "s/\\\\newcommand{\\\\thetopic}{.*}/\\\\newcommand{\\\\thetopic}{$topic}/" "$output_file"
        # Uncomment the necessary input line
        sed "${SED_INPLACE[@]}" "s|[[:space:]]*%*[[:space:]]*\\\\input{$input_path}|\\\\input{$input_path}|" "$output_file"

        # Determine expected PDF name and target path for target folder existence check
        pdf_name="$(basename "$output_file" .tex).pdf"
        if [ "$class" = "book" ]; then
            target_pdf_path="${LEVEL}/${topic_folder}/Skript_${book_variant}/$pdf_name"
        elif [ "$class" = "beamer" ]; then
            target_pdf_path="${LEVEL}/${collection_folder}/Slides/${topic_folder}/$pdf_name"
        else
            target_pdf_path="${LEVEL}/${class}/${topic_folder}/$pdf_name"
        fi

        # Only build if the topic's input_path matches a changed file or PDF is missing in target folder
        should_build_topic "$input_path" "$target_pdf_path" || continue

        # Create a temporary directory for biber
        mkdir -p ~/tmp_exec
        export TMPDIR=~/tmp_exec

        # Compile for all article classes: lualatex -> biber -> makeglossaries -> lualatex -> lualatex (even if no citations or glossaries are used)
        echo "::notice::  step 1: lualatex"
        lualatex -synctex=1 -interaction=nonstopmode -output-directory="$latex_dir" "$output_file" | grep -E "^(!|l\.)" || true

        echo "::notice::  step 2: biber"
        biber --input-directory="$latex_dir" --output-directory="$latex_dir" "$(basename "$output_file" .tex)"

        echo "::notice::  step 3: makeglossaries"
        makeglossaries -d "$latex_dir" "$(basename "$output_file" .tex)" || true

        echo "::notice::  step 4: lualatex"
        lualatex -synctex=1 -interaction=nonstopmode -output-directory="$latex_dir" "$output_file" | grep -E "^(!|l\.)" || true

        echo "::notice::  step 5: lualatex"
        lualatex -synctex=1 -output-directory="$latex_dir" "$output_file" | grep -E "^(!|l\.)|Warning" || true

        # Compress final PDF
        # MAXDPI=200
        # pdf_input="${latex_dir}$(basename "$output_file" .tex).pdf"
        # pdf_tmp="${latex_dir}$(basename "$output_file" .tex)_compressed.pdf"

        # echo "::notice::  step 6: compress PDF"
        # gs -sDEVICE=pdfwrite \
        #    -dCompatibilityLevel=1.4 \
        #    -dDownsampleColorImages=true -dColorImageResolution="$MAXDPI" \
        #    -dDownsampleGrayImages=true  -dGrayImageResolution="$MAXDPI" \
        #    -dDownsampleMonoImages=true  -dMonoImageResolution="$((MAXDPI*2))" \
        #    -dNOPAUSE -dBATCH -dQUIET \
        #    -sOutputFile="$pdf_tmp" \
        #    "$pdf_input" || echo "::warning::PDF compression failed, keeping original."

        # mv "$pdf_tmp" "$pdf_input" 2>/dev/null || true

        # Check for LaTeX errors in the log file
        log_file="${latex_dir}$(basename "$output_file" .tex).log"
        if grep -q '^!' "$log_file"; then
            echo "::error::LaTeX error detected in $input_path. Aborting."
            # Write error message and all lines starting with '!' from the log file to last_failed_file.txt
            {
                echo "LaTeX error detected in $input_path"
                echo "----------------------------------------"
                cat "$log_file"
            } >"$root_dir/last_failed_file.txt"
            exit 1
        fi

        # Clean up intermediate .tex file
        rm "$output_file"

        # Remove all aux files (but keep log files and PDFs)
        if [ -d "$latex_dir" ]; then
            cd "$latex_dir"
            rm -Rf *.bcf *.ist *.aux *.xml *.idx *.glo *.toc *.gz *.nav *.snm *vrb *.bbl *.blg *.lot *.lof *.gls *glg
            cd "$root_dir"
        fi

        # Remove any folders in the root directory starting with luatex*
        find "$root_dir" -maxdepth 1 -type d -name 'luatex*' -exec rm -rf {} +

        # Copy all files and folders from PDFs to local server
        if [[ "$OSTYPE" != *darwin* ]]; then
            mkdir -p /home/leetex/PDFs
            rsync -av --chmod=ugo=rwX "${root_dir}/PDFs/" /home/leetex/PDFs/

            if [ $? -ne 0 ]; then
                echo "::error::rsync failed. Aborting."
                exit 1
            fi
        fi

        echo "::endgroup::"
    done
done

if [ -n "$CLASS_FILTER" ]; then
    echo "::notice::Compilation complete for document class: $CLASS_FILTER"
else
    echo "::notice::Compilation of all document types complete."
fi
