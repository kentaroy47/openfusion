#!/usr/bin/env bash
# =============================================================================
# audit_public_release.sh — Strict Pre-Publish NDA / Commercial-EULA / DRC Gate
#   Scans BOTH the working tree AND full git commit history (`git log --all`)
#   and exits NON-ZERO if ANY foundry-NDA, proprietary cell name, process-flavor
#   marker (LP/LVT/HVT/RVT/GP/SVT/ULVT/SLVT), 65 nm DRC / multi-cut / FlexPA /
#   FlexDR_init / FlexGC / frAccess code, internal path, codename, or commercial
#   EDA EULA-restricted tool identifier is found.
# =============================================================================
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "=== OpenFusion Public-Release NDA/EULA/DRC Audit: $REPO_ROOT ==="

# 1. Verify no runtime/PDK scratch directories are tracked by git
if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  TRACKED_SCRATCH=$(git -C "$REPO_ROOT" ls-files 'work/*' '*/work/*' 'pdk/*' '*/pdk/*' 2>/dev/null || true)
  if [[ -n "$TRACKED_SCRATCH" ]]; then
    echo "FAIL: Runtime work/ or pdk/ files are tracked in git:"
    echo "$TRACKED_SCRATCH"
    exit 1
  fi
fi

# 2. Check no stray binary/build/cache/proprietary files exist outside gitignored work/ and pdk/
BAD_FILES=$(find "$REPO_ROOT" \
  \( -path '*/.git' -o -path '*/work' -o -path '*/pdk' \) -prune -o \
  \( -name "*.pyc" -o -name "__pycache__" -o -name "*.odb" -o -name "*.spef" \
     -o -name "*.gds" -o -name "*.oas" -o -name "*.db" -o -name "*.ndm" \
     -o -name "*.lib" -o -name "*.lef" -o -name "*.tlef" -o -name "*.def" \
     -o -name "*.tf" -o -name "*.itf" -o -name "*.nxtgrd" -o -name "*.qrc" \
     -o -name "*.tluplus" -o -name "*.svf" -o -name "*.rules" \) -print 2>/dev/null || true)
if [[ -n "$BAD_FILES" ]]; then
  echo "FAIL: Forbidden binary/build/proprietary files detected:"
  echo "$BAD_FILES"
  exit 1
fi

# 3. Case-insensitive forbidden pattern (NDA, foundry DRC, multi-cut PA, internal paths, commercial EULA)
FORBIDDEN_ICASE='ts65|tsmc|tcbn65|2204TSMC|CLN65|CKLNQ|CKBD|D0LVT|\b[A-Z0-9]+D[0-9]+(LVT|HVT|RVT)\b|CMPE42|DFCNQ|G\.4:M1|VIA1\.R\.|M1\.S\.[0-9]|MIXED_SCHEME|/share/|/ylab/data|/home/ylab|yoshioka|icl038|ycl0192|openlava|\bm192\b|TS65_ICC2|synopsys|cadence|siemens|mentor|\bicc2\b|icc2_shell|pt_shell|fm_shell|dc_shell|lc_shell|PrimeTime|PrimePower|Calibre|Formality|StarRC|tluplus|DesignWare|Fusion.?Compiler|IC.?Compiler|Design.?Compiler|innovus|genus|tempus|quantus|Voltus|Pegasus|RedHawk|sky130_public_bench|phase.?3[ab]|openroad_p3b|openroad_t1|\bt1v[0-9]\b|\bcarbon\b|\bts16\b|tsumiki|FlexPA|FlexDR_init|FlexGC|frAccess|OF_DRT_FAT_VIA|OF_DRT_ECO_PURITY|OF_DRT_M1_MINCUT|OF_DRT_M1_FAT_EXT|OF_DRT_M1_MINSTEP|OF_DRT_1CUT|MINIMUMCUT|\bMINCUT\b|\bMINSTEP\b|2-cut|4-cut|multi-?cut|fat.?via|BEOL.?DRC|foundry.?BEOL|foundry.?signoff.?BEOL|65\s*-?\s*nm\s+LP|65lp|65gp|\bn65\b|1p[0-9]m|LP[-_/ ](LVT|HVT|RVT|CMOS)|1,173|4,009|2,953|6,553|6,894|1,414|4,614|-0\.1425|-0\.152|-1\.136|-1\.233'

# 4. Case-sensitive forbidden process-flavor tokens
FORBIDDEN_CASE='\bLP\b|\bGP\b|\bLVT\b|\bHVT\b|\bRVT\b|\bSVT\b|\bULVT\b|\bSLVT\b'

HITS_ICASE=$(grep -rnE -i "$FORBIDDEN_ICASE" "$REPO_ROOT" \
  --exclude="audit_public_release.sh" \
  --exclude="test_release_suite.py" \
  --exclude-dir=".git" \
  --exclude-dir="work" \
  --exclude-dir="pdk" \
  --exclude="*.png" 2>/dev/null || true)

if [[ -n "$HITS_ICASE" ]]; then
  echo "FAIL: Forbidden proprietary/NDA/DRC/internal references found in working tree:"
  echo "$HITS_ICASE"
  exit 1
fi

HITS_CASE=$(grep -rnE "$FORBIDDEN_CASE" "$REPO_ROOT" \
  --exclude="audit_public_release.sh" \
  --exclude="test_release_suite.py" \
  --exclude-dir=".git" \
  --exclude-dir="work" \
  --exclude-dir="pdk" \
  --exclude="*.png" 2>/dev/null || true)

if [[ -n "$HITS_CASE" ]]; then
  echo "FAIL: Forbidden process-flavor token (LP/GP/LVT/HVT/RVT/SVT/ULVT/SLVT) found in working tree:"
  echo "$HITS_CASE"
  exit 1
fi

# 5. Full git commit history check (guards against leaking scrubbed content in parent commits!)
if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  HIST_ICASE=$(git -C "$REPO_ROOT" log --all --format='%s%n%b' -p -- . ':!scripts/audit_public_release.sh' ':!tests/test_release_suite.py' ':!*.png' \
    | grep -nE -i "$FORBIDDEN_ICASE" | head -n 20 || true)
  if [[ -n "$HIST_ICASE" ]]; then
    echo "FAIL: Forbidden references detected in git commit history (must squash via clean orphan branch!):"
    echo "$HIST_ICASE"
    exit 1
  fi
  HIST_CASE=$(git -C "$REPO_ROOT" log --all --format='%s%n%b' -p -- . ':!scripts/audit_public_release.sh' ':!tests/test_release_suite.py' ':!*.png' \
    | grep -nE "$FORBIDDEN_CASE" | head -n 20 || true)
  if [[ -n "$HIST_CASE" ]]; then
    echo "FAIL: Forbidden process-flavor tokens detected in git commit history:"
    echo "$HIST_CASE"
    exit 1
  fi
fi

FILE_CNT=$(find "$REPO_ROOT" \( -path '*/.git' -o -path '*/work' -o -path '*/pdk' \) -prune -o -type f -print | wc -l)
echo "PASS: Zero proprietary PDK, 65nm DRC/multi-cut, process-flavor (LP/Vt), internal path, or commercial-EULA hits across $FILE_CNT files and full git history!"
