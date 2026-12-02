# docbuild

Markdown to dated PDF, HTML preview, beamer deck and editable PowerPoint — shared between
projects that keep their documents as Markdown in the tree.

It exists because the same `render.sh` had been copied into three project directories and had
started to drift: the engine was identical, only the document list and the output directory
differed. Here the engine is the package and the difference is a per-project `docbuild.conf`.

Everything runs locally: pandoc, xelatex, inkscape, python-pptx, LibreOffice. **No network calls** — some of
the projects using this hold sensitive or unpublished material, and rendering must never be the
thing that sends a document somewhere.

## Using it in a project

```sh
git clone <this repo> ~/docbuild
~/docbuild/install.sh /path/to/project render.sh
$EDITOR /path/to/project/docbuild.conf
```

`install.sh` writes a wrapper into the project and, if there is none, a `docbuild.conf`
skeleton. From then on the project is driven from inside itself:

```sh
cd /path/to/project
./render.sh                 # HTML preview of the default documents
./render.sh --all --pdf     # a named fileset, as dated PDFs
```

Add `build-deck.sh` to the `install.sh` line for a project that has a slide deck — and
`build-slides.sh` or `build-pptx.sh` only for one that wants the beamer or pandoc renderings.

The wrapper finds the package in `$DOCBUILD`, then `.docbuild/` in the project, then
`~/docbuild` — so the package can be cloned once per machine, or vendored per project, without
the project's own scripts changing.

## What a project declares

`docbuild.conf` is sourced shell, but should stay declarative — see `docbuild.conf.example`.
It names where output goes and which documents matter:

```sh
DOC_ABOUT="Example project — design notes"
PDF_OUTDIR="Output/pdf"

fileset_default() { echo "Output/Design_Note.md"; }
fileset_all()     { find "$PROJECT/Output" -maxdepth 1 -name '*.md' | sort; }
```

Every `fileset_<name>` function becomes a `--<name>` flag, so the second one above is
`./render.sh --all`. A project that keeps its PDFs out of the tree sets `PDF_OUTDIR=""`.

## Titles

A document's title reaches the PDF properties and the HTML `<title>`. By default each document
takes its **own first `# heading`**, falling back to its path only if it has none — so a document
that names itself needs no configuration. `DOC_TITLE` overrides it where a project wants something
else, and applies to every document a single invocation renders, which suits a single-document
project.

The title is passed to pandoc as `title-meta` and `pagetitle` rather than as `title`. Those reach
the document properties without pandoc also rendering a title block above the document's own
heading, which is what produced a stray path on the first page of every PDF before. Note the title
is not part of the content hash, so use `--force` after changing `DOC_TITLE`.

## Dated filenames, and why they do not multiply

Output carries the build date — `Output_Design_Note_20260903.pdf` — so successive
builds sit side by side and the reader can tell which version they were sent.

Left alone, that turns every rebuild into a new file whose date means "this is when the script
last ran". So an output is rebuilt **only when its sources have changed**, tracked by SHA-256 in
a `.build-manifest` beside the output. Rebuild everything nonetheless with `--force` — which is
what to use after editing the LaTeX preamble or upgrading pandoc, since the hash deliberately
covers the sources and not the toolchain.

A deck's sources include every diagram, because a diagram edit changes the deck without touching
any Markdown.

The first run against a directory that already holds output has no manifest to consult. Rather
than rebuild everything once to learn what is current, it accepts an existing dated file whose
mtime is newer than every source — the claim "this was built from these sources". That heuristic
applies only where there is no manifest entry; after that the comparison is by content.

A build also **removes the dated files it supersedes**. The date is there so a reader can tell
which version they were sent, which argues for naming the file, not for keeping every one: an
older PDF beside the current one sorts right next to it and is exactly as easy to attach to an
email. `--keep-old` retains them.

Pruning is driven by the manifest and is deliberately narrow. A stem with no manifest entry is
left alone — without an entry there is nothing to call those files superseded *against*, and
guessing from mtime is how you delete the wrong one — and an entry whose recorded file has gone
missing prunes nothing. Keys carry the extension, so a `.pptx` entry never prunes a `.pdf` of
the same name. It runs after the whole fileset rather than per document, so a run that rebuilt
nothing still clears what earlier runs left, including for documents not named on the command
line.

