#!/usr/bin/env bash
# Tests scripts/publish-release.sh against stand-ins for gh, docker and
# cosign that keep a release, its assets, image tags, signatures and
# attestations in a directory and log every call that would change them.
#
#   - a published release identical to the build: success, nothing written
#   - a published release that differs in any asset's bytes, in its set of
#     assets, in an image digest, a signature or an attestation: failure
#     that asks for a new release, nothing written
#   - a re-run on a published release interrupted at every call in turn
#     (the build identical, and differing): nothing written, every public
#     artefact byte for byte as it was
#   - a new tag, and a draft left by a failed run: drafted, attached,
#     promoted, signed, attested, checked, then published
#
# Run: bash scripts/test-publish-release.sh (from anywhere).

set -euo pipefail
export LC_ALL=C

here=$(cd "$(dirname "$0")" && pwd)
# PUBLISH_SCRIPT runs the tests against another version of the publisher.
script=${PUBLISH_SCRIPT:-$here/publish-release.sh}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0

# ---- stand-ins ------------------------------------------------------------
bin="$work/bin"
mkdir -p "$bin"

# Every stand-in call counts; the FAIL_AT'th fails as if the run were cut
# off there.
cat > "$bin/_count" <<'EOF'
n=$(( $(cat "$WORLD/calls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$WORLD/calls"
if [ -n "${FAIL_AT:-}" ] && [ "$n" -ge "$FAIL_AT" ]; then echo "interrupted at call $n" >&2; exit 143; fi
EOF

cat > "$bin/gh" <<'EOF'
#!/usr/bin/env bash
set -eu
. "$(dirname "$0")/_count"
page() { while [ $# -gt 0 ]; do [ "$1" != --notes-file ] || cp "$2" "$WORLD/page"; shift; done; }
[ "$1" = release ] || { echo "gh $*: not faked" >&2; exit 2; }
op=$2; shift 2
case $op in
  view)
    [ -f "$WORLD/release/state" ] || { echo "release not found" >&2; exit 1; }
    cat "$WORLD/release/state" ;;
  download)
    [ -f "$WORLD/release/state" ] || { echo "release not found" >&2; exit 1; }
    dir=$3; mkdir -p "$dir"; cp "$WORLD/release/assets/"* "$dir/" ;;
  create)
    echo "gh release create $*" >> "$WORLD/writes"; page "$@"
    mkdir -p "$WORLD/release/assets"; echo draft > "$WORLD/release/state" ;;
  edit)
    echo "gh release edit $*" >> "$WORLD/writes"; page "$@"
    case " $* " in *" --draft=false "*) echo published > "$WORLD/release/state" ;; esac ;;
  upload)
    echo "gh release upload $*" >> "$WORLD/writes"
    shift
    for f in "$@"; do case $f in --*) ;; *) cp "$f" "$WORLD/release/assets/" ;; esac; done ;;
  *) echo "gh release $op: not faked" >&2; exit 2 ;;
esac
EOF

cat > "$bin/docker" <<'EOF'
#!/usr/bin/env bash
set -eu
. "$(dirname "$0")/_count"
key() { printf '%s' "$1" | tr '/:@' '___'; }
[ "$1 $2" = "buildx imagetools" ] || { echo "docker $*: not faked" >&2; exit 2; }
case $3 in
  inspect)
    f="$WORLD/tags/$(key "$4")"
    [ -f "$f" ] || { echo "$4: not found" >&2; exit 1; }
    printf '{"digest":"%s"}\n' "$(cat "$f")" ;;
  create)
    echo "docker buildx imagetools create ${*:4}" >> "$WORLD/writes"
    while [ $# -gt 0 ]; do [ "$1" = -t ] && ref=$2; shift; done
    mkdir -p "$WORLD/tags"; cp "$WORLD/promotes-to/$(key "$ref")" "$WORLD/tags/$(key "$ref")" ;;
  *) echo "docker buildx imagetools $3: not faked" >&2; exit 2 ;;
esac
EOF

