#!/bin/sh
# qa-playwright: runs the specs of /out/files/qa/pw/ with the image's config (RFC 0020). A command by name, as qa-fill is: a stage's tool may name no
# path outside its roots, so the agent cannot name the config itself. No argument: a run of one spec would write a packet with the others missing.
if [ "$#" -gt 0 ]; then
  echo "usage: qa-playwright (no argument: it runs each spec of /out/files/qa/pw/)" >&2
  exit 2
fi
exec node /opt/luna/lib/node_modules/playwright/cli.js test --config /usr/local/lib/qa-playwright.config.mjs