That narrowness left one case uncovered. Pruning only ever reasons about keys it still knows, so
**renaming or deleting a document left its PDF and its manifest entry behind indefinitely** and
nothing noticed. Comparing the filesets against the directory is not enough to fix it: deck PDFs
are built into the same directory by `build-slides.sh` and belong to no fileset, so "in no
fileset" reads equally as "somebody else's output" and as "left over".

So the manifest records a **fourth field, the sources an entry was built from**, and an entry is
an orphan when the caller no longer claims its key *and* every recorded source is gone.
`--prune-only` reports orphans; `--prune-orphans` removes them and drops their entries. Removal
is opt-in because an orphan is a judgement about provenance rather than a fact about dates: the
source is gone, so nothing can rebuild the file to compare, and what sits in the directory may be
the last copy of a document somebody withdrew on purpose. An entry carrying no recorded source —
written before the field existed — is reported as such and never acted on; one build fills it in,
without a rebuild, because a content hit already proves which source it came from.

A document the conf still lists but whose file has gone is *not* an orphan: the fileset claims
the key, so the build reports the missing source instead. The stale thing there is the conf.

## Slides

The deck builders read one Markdown file that carries both the deck and what
to say over it:

```markdown
# Part 2 — Architecture

## 6 — Cluster    ·    F1

**On slide**
- four CVA6 cores behind one coherence unit

**Notes**
Say why four and not eight: it is the width Culsans supports unmodified.
```

`**On slide**` becomes the frame, `**Notes**` becomes the speaker notes, and the `· F1` suffix
inserts `docs/diagrams/F1-*.svg` as a full-bleed frame after the slide that first refers to it.

The two older builders differ in what they do with the diagrams. The beamer PDF embeds them as vector
art. The PowerPoint build **redraws them as native shapes** — rect, line, polygon and text each
become a real PowerPoint object — so a house template can restyle them. `lib/svg2pptx.py` covers
the SVG subset the diagrams use and raises on anything else, so an unsupported construct fails
the build rather than silently vanishing from the slide.

