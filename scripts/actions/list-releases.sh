#!/usr/bin/env bash
# action: list-releases - print the published artifacts from RELEASES.list
#
#   ./rvocs.sh --list-releases                  # all targets
#   ./rvocs.sh --target amd --list-releases    # one target (amd = therock)
#   ./rvocs.sh --target tenstorrent --list-releases
#
# Output is grouped by target (tt-host / tt-stack / therock). Inside a target,
# rows are grouped by host architecture (riscv64 first, then x86_64) and sorted
# newest-first inside each (target, arch) group. An ARCH column is printed and
# the newest version of each (target, arch) group carries the latest marker.
#
# usage: bash scripts/actions/list-releases.sh [target ...]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"

WANTED="${1:-$ALL_TARGETS}"
show_all=0
case " $WANTED " in
  *" all "*|*" rvocs "*) show_all=1 ;;
esac

if [ ! -f "$RELEASES_FILE" ]; then
  die "release list not found: $RELEASES_FILE"
fi

TAB="$(printf '\t')"
found=0
for t in $ALL_TARGETS; do
  if [ "$t" = rvocs ]; then continue; fi
  if [ "$show_all" != 1 ]; then
    case " $WANTED " in *" $t "*) ;; *) continue ;; esac
  fi

  has_rows=0
  for a in riscv64 x86_64; do
    rows=$(release_rows_for_arch "$t" "$a" | sort -t "$TAB" -k1,1Vr)
    if [ -n "$rows" ]; then has_rows=1; fi
  done
  if [ "$has_rows" != 1 ]; then continue; fi
  found=1

  printf '\033[1m%s\033[0m\n' "$t"
  {
    printf 'VERSION\tARCH\tARTIFACT\tDIGEST\tNOTE\n'
    for a in riscv64 x86_64; do
      arows=$(release_rows_for_arch "$t" "$a" | sort -t "$TAB" -k1,1Vr)
      if [ -z "$arows" ]; then continue; fi
      latest=$(printf '%s\n' "$arows" | head -n 1 | cut -f1)
      while IFS=$'\t' read -r ver art dg; do
        if [ -z "$ver" ]; then continue; fi
        note=""
        if [ "$ver" = "$latest" ]; then note="latest"; fi
        printf '%s\t%s\t%s\t%s\t%s\n' "$ver" "$a" "$art" "${dg:--}" "$note"
      done <<< "$arows"
    done
  } | render_tsv | sed 's/^/  /'
  echo
done

if [ "$found" != 1 ]; then
  warn "no published artifacts for: $WANTED"
  echo "  add a line at the top of the target + architecture block in $RELEASES_FILE"
  exit 1
fi

echo "Download the newest artifact for this host:"
echo "  ./rvocs.sh --target <target> --arch $(arch_short "$ARCH") --download"
echo "  ./rvocs.sh --download <full docker tag>      # pull one explicit image"
