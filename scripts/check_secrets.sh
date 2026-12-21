#!/usr/bin/env bash
# Fail if anything that looks like a live credential is committed. Run in CI and before pushing.
# Patterns: provider key prefixes used by TripLune's integrations and generic private keys. Test placeholders
# (e.g. "ign_test_fake", "duffel_test_fake") are allowed.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
PATTERN='((^|[^A-Za-z0-9])sk-(proj-)?[A-Za-z0-9_-]{30,}|duffel_(live|test)_[A-Za-z0-9_-]{20,}|ign_[A-Za-z0-9]{24,}|sand_[0-9a-f-]{30,}|prod_[0-9a-f-]{30,}|AKIA[0-9A-Z]{16}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----|xox[abp]-[A-Za-z0-9-]{20,}|ghp_[A-Za-z0-9]{30,})'
# AWS's documented example access key (used by the SigV4 test vector) is public, not a credential.
ALLOWED='AKIAIOSFODNN7EXAMPLE'
hits=$(git grep -nIE "$PATTERN" -- . ':!scripts/check_secrets.sh' ':!*.xcresult' | grep -vE "$ALLOWED" || true)
if [ -n "$hits" ]; then
  echo "$hits"
  echo "Possible secret committed (see above). Move it to an environment variable or backend/.env (git-ignored)." >&2
  exit 1
fi
for f in backend/.env .env ios/Config/Secrets.xcconfig; do
  if git ls-files --error-unmatch "$f" >/dev/null 2>&1; then echo "$f must not be committed" >&2; exit 1; fi
done
echo "No secrets found."
