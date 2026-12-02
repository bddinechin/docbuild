#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Benoît Dupont de Dinechin
# SPDX-License-Identifier: Apache-2.0
# build-deck.sh — build a designed deck: one PowerPoint file, and the PDFs exported from it.
#
#   build-deck.sh                -> <name>_YYYYMMDD.pptx, .pdf and _notes_YYYYMMDD.pdf
#   build-deck.sh -o DIR         one output directory for all three
#   build-deck.sh --force        rebuild even where the sources are unchanged
#   build-deck.sh --keep-old     keep the dated outputs this build supersedes
#   build-deck.sh --project DIR
#
# Same source as build-slides.sh and build-pptx.sh -- the slide-content Markdown named by
# SLIDES_SRC -- rendered the other way round. The .pptx is the master: lib/deck.py lays out every
# slide with one style kit, sizing each text box from the metrics of the font that will render
# it, and LibreOffice exports the PDF and the speaker-notes PDF from that file. There is one
# rendering, so the PDF and the PowerPoint cannot drift apart, and nothing is left to autofit.
#
# This is the default deck builder. Its outputs replace those of the two builders it supersedes,
# under the same names and in the same places: the PDFs in PDF_OUTDIR, the .pptx in PPTX_OUTDIR,
# so sendable.sh and anything else that reads those manifests picks them up unchanged. Set
# DECK_OUTDIR to keep all three apart instead -- to compare with a beamer build, say; sendable.sh
# looks there first when it is set. build-slides.sh and build-pptx.sh remain for a project that
# wants beamer typography, but a build with them overwrites these outputs, and the reverse.
#
# Needs pandoc (to parse), python3 with python-pptx and Pillow (to lay out), LibreOffice (to
# export), and the Carlito font, Calibri's metric clone, so that the measured layout is the one
# LibreOffice draws. See doctor.sh.

set -euo pipefail
PKG="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
source "$PKG/lib/project.sh"
source "$PKG/lib/build-cache.sh"

PROJECT_DIR="$PWD"
args=("$@"); for i in "${!args[@]}"; do
  [[ "${args[$i]}" == "--project" ]] && PROJECT_DIR="${args[$((i+1))]}"
done
project_load "$PROJECT_DIR"

OUTDIR=""; FORCE=0; KEEP_OLD=0
while (( $# )); do
  case "$1" in
    --force)    FORCE=1 ;;
    --keep-old) KEEP_OLD=1 ;;
    --project)  shift ;;
    -o)         shift; OUTDIR="$1" ;;
    -h|--help)  sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)          echo "build-deck.sh: unknown argument $1" >&2; exit 2 ;;
  esac; shift
done

if [[ -z "${SLIDES_SRC:-}" ]]; then
  echo "build-deck.sh: this project has no slide deck — docbuild.conf sets no SLIDES_SRC." >&2
  exit 1