Code excerpts are **syntax-coloured** by all three deck builders when the fence names a language
(```` ```c ````). pandoc knows a few hundred; for one it does not (an ISA's assembly, an MLIR
dialect) put a KDE syntax definition in a directory and name it in `SLIDES_SYNTAX_DIR`, and a
fence tagged with the definition's lowercased `name` picks it up. `SLIDES_HIGHLIGHT_STYLE` picks
the palette (pandoc's `--highlight-style`, default `pygments`). In the PowerPoint build each token
stays its own run with its own colour and weight, at the size the code box is fitted to.
`build-deck.sh` colours the code on the slides and sets code in the speaker notes plain, among
the prose.

### The default: `build-deck.sh`

`build-deck.sh` is the deck builder to use. It reads the same source as the two older builders
below and renders it the other way round: **the `.pptx` is the
master and the PDFs are exported from it** by LibreOffice, so the PowerPoint file and the PDF are
one rendering and cannot differ. `lib/deck.py` lays out every slide itself with one style kit — a
part kicker over the title, an accent rule, a footer with the slide number, coloured part
dividers, native tables, code in a shaded box, the diagrams as native shapes — instead of handing
the slide to pandoc's pptx writer. pandoc still parses the Markdown, so inline syntax means what
it means everywhere else.

Nothing is left to autofit. Each text box is sized from the metrics of the font that will render
it, with exact line spacing: the body takes the largest size from 24 pt down to 11 pt at which the
slide fits, a long list of short items goes to two columns when that reads larger, table columns
are sized to their text, and speaker notes are fitted to the notes page. A slide or a page of
notes that does not fit at the floor is reported. The text face is **Calibri**, measured through
its metric clone **Carlito** (`fonts-crosextra-carlito`), which is also what LibreOffice draws
with; `doctor.sh` fails without it, because the measured layout would no longer be the one drawn.

Its outputs replace the older builders', under the same names and in the same places:
`<name>_YYYYMMDD.pdf` and `<name>_notes_YYYYMMDD.pdf` (one notes page per slide) in
`PDF_OUTDIR`, `<name>_YYYYMMDD.pptx` in `PPTX_OUTDIR`, so `sendable.sh` circulates them with no
change to `sendable_map`. Set `DECK_OUTDIR` to keep all three in one directory of their own
instead, to compare with a beamer build for instance; `sendable.sh` then looks there first. The
cache entries are tagged with the engine, so a beamer PDF built from the same source is never
taken for this one — but running an older builder does overwrite these outputs.

## Circulating a document

Build names are for the tools: `docs_cluster-plan_20261023.pdf` says which Markdown file it came
from, which is right inside the project and wrong in an attachment. `sendable.sh` copies the
current build out under a name a recipient can read.

```sh
./sendable.sh           # copy each mapped document, remove the copies it supersedes
./sendable.sh --list    # show what would happen, change nothing
./sendable.sh --keep-old
```

```sh
SENDABLE_DIR="$HOME"
sendable_map() {
  echo "docs_cluster-plan.pdf  myproject-cluster-plan"
}
```

Three things worth knowing.

**The mapping is written out, not derived.** The useful name is rarely a transform of the file
name — `docs_work-computer-todo` wants to go out as `work-todo`, and no rule produces that.

**The date is the build's, not today's.** It comes from the manifest, so a document that has not
changed keeps the date it last changed. Same principle the dated build names rest on: the stamp
says when the content changed, not when someone ran a tool.

**The map is an allowlist.** A document absent from it is never copied out, which matters when a
project holds something that must not circulate — it cannot leave by this route even by accident.

Superseded copies are removed, for the reason the build directory prunes its own. The destination
is usually a home directory rather than a build directory, so the glob that finds them is exact —
`<name>-YYYY-MM-DD.pdf` and nothing else, which leaves a `myproject-plan-notes-for-alice.pdf`
sitting beside it alone.

## Diagrams

`build-diagrams.sh` renders Graphviz sources to the SVG the other builders consume. Source and
output sit side by side in `DIAGRAMS_DIR` — `F1-cluster.dot` renders to `F1-cluster.svg` — and
**both are committed**.

```sh
./build-diagrams.sh            # render what is missing or older than its source
./build-diagrams.sh --check    # render nothing, fail if any SVG is stale — for CI
./build-diagrams.sh --force    # re-render everything
```

Committing a build product needs a reason. Here it is that four consumers want a rendered figure
and only one of them can run Graphviz: the beamer deck embeds it as vector art, `build-pptx.sh`
redraws it as native PowerPoint shapes, a Markdown PDF includes it, and a Git host displays it in
a README. `--check` is what keeps the committed copy honest — the same arrangement as a generated
source file with a staleness gate, and it fails for the same reason: because someone edited the
source and did not re-render.

### Why Graphviz rather than a diagram editor

A text source is diffable, reviewable in a pull request, and greppable — the last of which matters
more than it sounds. A project that gates what it publishes by searching its own files for
forbidden terms gets no protection at all from a compressed editor format, because the search
skips binary files. A diagram is as capable of carrying a confidential name as a paragraph is.

Graphviz specifically, over the text-sourced alternatives:

- **It is one small C dependency.** No Node, no JVM, no headless browser, and nothing downloaded
  at build time. These tools make no network calls by design, and a renderer that fetches a
  browser to draw a box would undo that.
- **Its output already fits `lib/svg2pptx.py`.** With `node [shape=box]` a Graphviz SVG uses only
  `g`, `path`, `polygon`, `text` and `title`, all of which that converter handles, so diagrams
  reach PowerPoint as editable shapes rather than flat images.
- **Layout is automatic.** Hand-authored SVG is perfectly good source and reads well, but every
  edit means recomputing coordinates, which is what stops diagrams being kept current.

The cost is that you do not control placement precisely. For a figure where exact position carries
meaning — an address map drawn to scale, say — generate the SVG from whatever already holds those
numbers instead, or write TikZ and accept that it renders only into the PDF.

### The subset check, and why it fails early

Graphviz defaults to `<ellipse>` nodes, which `svg2pptx.py` rejects. Left alone, that surfaces as
a failed PowerPoint build days after the diagram looked correct in every other output. So the
renderer validates its own output against the element set the converter accepts and fails
immediately, naming the fix. Keep the list in `build-diagrams.sh` in step with the element walk in
`lib/svg2pptx.py`.

## LaTeX

Some projects keep LaTeX as the master rather than Markdown — a directory of documents sharing
one style file. `build-latex.sh` builds those on the same terms:

```sh
./build-latex.sh                 # every document in LATEX_DIR
./build-latex.sh Report_Alpha.tex  # just one
```

Every `.tex` declaring a `\documentclass` is a document; the rest are includes, so editing the
shared style rebuilds all of them and editing one document rebuilds only that one. The engine
runs three times by default, since `longtable` column widths need a third pass to settle, and the
intermediate files go to a scratch directory so the tree keeps only sources and PDFs.

Output follows the source name — `Report_Alpha.tex` gives `Report_Alpha.pdf` — rather than taking a
date stamp, because a LaTeX deliverable is usually cited by a name that has to stay put.
`LATEX_STAMP=date` opts into the dated names instead.

With `LATEX_FOLIO_CHECK` set, each built PDF is checked for text that has run into the bottom
margin. That is the silent failure of a `longtable` row too tall for the space left on the page:
it is not split, it runs over the folio, and LaTeX reports nothing. The check reports the file
and the page numbers; `--strict` makes it fail the build.

## Checking a machine

```sh
./doctor.sh            # check what this project uses, then build a test PDF
./doctor.sh --all      # every tool group, used or not
./doctor.sh --quick    # static checks only
```

`doctor.sh` checks for each tool the project uses (judged from `docbuild.conf` and the wrappers
the project has), the minimum version where one matters, the LaTeX packages the preamble and
pandoc's template load, and the DejaVu fonts. It exits non-zero on anything missing.

The floors are the oldest versions the scripts work with, each tied to the feature that sets it:
**pandoc 2.19** for `--embed-resources`, **inkscape 1.0** for its `-o`/`--export-type` syntax.

A version number is not proof, which is why the check ends with a **test render**: a small
document with a table and a box-drawing block, through the real `colwidths.lua` and
`header.tex`. pandoc 3.5 clears the version floor and still failed every build until
`colwidths.lua` stopped passing a `Cell` to `stringify`. Only running the filter shows that.

## Layout

| | |
|---|---|
| `render.sh` | documents: HTML preview, dated PDF |
| `build-deck.sh` | the deck: a designed `.pptx`, and its PDFs (with and without notes) exported from it |
| `build-slides.sh` | the deck as beamer PDFs, two variants — the older rendering |
| `build-pptx.sh` | the deck through pandoc's pptx writer — the older rendering |
| `build-latex.sh` | LaTeX documents sharing a style file |
| `build-diagrams.sh` | Graphviz sources to SVG, with a staleness and subset check |
| `sendable.sh` | copy the current build out under a name fit to send |
| `doctor.sh` | check the tools, versions, LaTeX packages and fonts, then do a test render |
| `install.sh` | put wrappers into a project |
| `lib/project.sh` | find and load `docbuild.conf` |
| `lib/build-cache.sh` | the content-hash manifest |
| `lib/svg2pptx.py` | SVG to native PowerPoint shapes |
| `lib/deck.py` | the slide layout engine and style kit behind `build-deck.sh` |
| `lib/folio_check.py` | find text that has overrun into the bottom margin |
| `assets/` | LaTeX preamble, HTML style, table-width filter, wrapper template |

## Licence

Copyright 2026 Benoît Dupont de Dinechin

Licensed under the Apache License, Version 2.0 (`Apache-2.0`) — see [LICENSE](LICENSE).
You may not use these files except in compliance with the License. A copy is at
<https://www.apache.org/licenses/LICENSE-2.0>.
