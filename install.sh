#!/bin/sh
# Install Vizier.
#
#   export IACBAZAAR_TOKEN=iacb_...
#   curl -fsSL https://raw.githubusercontent.com/CyberCoreSystems/vizier/main/install.sh | sh
#
# Vizier is free, and downloading it needs a free IaC Bazaar account. Create one
# at https://www.iac-bazaar.com/signup, then a token at
# https://www.iac-bazaar.com/account/tokens. In CI, store the token as a secret.
#
# Env:
#   IACBAZAAR_TOKEN  account token (required)
#   VIZIER_VERSION   version to install (default: the current release)
#   VIZIER_BIN_DIR   install directory (default: /usr/local/bin, or ~/.local/bin
#                    when that is not writable)
#   IACBAZAAR_URL    site to download from (default: https://www.iac-bazaar.com)
set -eu

SITE="${IACBAZAAR_URL:-https://www.iac-bazaar.com}"
SITE="${SITE%/}"
TOKEN="${IACBAZAAR_TOKEN:-}"
BIN_DIR="${VIZIER_BIN_DIR:-}"

die() { echo "vizier install: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 is required but not installed"; }

need uname
need tar
need sed

[ -n "$TOKEN" ] || die "IACBAZAAR_TOKEN is not set. Vizier is free, and downloading it needs an IaC Bazaar account: create one at $SITE/signup, then a token at $SITE/account/tokens, and export it as IACBAZAAR_TOKEN."

# api: a request to the site, carrying the token and asking for JSON.
# fetch: the archive itself, from the short-lived URL the site hands back. It is
# fetched WITHOUT the token on purpose: the URL is already signed, and object
# storage refuses a request that carries a second credential.
if command -v curl >/dev/null 2>&1; then
  api() { curl -fsS -H "Authorization: Bearer $TOKEN" -H "Accept: application/json" "$1"; }
  fetch() { curl -fsSL "$1" -o "$2"; }
elif command -v wget >/dev/null 2>&1; then
  api() { wget -qO- --header="Authorization: Bearer $TOKEN" --header="Accept: application/json" "$1"; }
  fetch() { wget -qO "$2" "$1"; }
else
  die "need curl or wget"
fi

# Checksum verification is mandatory. Picking "no verification" as a fallback
# would defeat the point of the tool being installed.
if command -v sha256sum >/dev/null 2>&1; then
  sha256_of() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then
  sha256_of() { shasum -a 256 "$1" | cut -d' ' -f1; }
else
  die "need sha256sum or shasum to verify the download; refusing to install unverified"
fi

os="$(uname -s | tr '[:upper:]' '[:lower:]')"
case "$os" in
  linux|darwin) ;;
  mingw*|msys*|cygwin*) die "on Windows, download the .zip from $SITE/account (or see $SITE/docs/install) and put vizier.exe on your PATH" ;;
  *) die "unsupported OS: $os" ;;
esac

arch="$(uname -m)"
case "$arch" in
  x86_64|amd64) arch=amd64 ;;
  arm64|aarch64) arch=arm64 ;;
  *) die "unsupported architecture: $arch" ;;
esac

# The responses are single-line JSON with no nested quotes in these fields, so a
# sed per field is enough and keeps jq out of the requirements.
field() { sed -n "s/.*\"$1\":\"\\([^\"]*\\)\".*/\\1/p" | head -1; }

VERSION="${VIZIER_VERSION:-}"
if [ -z "$VERSION" ]; then
  latest="$(api "$SITE/api/vizier/releases/latest")" ||
    die "the site refused the request. Check that IACBAZAAR_TOKEN is a current token from $SITE/account/tokens"
  VERSION="$(printf '%s' "$latest" | field version)"
  [ -n "$VERSION" ] || die "could not determine the current release"
fi
VERSION="${VERSION#v}"

name="vizier_${VERSION}_${os}_${arch}.tar.gz"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT INT TERM

echo "vizier install: downloading v${VERSION} (${os}/${arch})"
meta="$(api "$SITE/api/vizier/download/$name")" ||
  die "the download was refused for $name. Check that IACBAZAAR_TOKEN is a current token from $SITE/account/tokens, and that $VERSION is a published version"
url="$(printf '%s' "$meta" | field url)"
want="$(printf '%s' "$meta" | field sha256)"
[ -n "$url" ] || die "the site did not return a download URL for $name"
printf '%s' "$want" | grep -Eq '^[0-9a-f]{64}$' || die "the site did not return a digest for $name; refusing to install unverified"

fetch "$url" "$tmp/$name" || die "download failed for $name"

got="$(sha256_of "$tmp/$name")"
if [ "$got" != "$want" ]; then
  die "checksum mismatch: got $got, expected $want -- NOT installing"
fi
echo "vizier install: checksum verified"

tar -xzf "$tmp/$name" -C "$tmp"
[ -f "$tmp/vizier" ] || die "archive did not contain a vizier binary"
chmod +x "$tmp/vizier"

if [ -z "$BIN_DIR" ]; then
  if [ -w /usr/local/bin ] 2>/dev/null; then BIN_DIR=/usr/local/bin
  else BIN_DIR="$HOME/.local/bin"; fi
fi
mkdir -p "$BIN_DIR"
mv "$tmp/vizier" "$BIN_DIR/vizier" || die "could not install into $BIN_DIR"

echo "vizier install: installed $("$BIN_DIR/vizier" version 2>/dev/null || echo "v${VERSION}") -> $BIN_DIR/vizier"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "vizier install: note - $BIN_DIR is not on your PATH" ;;
esac
