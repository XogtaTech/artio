#!/bin/bash
# Installs the scanners security-scan.yml runs, each at a pinned version and
# checked against a pinned SHA-256 (release binaries) or Go module hash (tools
# built with `go install`). A download whose checksum does not match is
# deleted and the install fails.
#
# usage: install.sh <tool>...
#   SECSCAN_DL   directory that keeps downloaded archives (cached by the workflow)
#   SECSCAN_BIN  directory the tools are installed into (put on PATH)
#
# Every archive is checked on every run, cached or not. Linux x86-64 only: the
# workflow runs on ubuntu-24.04.
set -euo pipefail

: "${SECSCAN_DL:?}" "${SECSCAN_BIN:?}"
mkdir -p "$SECSCAN_DL" "$SECSCAN_BIN"

GH=https://github.com

# name version url sha256
release() {
  case "$1" in
    trivy) echo "0.77.0 $GH/aquasecurity/trivy/releases/download/v0.77.0/trivy_0.77.0_Linux-64bit.tar.gz c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6" ;;
    osv-scanner) echo "2.8.0 $GH/google/osv-scanner/releases/download/v2.8.0/osv-scanner_linux_amd64 8ef2f8645e489d8801cfa658c6e7baca2a51e8972170a09e80bedd4ccb768494" ;;
    gitleaks) echo "8.30.1 $GH/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz 551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb" ;;
    actionlint) echo "1.7.12 $GH/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz 8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8" ;;
    hadolint) echo "2.15.1 $GH/hadolint/hadolint/releases/download/v2.15.1/hadolint-linux-x86_64 c7187db94eeeeca956519a6af171adc31453941a1e777961f6e680f697c8c507" ;;
    shellcheck) echo "0.11.0 $GH/koalaman/shellcheck/releases/download/v0.11.0/shellcheck-v0.11.0.linux.x86_64.tar.gz b7af85e41cc99489dcc21d66c6d5f3685138f06d34651e6d34b42ec6d54fe6f6" ;;
    psscriptanalyzer) echo "1.25.0 https://www.powershellgallery.com/api/v2/package/PSScriptAnalyzer/1.25.0 14e634c828eb98efb9f40b2918ba90f139ed5eccdf663a2a747736d996995d60" ;;
    *) return 1 ;;
  esac
}

# name module version module-hash (the h1: line go.sum records)
gotool() {
  case "$1" in
    gosec) echo "github.com/securego/gosec/v2 v2.30.0 h1:67aF6LHa7SAL6QEc4es857GrXTT50gUqmrl0XPhtDx0= github.com/securego/gosec/v2/cmd/gosec" ;;
    govulncheck) echo "golang.org/x/vuln v1.11.0 h1:iRXbH7VKDQgmgSut6EX60AYCaBK9i5DWWe7jpwj7QWw= golang.org/x/vuln/cmd/govulncheck" ;;
    *) return 1 ;;
  esac
}

fetch() { # url sha -> path of a verified download
  local url=$1 sha=$2 f
  f="$SECSCAN_DL/$sha-${url##*/}"
  if [ ! -f "$f" ]; then
    curl -fsSL --retry 3 --proto '=https' -o "$f.part" "$url"
    mv "$f.part" "$f"
  fi
  if ! echo "$sha  $f" | sha256sum -c --quiet -; then
    rm -f "$f"
    echo "::error::checksum mismatch for $url" >&2
    return 1
  fi
  echo "$f"
}

for t in "$@"; do
  if spec=$(release "$t"); then
    read -r ver url sha <<<"$spec"
    f=$(fetch "$url" "$sha")
    case "$url" in
      https://www.powershellgallery.com/*) # a module: a directory, named as PowerShell asks for it
        rm -rf "$SECSCAN_BIN/PSScriptAnalyzer"
        unzip -q "$f" -d "$SECSCAN_BIN/PSScriptAnalyzer" ;;
      *.tar.gz)
        tmp=$(mktemp -d)
        tar -xzf "$f" -C "$tmp"
        install -m 0755 "$(find "$tmp" -type f -name "$t" -print -quit)" "$SECSCAN_BIN/$t"
        rm -rf "$tmp" ;;
      *) install -m 0755 "$f" "$SECSCAN_BIN/$t" ;;
    esac
    echo "$t $ver (sha256 $sha)"
  elif spec=$(gotool "$t"); then
    read -r mod ver h1 pkg <<<"$spec"
    # A binary restored from the cache is kept only if it was built from the
    # pinned module hash with the Go now on PATH.
    want="mod	$mod	$ver	$h1"
    gov=$(go env GOVERSION)
    if [ -x "$SECSCAN_BIN/$t" ]; then
      info=$(go version -m "$SECSCAN_BIN/$t")
      case "$info" in
        *"$want"*) case "$info" in "$SECSCAN_BIN/$t: $gov"*) ;; *) rm -f "$SECSCAN_BIN/$t" ;; esac ;;
        *) rm -f "$SECSCAN_BIN/$t" ;;
      esac
    fi
    if [ ! -x "$SECSCAN_BIN/$t" ]; then
      # From an empty directory, so the caller's go.mod, go.work or GOFLAGS
      # never apply; the module hash is checked by go against sum.golang.org
      # and below against the pinned one.
      (cd "$(mktemp -d)" && GOBIN="$SECSCAN_BIN" GOFLAGS='' GOWORK=off go install "$pkg@$ver")
    fi
    info=$(go version -m "$SECSCAN_BIN/$t")
    case "$info" in
      *"$want"*) ;;
      *) rm -f "$SECSCAN_BIN/$t"; echo "::error::$t was not built from $mod $ver $h1" >&2; exit 1 ;;
    esac
    echo "$t $ver ($h1, $gov)"
  else
    echo "::error::unknown tool $t" >&2
    exit 1
  fi
done