cat > "$bin/cosign" <<'EOF'
#!/usr/bin/env bash
set -eu
. "$(dirname "$0")/_count"
op=$1; shift
ref=; for a in "$@"; do case $a in *@sha256:*) ref=$a ;; esac; done
d=${ref#*@}
case $op in
  verify) [ -f "$WORLD/signed/$d" ] ;;
  verify-attestation) [ -f "$WORLD/attested/$d" ] ;;
  sign) echo "cosign sign $ref" >> "$WORLD/writes"; mkdir -p "$WORLD/signed"; touch "$WORLD/signed/$d" ;;
  attest) echo "cosign attest $ref" >> "$WORLD/writes"; mkdir -p "$WORLD/attested"; touch "$WORLD/attested/$d" ;;
  *) echo "cosign $op: not faked" >&2; exit 2 ;;
esac
EOF
chmod +x "$bin/gh" "$bin/docker" "$bin/cosign"

# ---- fixtures -------------------------------------------------------------
TO=1.4.0.1.0.0.0-1
D_MASTER=sha256:$(printf master | sha256sum | cut -d' ' -f1)
D_AGENT=sha256:$(printf agent | sha256sum | cut -d' ' -f1)
key() { printf '%s' "$1" | tr '/:@' '___'; }

# The assembled drop, as the assemble job leaves it.
make_drop() {
  local d=$1
  mkdir -p "$d/release"
  printf 'estate archive\n' > "$d/release/xogta-source-1.0.0.0-1.tar.gz"
  printf 'dr jar\n' > "$d/release/artio-dr-1.4.0.1.0.0.0-1.jar"
  printf '# Components\n' > "$d/release/COMPONENTS.md"
  jq -n --arg m "$D_MASTER" --arg a "$D_AGENT" '{images: [
    {repository: "ghcr.io/xogtatech/artio-orchestra-master", source: {digest: "sha256:src-m"}, platform: {digest: $m}},
    {repository: "ghcr.io/xogtatech/artio-orchestra-agent", source: {digest: "sha256:src-a"}, platform: {digest: $a}}]}' \
    > "$d/release/images.json"
  (cd "$d/release" && sha256sum -- *) > "$d/release-assets.sha256"
}

# The world as a finished run leaves it: release published with the drop,
# both platform tags at their digests, signed and attested.
publish_world() {
  local w=$1 drop=$2
  mkdir -p "$w/release/assets" "$w/tags" "$w/signed" "$w/attested" "$w/promotes-to"
  echo published > "$w/release/state"
  cp "$drop/release/"* "$w/release/assets/"
  local name digest
  while read -r name digest; do
    echo "$digest" > "$w/tags/$(key "ghcr.io/xogtatech/$name:$TO")"
    echo "$digest" > "$w/promotes-to/$(key "ghcr.io/xogtatech/$name:$TO")"
    touch "$w/signed/$digest" "$w/attested/$digest"
  done <<PAIRS
artio-orchestra-master $D_MASTER
artio-orchestra-agent $D_AGENT
PAIRS
}

# Nothing but a tag: promotion will land at the planned digests.
empty_world() {
  local w=$1
  mkdir -p "$w/promotes-to"
  echo "$D_MASTER" > "$w/promotes-to/$(key "ghcr.io/xogtatech/artio-orchestra-master:$TO")"
  echo "$D_AGENT" > "$w/promotes-to/$(key "ghcr.io/xogtatech/artio-orchestra-agent:$TO")"
}

# Everything public: the release's state and assets, image tags, signatures
# and attestations (not the bookkeeping).
public_state() {
  (cd "$1" && find release tags signed attested -type f 2>/dev/null | sort | while read -r f; do
    printf '%s %s\n' "$(sha256sum "$f" | cut -d' ' -f1)" "$f"; done)
}

