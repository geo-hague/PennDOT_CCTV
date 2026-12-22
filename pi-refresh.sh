#!/usr/bin/env bash
# pi-refresh.sh — PA Traffic: scrape 511PA stream tokens for I-95 on this Raspberry Pi,
# merge them into docs/tokens.json, then push. Keep this file in the repo root
# (next to scrape-tokens.js and gen-chunks.js). Run by hand or from a Home Assistant button.
#
# Usage:  ./pi-refresh.sh            I-95 only (default)
#         ROAD=I-76 ./pi-refresh.sh  a different road, e.g. for testing
# Other roads keep whatever tokens they already have in docs/tokens.json.
# Tune with env vars:  PAGE_PAUSE=30 (seconds between pages)  SHARD_TIMEOUT=2400
set -u
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$REPO_DIR" || exit 1
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

ROAD="${ROAD:-I-95}"
PAGE_PAUSE="${PAGE_PAUSE:-30}"
SHARD_TIMEOUT="${SHARD_TIMEOUT:-2400}"

# One run at a time (e.g. a double button press).
exec 9>"/tmp/refresh-$(basename "$REPO_DIR").lock"
flock -n 9 || { log "previous run still going - skipping"; exit 0; }

# git refuses to commit without an author identity. Use yours if set; otherwise set a
# default for THIS repo only (so it also works for any other user that runs this).
git config user.email >/dev/null 2>&1 || git config user.email "pi-token-refresh@localhost"
git config user.name  >/dev/null 2>&1 || git config user.name  "Pi token refresh"

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
git checkout -- docs/tokens.json 2>/dev/null || true   # drop leftovers from an earlier failed run
git pull --rebase --autostash --quiet origin "$BRANCH" || { log "git pull failed"; exit 1; }

# Puppeteer can't download its own Chrome for a Pi (ARM) - use the Pi's Chromium.
CHROME="$(command -v chromium || command -v chromium-browser || true)"
[ -n "$CHROME" ] || { log "Chromium not found. Run: sudo apt install -y chromium"; exit 1; }
export PUPPETEER_EXECUTABLE_PATH="$CHROME" PUPPETEER_SKIP_DOWNLOAD=true
[ -d node_modules/puppeteer ] || npm install puppeteer --no-audit --no-fund || { log "npm install failed"; exit 1; }

# gen-chunks.js asks 511PA how many I-95 cameras there are and prints one entry per
# 50-camera page; keep only the road we want.
CHUNKS="$(node gen-chunks.js 2>/dev/null)" || { log "gen-chunks failed (could not get the camera list)"; exit 1; }
SHARDS="$(printf '%s' "$CHUNKS" | ROAD="$ROAD" node -e '
  let s=""; process.stdin.on("data",d=>s+=d).on("end",()=>{
    for (const c of JSON.parse(s||"[]")) if (c.roadway===process.env.ROAD) console.log(c.roadway+"\t"+c.start);
  });')"
[ -n "$SHARDS" ] || { log "no pages found for road '$ROAD'"; exit 1; }
log "road=$ROAD, pages to scrape: $(printf '%s\n' "$SHARDS" | wc -l)"

rm -rf parts && mkdir -p parts
n=0; ok=0; fail=0
while IFS=$'\t' read -r ROADWAY START; do
  [ -n "$ROADWAY" ] || continue
  n=$((n + 1))
  if [ "$n" -gt 1 ]; then log "pausing ${PAGE_PAUSE}s"; sleep "$PAGE_PAUSE"; fi
  log "scraping $ROADWAY @ $START"
  if ROADWAY="$ROADWAY" START="$START" OUT_FILE="parts/${ROADWAY//[^A-Za-z0-9]/_}-$START.json" \
       timeout "$SHARD_TIMEOUT" node scrape-tokens.js < /dev/null; then
    ok=$((ok + 1))
  else
    fail=$((fail + 1)); log "page failed: $ROADWAY @ $START (continuing)"
  fi
done <<< "$SHARDS"
log "pages ok=$ok failed=$fail"
[ "$ok" -gt 0 ] || { log "nothing scraped - nothing pushed"; exit 1; }

# combine keeps any token that wasn't refreshed this run, so partial results are safe.
PARTS_DIR=parts node combine-tokens.js \
  || { log "combine failed - nothing pushed"; git checkout -- docs/tokens.json 2>/dev/null; exit 1; }

git add docs/tokens.json
if git diff --staged --quiet; then log "no token changes"; exit 0; fi
git commit -q -m "Automated Token Update ($ROAD) [skip ci]" || { log "git commit failed"; exit 1; }
if git pull --rebase --autostash --quiet origin "$BRANCH" && git push --quiet origin "$BRANCH"; then
  log "pushed fresh tokens"
else
  log "push failed"; exit 1
fi
log "done"