fi
SRC="$PROJECT/$SLIDES_SRC"
DIAGRAMS="$PROJECT/${DIAGRAMS_DIR:-docs/diagrams}"
NAME="${SLIDES_NAME:-slides}"
abs () { [[ "$1" == /* ]] && printf '%s\n' "$1" || printf '%s\n' "$PROJECT/$1"; }
if [[ -n "$OUTDIR" ]]; then
  PDF_DIR="$OUTDIR"; PPTX_DIR="$OUTDIR"
elif [[ -n "${DECK_OUTDIR:-}" ]]; then
  PDF_DIR="$(abs "$DECK_OUTDIR")"; PPTX_DIR="$PDF_DIR"
else
  PDF_DIR="$(project_pdf_outdir)"; PPTX_DIR="$(abs "${PPTX_OUTDIR:-docs/pptx}")"
fi
command -v pandoc >/dev/null || { echo "build-deck.sh: pandoc not installed" >&2; exit 1; }
(cd / && python3 -c 'import pptx, PIL') 2>/dev/null \
  || { echo "build-deck.sh: python-pptx not installed (pip install python-pptx)" >&2; exit 1; }
SOFFICE="$(command -v soffice || command -v libreoffice || true)"
[[ -n "$SOFFICE" ]] || { echo "build-deck.sh: LibreOffice (soffice) not installed" >&2; exit 1; }

mkdir -p "$PDF_DIR" "$PPTX_DIR"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
STAMP="$(date +%Y%m%d)"

SOURCES=("$SRC")
if [[ -d "$DIAGRAMS" ]]; then
  while IFS= read -r f; do SOURCES+=("$f"); done \
    < <(find "$DIAGRAMS" -maxdepth 1 -name '[DF][0-9]*.svg' | sort)
fi
# Code-block grammars colour the code, so an edit to one is an edit to the deck.
SYNDIR=""
if [[ -n "${SLIDES_SYNTAX_DIR:-}" ]]; then
  SYNDIR="$(abs "$SLIDES_SYNTAX_DIR")"
  [[ -d "$SYNDIR" ]] || { echo "build-deck.sh: SLIDES_SYNTAX_DIR $SYNDIR is not a directory" >&2; exit 1; }
  while IFS= read -r f; do SOURCES+=("$f"); done \
    < <(find "$SYNDIR" -maxdepth 1 -name '*.xml' | sort)
fi
# The hash is tagged with the engine. The keys are the ones build-slides.sh and build-pptx.sh
# use, so without the tag their output from the same source would read as current here, and the
# beamer PDF would be kept as if it were this one.
HASH="$(printf '%s build-deck %s\n' "$(cache_hash "${SOURCES[@]}")" "${SLIDES_HIGHLIGHT_STYLE:-}" \
  | sha256sum | cut -d' ' -f1)"
# The three outputs are made together; all three must be current to skip.
if (( ! FORCE )); then
  cache_init "$PPTX_DIR"
  if have="$(cache_current "$NAME.pptx" "$HASH" "$PPTX_DIR")"; then
    cache_init "$PDF_DIR"
    if cache_current "$NAME.pdf" "$HASH" "$PDF_DIR" >/dev/null \
       && cache_current "${NAME}_notes.pdf" "$HASH" "$PDF_DIR" >/dev/null; then
      printf '  %-46s == %s\n' "$NAME" "$have"
      exit 0
    fi
  fi
fi

PPTX="${NAME}_$STAMP.pptx"
DECK_TITLE="${SLIDES_TITLE:-$NAME}" DECK_SUBTITLE="${SLIDES_SUBTITLE:-}" \
DECK_AUTHOR="${SLIDES_AUTHOR:-}" DECK_DATE="${SLIDES_DATE:-$(date +'%B %Y')}" \
DECK_SYNTAX_DIR="$SYNDIR" DECK_HIGHLIGHT_STYLE="${SLIDES_HIGHLIGHT_STYLE:-}" \
  python3 "$PKG/lib/deck.py" "$SRC" "$TMP/$PPTX" "$DIAGRAMS"

# LibreOffice gets a profile of its own: a desktop session holding the default profile would
# otherwise swallow the conversion request and exit 0 with nothing written.
#
# The notes PDF is the same export with two PDF filter settings on, and they are set in a second
# profile rather than passed on the command line. A JSON filter option after `pdf:` is read only
# from LibreOffice 7.4; 7.3 ignores it without a word and exports the slides, so the "notes" PDF
# came out a copy of the slide PDF. The profile's settings are read by every version.
mkdir -p "$TMP/notes-profile/user"
cat > "$TMP/notes-profile/user/registrymodifications.xcu" <<'XCU'
<?xml version="1.0" encoding="UTF-8"?>
<oor:items xmlns:oor="http://openoffice.org/2001/registry" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
<item oor:path="/org.openoffice.Office.Common/Filter/PDF/Export"><prop oor:name="ExportNotesPages" oor:op="fuse"><value>true</value></prop></item>
<item oor:path="/org.openoffice.Office.Common/Filter/PDF/Export"><prop oor:name="ExportOnlyNotesPages" oor:op="fuse"><value>true</value></prop></item>
</oor:items>
XCU
export_pdf () {  # $1 = profile directory, $2 = output name
  local dir="$TMP/out$RANDOM"
  mkdir -p "$dir"
  "$SOFFICE" -env:UserInstallation="file://$1" --headless \
    --convert-to pdf --outdir "$dir" "$TMP/$PPTX" >"$TMP/soffice.log" 2>&1 || true
  if [[ ! -s "$dir/${PPTX%.pptx}.pdf" ]]; then
    echo "build-deck.sh: LibreOffice export failed:" >&2; sed 's/^/  /' "$TMP/soffice.log" >&2
    exit 1
  fi
  mv "$dir/${PPTX%.pptx}.pdf" "$PDF_DIR/$2"
}
export_pdf "$TMP/profile" "${NAME}_$STAMP.pdf"
export_pdf "$TMP/notes-profile" "${NAME}_notes_$STAMP.pdf"
# A notes page is portrait and a slide landscape, so a notes PDF whose first page is landscape is
# the slides again: refuse it rather than circulate it.
if command -v pdfinfo >/dev/null; then
  read -r w h < <(pdfinfo "$PDF_DIR/${NAME}_notes_$STAMP.pdf" | awk '/^Page size/ {print $3, $5; exit}')
  if [[ -n "${w:-}" ]] && awk -v w="$w" -v h="$h" 'BEGIN { exit !(w > h) }'; then
    echo "build-deck.sh: LibreOffice exported slides, not notes pages, for the notes PDF" >&2
    rm -f "$PDF_DIR/${NAME}_notes_$STAMP.pdf"; exit 1
  fi
fi
mv "$TMP/$PPTX" "$PPTX_DIR/$PPTX"

# Two manifests when the directories differ, one when they are the same: record and prune each
# directory against its own.
cache_init "$PPTX_DIR"
cache_record "$NAME.pptx" "$HASH" "$PPTX" "$SLIDES_SRC"
(( KEEP_OLD )) || [[ "$PPTX_DIR" == "$PDF_DIR" ]] || cache_prune "$PPTX_DIR"
cache_init "$PDF_DIR"
cache_record "$NAME.pdf" "$HASH" "${NAME}_$STAMP.pdf" "$SLIDES_SRC"
cache_record "${NAME}_notes.pdf" "$HASH" "${NAME}_notes_$STAMP.pdf" "$SLIDES_SRC"
printf '  %-46s -> file://%s\n' "$PPTX" "$PPTX_DIR/$PPTX" \
  "${NAME}_$STAMP.pdf" "$PDF_DIR/${NAME}_$STAMP.pdf" \
  "${NAME}_notes_$STAMP.pdf" "$PDF_DIR/${NAME}_notes_$STAMP.pdf"
(( KEEP_OLD )) || cache_prune "$PDF_DIR"
