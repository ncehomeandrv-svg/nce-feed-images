#!/bin/bash
# Checks for nce-feed-images. Run from anywhere: bash scripts/check.sh
#
# Works on a throwaway copy of the repo, so it never edits your files. .env files
# are not copied and live keys are not passed in, so it can't touch live data.
# Prints what failed and exits 1 if anything did.

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Copy tracked and new files, minus secrets, dependencies and build output
cd "$ROOT" || exit 1
git ls-files -co --exclude-standard -z \
  -x node_modules -x .next -x dist -x .vercel \
  | while IFS= read -r -d '' f; do
      case "/$f" in
        */.env.example) ;;
        */.env|*/.env.*) continue ;;
      esac
      [ -e "$f" ] && printf '%s\0' "$f"
    done | tar --null -T - -cf - | tar -xf - -C "$WORK" || exit 1
cd "$WORK" || exit 1

# Only these variables reach the checks
KEEP=(CI=1 NEXT_TELEMETRY_DISABLED=1)
for v in PATH HOME TMPDIR LANG HTTPS_PROXY HTTP_PROXY NO_PROXY https_proxy http_proxy no_proxy \
         NODE_EXTRA_CA_CERTS SSL_CERT_FILE; do
  [ -n "${!v:-}" ] && KEEP+=("$v=${!v}")
done

FAILED=()
run() {
  local name="$1"; shift
  echo; echo "== $name"
  env -i "${KEEP[@]}" "$@" </dev/null || FAILED+=("$name")
}

finish() {
  echo
  if [ "${#FAILED[@]}" -gt 0 ]; then
    echo "FAILED:"; printf '  - %s\n' "${FAILED[@]}"; exit 1
  fi
  echo "All checks passed."
}

run "Feed files" python3 -I -c '
import csv, os, sys
ads, bad = set(os.listdir("ads")), []
for f in sorted(os.listdir("feeds")):
    if not f.endswith((".csv", ".tsv")): continue
    comma = f.endswith(".csv")
    with open("feeds/" + f, encoding="utf-8", newline="") as fh:
        rows = list(csv.reader(fh, delimiter="," if comma else "\t",
                               quoting=csv.QUOTE_MINIMAL if comma else csv.QUOTE_NONE))
    if len(rows) < 2: bad.append(f + ": no products"); continue
    seen = set()
    for n, r in enumerate(rows[1:], 2):
        if len(r) != len(rows[0]): bad.append(f"{f} line {n}: {len(r)} columns, expected {len(rows[0])}"); continue
        if not r[0].strip() or r[0] in seen: bad.append(f"{f} line {n}: blank or repeated SKU {r[0]!r}")
        seen.add(r[0])
        for cell in r[1:]:
            for u in cell.split(","):
                if "nce-feed-images.vercel.app/ads/" in u and u.rsplit("/ads/", 1)[1].strip() not in ads:
                    bad.append(f"{f} line {n}: image not in ads/: {u}")
    print(f"{f}: {len(rows) - 1} products")
print("\n".join(bad)); sys.exit(bool(bad))
'

finish
