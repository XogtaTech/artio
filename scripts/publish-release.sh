#!/usr/bin/env bash
# Publishes an assembled platform drop as the GitHub release of its tag, or,
# when that tag's release is already published, checks it against the drop
# and changes nothing. platform-release.yml's publish job runs it;
# scripts/test-publish-release.sh runs it against stand-ins for gh, docker
# and cosign.
#
#   none       the release is created as a draft, the assets are uploaded to
#              it, each image is promoted from its planned source digest to
#              its planned platform digest and signed and attested, and only
#              when every image and every asset downloaded back from the
#              release is what was assembled is it taken out of draft
#   draft      a draft left by a failed run: the same steps, to the same
#              result
#   published  verify only. Every asset is downloaded and compared byte for
#              byte, and the set of names too; each image's platform tag must
#              name the planned digest, signed and attested by this workflow.
#              Identical: nothing to do. Any difference: an error that names
#              it; a published release is never changed, so a different drop
#              is a new release (the next build number, or a service pack).
#              Nothing is uploaded, promoted, signed or edited either way.
#
# Environment: TAG (v1.0.0), PLATFORM (1.0.0.0-1), TO (the images' platform
# tag), IDENTITY (this workflow's signing identity), DIST (the assembled drop:
# release/ and release-assets.sha256; default dist), NOTES (this release's
# notes; default release-notes/<TAG>.md; without them nothing is published),
# and RUNNER_TEMP and GITHUB_STEP_SUMMARY when set.

set -euo pipefail
export LC_ALL=C

: "${TAG:?}" "${PLATFORM:?}" "${TO:?}" "${IDENTITY:?}"
DIST=${DIST:-dist}
NOTES=${NOTES:-release-notes/$TAG.md}
TMP=${RUNNER_TEMP:-$(mktemp -d)}
SUMMARY=${GITHUB_STEP_SUMMARY:-/dev/null}
PROMOTION=https://xogtatech.com/artio/platform-promotion/v1
ISSUER=https://token.actions.githubusercontent.com

note() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }

# none, draft or published. Only a release that is not there is "none": any
# other failure to look stops here rather than make a second draft.
release_state() {
  local err="$TMP/view.err"
  if gh release view "$TAG" --json isDraft --jq 'if .isDraft then "draft" else "published" end' 2> "$err"; then :
  elif grep -i 'not found' "$err" > /dev/null; then echo none
  else cat "$err" >&2; return 1
  fi
}

# Every difference between the release as it stands and the drop, one per
# line on stdout; nothing printed means identical. Reads only.
differences() {
  local image repo want got
  jq -c '.images[]' "$DIST/release/images.json" > "$TMP/images"
  while read -r image; do
    repo=$(printf '%s' "$image" | jq -r .repository)
    want=$(printf '%s' "$image" | jq -r .platform.digest)
    if ! got=$(docker buildx imagetools inspect "$repo:$TO" --format '{{json .Manifest}}' 2> /dev/null | jq -r .digest); then
      echo "image $repo:$TO: cannot be read"; continue
    fi
    if [ "$got" != "$want" ]; then
      echo "image $repo:$TO is $got, this build's is $want"; continue
    fi
    cosign verify "$repo@$want" --certificate-oidc-issuer "$ISSUER" \
      --certificate-identity "$IDENTITY" > /dev/null 2>&1 ||
      echo "image $repo@$want: no signature by $IDENTITY"
    cosign verify-attestation "$repo@$want" --type "$PROMOTION" \
      --certificate-oidc-issuer "$ISSUER" --certificate-identity "$IDENTITY" > /dev/null 2>&1 ||
      echo "image $repo@$want: no promotion attestation by $IDENTITY"
  done < "$TMP/images"

  local on="$TMP/published"
  rm -rf "$on"; mkdir -p "$on"
  if ! gh release download "$TAG" --dir "$on" > /dev/null 2>&1; then
    echo "assets: the release's assets cannot be downloaded"; return 0
  fi
  find "$on" -maxdepth 1 -type f -exec basename {} \; | sort > "$TMP/on-release"
  awk '{ print $2 }' "$DIST/release-assets.sha256" | sort > "$TMP/built"
  comm -23 "$TMP/built" "$TMP/on-release" | sed 's/^/asset missing from the release: /'
  comm -13 "$TMP/built" "$TMP/on-release" | sed 's/^/asset on the release that this build does not have: /'
  local sum name
  while read -r sum name; do
    [ -f "$on/$name" ] || continue
    [ "$(sha256sum "$on/$name" | cut -d' ' -f1)" = "$sum" ] || echo "asset $name: its bytes differ from this build's"
  done < "$DIST/release-assets.sha256"
}

