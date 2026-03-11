#!/usr/bin/env bash
# chunk_markdown.sh — chunk all markdown files in a directory at H2 level,
#                     discarding semantically thin sections, saving each chunk
#                     as a separate file.
#
# Usage:
#   ./chunk_markdown.sh <dir> [--min-words N] [--out-dir DIR]
#
# Defaults:
#   min-words = 20
#   out-dir   = <dir>/chunks

set -euo pipefail

# ── argument parsing ──────────────────────────────────────────────────────────
INPUT_DIR=""
MIN_WORDS=20
OUT_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --min-words) MIN_WORDS="$2"; shift 2 ;;
    --out-dir)   OUT_DIR="$2";   shift 2 ;;
    -*)          echo "Unknown option: $1" >&2; exit 1 ;;
    *)           INPUT_DIR="$1"; shift ;;
  esac
done

if [[ -z "$INPUT_DIR" ]]; then
  echo "Usage: $0 <directory> [--min-words N] [--out-dir DIR]" >&2
  exit 1
fi

if [[ ! -d "$INPUT_DIR" ]]; then
  echo "Directory not found: $INPUT_DIR" >&2
  exit 1
fi

if [[ -z "$OUT_DIR" ]]; then
  OUT_DIR="${INPUT_DIR}/chunks"
fi

mkdir -p "$OUT_DIR"

# ── low-value heading patterns (case-insensitive) ─────────────────────────────
LOW_VALUE_HEADINGS="^(see also|references?|notes?|footnotes?|appendix|changelog|license|credits?|acknowledgements?|table of contents?|toc|contents?|index|navigation|nav|breadcrumbs?|related links?)$"

# ── process each markdown file ────────────────────────────────────────────────
shopt -s nullglob
MD_FILES=("$INPUT_DIR"/*.md)

if [[ ${#MD_FILES[@]} -eq 0 ]]; then
  echo "No .md files found in: $INPUT_DIR" >&2
  exit 1
fi

TOTAL_KEPT=0
TOTAL_DISCARDED=0

for FILE in "${MD_FILES[@]}"; do
  STEM=$(basename "$FILE" .md)

  # pass 1: split into raw chunk records separated by ---CHUNK---
  # pass 2: classify and write files
  awk '
    /^## / {
      if (chunk != "") print chunk
      print "---CHUNK---"
      chunk = $0 "\n"
      next
    }
    { chunk = chunk $0 "\n" }
    END { if (chunk != "") print chunk }
  ' "$FILE" \
  | awk \
      -v min_words="$MIN_WORDS" \
      -v low_val_re="$LOW_VALUE_HEADINGS" \
      -v source="$FILE" \
      -v stem="$STEM" \
      -v out_dir="$OUT_DIR" \
  '
  # ── helpers ────────────────────────────────────────────────────────────────
  function word_count(s,   n, arr) {
    n = split(s, arr, /[ \t\n]+/)
    if (n == 1 && arr[1] == "") return 0
    return n
  }

  function strip_markup(s,   result) {
    result = s
    gsub(/```[^`]*```/, "", result)
    gsub(/`[^`]+`/, "", result)
    gsub(/!\[[^\]]*\]\([^)]*\)/, "", result)
    gsub(/\[[^\]]*\]\([^)]*\)/, "", result)
    gsub(/[-_*]{3,}/, "", result)
    gsub(/^[ \t]*[-*+] /, "", result)
    return result
  }

  function ltrim(s) { sub(/^[ \t\n]+/, "", s); return s }
  function rtrim(s) { sub(/[ \t\n]+$/, "", s); return s }
  function trim(s)  { return ltrim(rtrim(s)) }

  function heading_text(h,   t) {
    t = h; sub(/^##[ \t]+/, "", t); return trim(t)
  }

  function slugify(s,   r) {
    r = tolower(s)
    gsub(/^##[ \t]+/, "", r)
    gsub(/[^a-z0-9]+/, "-", r)
    gsub(/^-+|-+$/, "", r)
    if (r == "") r = "preamble"
    return r
  }

  function is_low_value(heading, body,   htxt, wc, prose_wc) {
    htxt = heading_text(heading)
    wc   = word_count(heading " " body)
    if (wc < min_words) return 1
    if (tolower(htxt) ~ low_val_re && word_count(body) < 50) return 1
    prose_wc = word_count(strip_markup(body))
    if (prose_wc < 10) return 1
    return 0
  }

  # ── accumulate chunks ──────────────────────────────────────────────────────
  BEGIN { chunk_count = 0; in_chunk = 0; current_heading = "(preamble)"; current_body = "" }

  /^---CHUNK---$/ {
    if (in_chunk) {
      headings[chunk_count] = current_heading
      bodies[chunk_count]   = trim(current_body)
      chunk_count++
    }
    in_chunk = 1; current_heading = "(preamble)"; current_body = ""
    next
  }

  in_chunk && /^## / { current_heading = $0; next }
  in_chunk            { current_body = current_body $0 "\n" }

  END {
    if (in_chunk) {
      headings[chunk_count] = current_heading
      bodies[chunk_count]   = trim(current_body)
      chunk_count++
    }

    v_count = 0; d_count = 0
    for (i = 0; i < chunk_count; i++) {
      if (is_low_value(headings[i], bodies[i])) {
        d_heads[d_count] = headings[i]; d_count++
      } else {
        v_heads[v_count] = headings[i]
        v_bodies[v_count] = bodies[i]
        v_count++
      }
    }

    print "  " source "  →  " v_count " chunks  (" d_count " discarded)"

    for (i = 0; i < v_count; i++) {
      slug  = slugify(v_heads[i])
      fname = out_dir "/" stem "__" sprintf("%02d", i+1) "--" slug ".md"
      wc    = word_count(v_heads[i] " " v_bodies[i])

      if (v_heads[i] != "(preamble)") {
        print v_heads[i] "\n\n" v_bodies[i] > fname
      } else {
        print v_bodies[i] > fname
      }
      close(fname)

      print "    [" sprintf("%02d", i+1) "] " fname "  (" wc " words)"
    }

    if (d_count > 0) {
      print "    discarded:"
      for (i = 0; i < d_count; i++)
        print "      - " d_heads[i]
    }
  }
  '
done

echo ""
echo "Done. Chunks written to: $OUT_DIR"
