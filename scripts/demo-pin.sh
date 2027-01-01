#!/bin/sh
# The digest of the demo's image, as demo.sh and demo.ps1 name it.
#
#   scripts/demo-pin.sh check            both name the same one, and the registry has it for
#                                        x86-64 and Arm (demo-image.yml, on every change)
#   scripts/demo-pin.sh set <sha256:..>  writes a new one into both
#
# A new image comes out of a merge to main or of a release: set its digest here in a change
# of its own, and then put the two scripts on the download page. Until then people get the
# image before it, which works as it did.
set -eu
cd "$(dirname "$0")/.."
REPO=ghcr.io/xogtatech/artio-demo
# The demo's own alone: demo.sh names a second image by digest (SMALL).
pin() { grep -oE '(REPO|repo)@sha256:[0-9a-f]{64}' "$1" | cut -d@ -f2; }
case ${1:-} in
  check)
    a=$(pin demo.sh); b=$(pin demo.ps1)
    [ "$(printf '%s\n' "$a" | wc -l)" -eq 1 ] && [ -n "$a" ] || { echo "demo.sh has to name one digest"; exit 1; }
    [ "$a" = "$b" ] || { echo "demo.sh names $a and demo.ps1 $b"; exit 1; }
    has=$(docker buildx imagetools inspect "$REPO@$a") || { echo "$REPO has no $a"; exit 1; }
    for arch in linux/amd64 linux/arm64; do
      printf '%s\n' "$has" | grep -q "$arch" || { echo "$a is not there for $arch"; exit 1; }
    done
    echo "demo.sh and demo.ps1: $REPO@$a" ;;
  set)
    printf '%s\n' "${2:-}" | grep -qxE 'sha256:[0-9a-f]{64}' || { echo "usage: $0 set sha256:<64 hex digits>"; exit 1; }
    for f in demo.sh demo.ps1; do
      sed "s/\([Rr][Ee][Pp][Oo]\)@sha256:[0-9a-f]\{64\}/\1@$2/" "$f" > "$f.new" && cat "$f.new" > "$f" && rm "$f.new"
    done
    "$0" check ;;
  *) echo "usage: $0 check | set <digest>"; exit 1 ;;
esac