verify_published() {
  note "$TAG is published: verify only, nothing on it is changed"
  differences > "$TMP/differences"
  if [ ! -s "$TMP/differences" ]; then
    note "release $TAG: every asset and both images are identical to this build; nothing to do"
    return 0
  fi
  while read -r d; do echo "::error::$d"; done < "$TMP/differences"
  {
    echo "### $TAG is published and differs from this build"
    echo
    sed 's/^/- /' "$TMP/differences"
  } >> "$SUMMARY"
  echo "::error::$TAG is published and was left exactly as it is. A published release is never changed: release this build as a new one, with the next build number (scripts/platform.py prepare) or a service pack."
  return 1
}

# What the release page says: this release's own notes, and the matrix below.
# No notes, or an open place in them (@@), stops the release.
release_page() {
  if [ ! -s "$NOTES" ]; then
    echo "::error::there is no $NOTES: write what this release changes, cures and asks of whoever upgrades" >&2; return 1
  fi
  if grep -n '@@' "$NOTES" >&2; then
    echo "::error::$NOTES still has an open place (@@)" >&2; return 1
  fi
  cat "$NOTES"; echo
  cat "$DIST/release/COMPONENTS.md"
}

draft_and_attach() {
  release_page > "$TMP/page.md" || return 1
  case $1 in
    none) gh release create "$TAG" --draft --verify-tag --title "Artio $TAG" --notes-file "$TMP/page.md" ;;
    draft) gh release edit "$TAG" --title "Artio $TAG" --notes-file "$TMP/page.md" ;;
  esac
  gh release upload "$TAG" "$DIST"/release/* --clobber
  note "release $TAG: $1 before this run, assets attached to the draft"
}

# Each image is promoted from the digest the plan verified, never from a tag,
# and must come out at the digest the plan computed. Signed and attested
# once: a retry finds them and goes on.
promote() {
  local image repo src want got
  jq -c '.images[]' "$DIST/release/images.json" > "$TMP/images"
  while read -r image; do
    repo=$(printf '%s' "$image" | jq -r .repository)
    src=$(printf '%s' "$image" | jq -r .source.digest)
    want=$(printf '%s' "$image" | jq -r .platform.digest)
    docker buildx imagetools create \
      --annotation "index:org.opencontainers.image.version=$TO" \
      --annotation "index:io.xogtatech.artio.platform=$PLATFORM" \
      --annotation "index:io.xogtatech.artio.platform.tag=$TAG" \
      -t "$repo:$TO" "$repo@$src"
    got=$(docker buildx imagetools inspect "$repo:$TO" --format '{{json .Manifest}}' | jq -r .digest)
    [ "$got" = "$want" ] || { echo "::error::$repo:$TO is $got, the plan computed $want"; return 1; }
    if cosign verify "$repo@$want" --certificate-oidc-issuer "$ISSUER" \
        --certificate-identity "$IDENTITY" > /dev/null 2>&1; then
      echo "$repo@$want: already signed by this release's workflow"
    else
      cosign sign --yes "$repo@$want"
    fi
    printf '%s' "$image" | jq --arg platform "$PLATFORM" --arg tag "$TAG" --arg commit "${GITHUB_SHA:-}" \
      '{platform: $platform, platformTag: $tag, umbrellaCommit: $commit, source: .source, promoted: .platform}' > "$TMP/predicate.json"
    if cosign verify-attestation "$repo@$want" --type "$PROMOTION" \
        --certificate-oidc-issuer "$ISSUER" --certificate-identity "$IDENTITY" > /dev/null 2>&1; then
      echo "$repo@$want: already attested by this release's workflow"
    else
      cosign attest --yes --type "$PROMOTION" --predicate "$TMP/predicate.json" "$repo@$want"
    fi
    note "promoted $repo@$src to $repo:$TO @ $want (signed, attested)"
  done < "$TMP/images"
}

# The draft is published only when it is exactly what was built.
check_and_publish() {
  differences > "$TMP/differences"
  if [ -s "$TMP/differences" ]; then
    while read -r d; do echo "::error::$d"; done < "$TMP/differences"
    echo "::error::$TAG stays a draft: it is not what this run built"
    return 1
  fi
  note "release $TAG: both images and $(wc -l < "$DIST/release-assets.sha256" | tr -d ' ') assets match what was assembled"
  # Published only from draft: a release found published here was published
  # by another run, and is left as it is.
  local now
  now=$(release_state)
  if [ "$now" = draft ]; then
    gh release edit "$TAG" --draft=false
    note "release $TAG published"
  fi
}

state=$(release_state)
case $state in
  published) verify_published ;;
  none|draft)
    draft_and_attach "$state"
    promote
    check_and_publish ;;
  *) echo "::error::unexpected release state '$state'"; exit 1 ;;
esac
