// combine-tokens.js (PA) — unions the per-page token files (in ./parts) into docs/tokens.json.
//
// CHANGE FOR THE PI: it now starts from the existing docs/tokens.json, so a run that only
// refreshes I-95 (or a page that failed) never throws away the other roads' tokens.
// Fresh tokens simply overwrite the old ones for the same camera.
const fs = require('fs');
const path = require('path');
const dir = process.env.PARTS_DIR || 'parts';
const OUT = 'docs/tokens.json';
const all = {};
let files = 0, carried = 0;

if (fs.existsSync(OUT)) {
  try {
    for (const en of (JSON.parse(fs.readFileSync(OUT, 'utf8')).entries || [])) {
      if (en.chan) { all[en.chan] = en; carried++; }
    }
  } catch (e) {}
}
function walk(d) {
  for (const e of fs.readdirSync(d, { withFileTypes: true })) {
    const p = path.join(d, e.name);
    if (e.isDirectory()) walk(p);
    else if (e.name.endsWith('.json')) {
      try { const j = JSON.parse(fs.readFileSync(p, 'utf8')); for (const en of (j.entries || [])) if (en.chan) all[en.chan] = en; files++; } catch (e) {}
    }
  }
}
if (fs.existsSync(dir)) walk(dir);
const entries = Object.values(all);
fs.writeFileSync(OUT, JSON.stringify({ updated: new Date().toISOString(), count: entries.length, entries }, null, 2), 'utf8');
console.log(`Combined ${entries.length} tokens (${carried} carried over from before) with ${files} fresh shard files -> ${OUT}`);
