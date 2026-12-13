#!/bin/sh
# Runs INSIDE the n8n container (called by scripts/n8n-export.*).
# Exports the HelpDesk workflows (ids starting with "Hd") to /home/node/workflows, one file per workflow.
# Instance-specific metadata (owner project with name/e-mail, timestamps, version ids) is removed
# so that the repository only contains the workflow definition.
set -e
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

n8n export:workflow --all --separate --pretty --output="$TMP"

node -e '
const fs = require("fs");
const path = require("path");
const [src, dest] = process.argv.slice(1);
const keep = ["id", "name", "description", "active", "nodes", "connections", "settings", "pinData"];
let count = 0;
for (const file of fs.readdirSync(src)) {
  if (!file.startsWith("Hd") || !file.endsWith(".json")) continue;
  const workflow = JSON.parse(fs.readFileSync(path.join(src, file), "utf8"));
  const clean = Object.fromEntries(keep.filter((k) => k in workflow).map((k) => [k, workflow[k]]));
  clean.active = false;
  fs.writeFileSync(path.join(dest, file), JSON.stringify(clean, null, 2) + "\n");
  count++;
}
console.log(count + " workflow(s) exported to workflows/");
' "$TMP" /home/node/workflows
