#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

usage() {
  cat <<'EOF'
Usage:
  ./build-papers-pdf.sh [--engine <name>] [--out-dir <dir>] [file1.md file2.md ...]

Examples:
  ./build-papers-pdf.sh
  ./build-papers-pdf.sh --engine wkhtmltopdf
  ./build-papers-pdf.sh --out-dir out
  ./build-papers-pdf.sh platform-overview.md olap-improvements.md

Behavior:
  - Builds PDF files from markdown sources via pandoc.
  - If no files are passed, all *.md files in this directory are built.
  - Engine detection prefers non-LaTeX engines first.
  - You can force an engine via --engine or PANDOC_PDF_ENGINE.
EOF
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: required command not found: $1" >&2
    exit 1
  fi
}

pick_engine() {
  local candidate
  for candidate in weasyprint wkhtmltopdf prince xelatex lualatex pdflatex tectonic pandoc; do
    if command -v "$candidate" >/dev/null 2>&1; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

ENGINE="${PANDOC_PDF_ENGINE:-}"
OUT_DIR=""
FILES=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --engine)
      if [[ $# -lt 2 ]]; then
        echo "error: --engine requires a value" >&2
        exit 1
      fi
      ENGINE="$2"
      shift 2
      ;;
    --out-dir)
      if [[ $# -lt 2 ]]; then
        echo "error: --out-dir requires a value" >&2
        exit 1
      fi
      OUT_DIR="$2"
      shift 2
      ;;
    --)
      shift
      while [[ $# -gt 0 ]]; do
        FILES+=("$1")
        shift
      done
      ;;
    *)
      FILES+=("$1")
      shift
      ;;
  esac
done

require_cmd pandoc

if [[ -z "$ENGINE" ]]; then
  if ! ENGINE="$(pick_engine)"; then
    echo "error: no supported PDF engine found." >&2
    echo "hint: install one of weasyprint, wkhtmltopdf, prince, pandoc, xelatex, lualatex, pdflatex, or tectonic." >&2
    exit 1
  fi
fi

require_cmd "$ENGINE"

if [[ -z "$OUT_DIR" ]]; then
  OUT_DIR="$SCRIPT_DIR"
else
  mkdir -p "$OUT_DIR"
fi

if [[ ${#FILES[@]} -eq 0 ]]; then
  while IFS= read -r md_file; do
    FILES+=("$md_file")
  done < <(find "$SCRIPT_DIR" -maxdepth 1 -type f -name "*.md" -print | sort)
fi

if [[ ${#FILES[@]} -eq 0 ]]; then
  echo "error: no markdown files found to build" >&2
  exit 1
fi

echo "Using pandoc PDF engine: $ENGINE"

failures=0

for file in "${FILES[@]}"; do
  if [[ ! -f "$file" ]]; then
    if [[ -f "$SCRIPT_DIR/$file" ]]; then
      file="$SCRIPT_DIR/$file"
    else
      echo "skip: file not found: $file" >&2
      failures=$((failures + 1))
      continue
    fi
  fi

  case "$file" in
    *.md) ;;
    *)
      echo "skip: not a markdown file: $file" >&2
      failures=$((failures + 1))
      continue
      ;;
  esac

  base_name="$(basename "$file" .md)"
  output_pdf="$OUT_DIR/$base_name.pdf"

  echo "Building $output_pdf from $file"
  pandoc "$file" \
    --standalone \
    --pdf-engine="$ENGINE" \
    -o "$output_pdf"
done

if [[ $failures -ne 0 ]]; then
  echo "completed with $failures failure(s)" >&2
  exit 1
fi

echo "all requested PDFs built successfully"