# run <world> <drop> [FAIL_AT]: runs the publisher; its output in $work/out,
# its exit status in $rc.
run() {
  rm -f "$1/calls"
  rc=0
  (cd "$work" && PATH="$bin:$PATH" WORLD="$1" FAIL_AT="${3:-}" TAG=v1.0.0 PLATFORM=1.0.0.0-1 TO="$TO" \
    IDENTITY=https://github.com/x/artio/.github/workflows/platform-release.yml@refs/tags/v1.0.0 \
    DIST="$2" RUNNER_TEMP="$1/tmp" GITHUB_STEP_SUMMARY="$1/summary" \
    bash "$script") > "$work/out" 2>&1 || rc=$?
}

ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; sed 's/^/     | /' "$work/out"; fails=$((fails + 1)); }

# A published release checked against <drop>: <want rc 0|1>, nothing
# written, every public artefact unchanged, and on failure the message that
# asks for a new release.
published_case() {
  local name=$1 drop=$2 want=$3 w="$work/w-$1"
  mkdir -p "$w/tmp"
  publish_world "$w" "$work/drop"
  [ -z "${4:-}" ] || "$4" "$w"
  local before; before=$(public_state "$w")
  run "$w" "$drop"
  if [ -s "$w/writes" ]; then bad "$name: wrote to a published release: $(tr '\n' ';' < "$w/writes")"; return; fi
  [ "$(public_state "$w")" = "$before" ] || { bad "$name: public artefacts changed"; return; }
  if [ "$want" = 0 ]; then
    if [ "$rc" != 0 ] || ! grep -F 'identical to this build; nothing to do' "$work/out" > /dev/null; then
      bad "$name: expected a verified no-op (rc $rc)"; return
    fi
  else
    if [ "$rc" = 0 ] || ! grep -F 'A published release is never changed' "$work/out" > /dev/null; then
      bad "$name: expected a failure asking for a new release (rc $rc)"; return
    fi
  fi
  ok "$name"
}

make_drop "$work/drop"

# ---- published: verify only ----------------------------------------------
published_case published-identical "$work/drop" 0

cp -R "$work/drop" "$work/drop-bytes"
printf 'estate archive, rebuilt differently\n' > "$work/drop-bytes/release/xogta-source-1.0.0.0-1.tar.gz"
(cd "$work/drop-bytes/release" && sha256sum -- *) > "$work/drop-bytes/release-assets.sha256"
published_case published-asset-bytes-differ "$work/drop-bytes" 1

cp -R "$work/drop" "$work/drop-extra"
printf 'new\n' > "$work/drop-extra/release/extra.txt"
(cd "$work/drop-extra/release" && sha256sum -- *) > "$work/drop-extra/release-assets.sha256"
published_case published-build-has-an-extra-asset "$work/drop-extra" 1

cp -R "$work/drop" "$work/drop-fewer"
rm "$work/drop-fewer/release/artio-dr-1.4.0.1.0.0.0-1.jar"
(cd "$work/drop-fewer/release" && sha256sum -- *) > "$work/drop-fewer/release-assets.sha256"
published_case published-build-lacks-an-asset "$work/drop-fewer" 1

moved_tag() { echo sha256:elsewhere > "$1/tags/$(key "ghcr.io/xogtatech/artio-orchestra-agent:$TO")"; }
published_case published-image-tag-elsewhere "$work/drop" 1 moved_tag

unsigned() { rm "$1/signed/$D_MASTER"; }
published_case published-image-unsigned "$work/drop" 1 unsigned

unattested() { rm "$1/attested/$D_AGENT"; }
published_case published-image-unattested "$work/drop" 1 unattested

# ---- published: a re-run cut off at every call ----------------------------
for drop in drop drop-bytes; do
  w="$work/w-interrupt-$drop"; mkdir -p "$w/tmp"
  publish_world "$w" "$work/drop"
  before=$(public_state "$w")
  run "$w" "$work/$drop"; total=$(cat "$w/calls")
  bad_at=
  for n in $(seq 1 "$total"); do
    rm -f "$w/writes"
    run "$w" "$work/$drop" "$n"
    if [ -s "$w/writes" ] || [ "$(public_state "$w")" != "$before" ]; then bad_at="$bad_at $n"; fi
    [ "$rc" != 0 ] || bad_at="$bad_at $n(rc0)"
  done
  if [ -z "$bad_at" ]; then ok "published-interrupted-at-each-of-$total-calls ($drop)"
  else bad "published-interrupted ($drop): changed or succeeded when cut off at call$bad_at"; fi
