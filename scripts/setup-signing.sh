#!/bin/bash
# One-time setup: makes the signing key (kept in ~/.config/music-library-live, never in
# the repo) and writes its public key to app/public-key.txt, which apps are built with.
# Safe to re-run: with a key already there, it only checks that the two match.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh
SIGN=$(sign_tool)
KEY="${MLL_SIGNING_KEY:-$HOME/.config/music-library-live/signing-key}"
if [ -f "$KEY" ]; then
  PUB=$("$SIGN" pubkey)
  if [ -f app/public-key.txt ] && [ "$(cat app/public-key.txt)" != "$PUB" ]; then
    die "app/public-key.txt doesn't match the key at $KEY. Installed apps trust app/public-key.txt; don't change it unless you're reinstalling everywhere."
  fi
  echo "$PUB" > app/public-key.txt
  echo "Signing key found. Public key: $PUB"
else
  PUB=$("$SIGN" keygen)
  echo "$PUB" > app/public-key.txt
  echo "Made a new signing key at $KEY"
  echo "Public key (saved to app/public-key.txt): $PUB"
  echo "Back up $KEY somewhere safe (a password manager works)."
fi