done

# ---- new tag and draft: drafted, promoted, checked, published -------------
# A release needs notes of its own.
mkdir -p "$work/release-notes"
printf '### New\n\nA text.\n' > "$work/release-notes/v1.0.0.md"
for start in none draft; do
  w="$work/w-$start"; mkdir -p "$w/tmp"
  empty_world "$w"
  if [ "$start" = draft ]; then
    # A failed run left a draft with one asset from an older build.
    mkdir -p "$w/release/assets"; echo draft > "$w/release/state"
    printf 'older\n' > "$w/release/assets/xogta-source-1.0.0.0-1.tar.gz"
  fi
  run "$w" "$work/drop"
  if [ "$rc" = 0 ] && [ "$(cat "$w/release/state")" = published ] &&
     [ "$(grep -c '^cosign sign' "$w/writes")" = 2 ] && [ "$(grep -c '^cosign attest' "$w/writes")" = 2 ] &&
     (cd "$w/release/assets" && sha256sum -c --strict "$work/drop/release-assets.sha256" > /dev/null); then
    ok "$start: drafted, promoted, signed, attested, checked and published"
  else bad "$start: not published as built (rc $rc)"; fi
done

# The release page: the notes first and then the matrix, in the draft already;
# and nothing at all without notes, or while they have an open place.
for start in none draft; do
  w="$work/w-notes-$start"; mkdir -p "$w/tmp"
  empty_world "$w"
  if [ "$start" = draft ]; then mkdir -p "$w/release/assets"; echo draft > "$w/release/state"; fi
  run "$w" "$work/drop"
  if [ "$rc" = 0 ] && [ "$(cat "$w/release/state")" = published ] &&
     [ "$(cat "$w/page")" = "$(printf '### New\n\nA text.\n\n# Components')" ] &&
     [ "$(grep -c -e --notes-file "$w/writes")" = 1 ] && head -1 "$w/writes" | grep -e --notes-file > /dev/null; then
    ok "$start: the notes and then the matrix, from the draft on"
  else bad "$start: the page is not the notes and the matrix (rc $rc)"; fi
done
w="$work/w-notes-open"; mkdir -p "$w/tmp"
empty_world "$w"
printf 'Nights: @@NIGHTS@@\n' > "$work/release-notes/v1.0.0.md"
run "$w" "$work/drop"
if [ "$rc" != 0 ] && [ ! -s "$w/writes" ] && grep -F 'open place' "$work/out" > /dev/null; then
  ok "notes with an open place: stopped, nothing written"
else bad "notes with an open place: not stopped (rc $rc)"; fi
for notes in none empty; do
  w="$work/w-notes-$notes-there"; mkdir -p "$w/tmp"
  empty_world "$w"
  rm -f "$work/release-notes/v1.0.0.md"
  [ "$notes" = none ] || : > "$work/release-notes/v1.0.0.md"
  run "$w" "$work/drop"
  if [ "$rc" != 0 ] && [ ! -s "$w/writes" ] && grep -F 'there is no release-notes/v1.0.0.md' "$work/out" > /dev/null; then
    ok "notes: $notes: stopped, nothing written"
  else bad "notes: $notes: not stopped (rc $rc)"; fi
done
printf '### New\n\nA text.\n' > "$work/release-notes/v1.0.0.md"

# A draft whose asset cannot be replaced stays a draft.
w="$work/w-draft-stuck"; mkdir -p "$w/tmp"
empty_world "$w"
mkdir -p "$w/release/assets"; echo draft > "$w/release/state"
printf 'stray\n' > "$w/release/assets/stray.txt"
run "$w" "$work/drop"
if [ "$rc" != 0 ] && [ "$(cat "$w/release/state")" = draft ]; then ok "draft-with-a-stray-asset: stays a draft"
else bad "draft-with-a-stray-asset: published or succeeded (rc $rc)"; fi

echo
if [ "$fails" -gt 0 ]; then echo "$fails failed"; exit 1; fi
echo "all passed"
