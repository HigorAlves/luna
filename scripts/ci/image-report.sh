#!/usr/bin/env bash
# What trivy knows of an image of ours: high and critical problems that have a fix (RFC 0021).
#   image-report.sh <image>
# It reports and never fails for a problem: Debian's packages change without a commit of ours.
set -euo pipefail
image="$1"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
dockerfile="$root/apps/machine/runner-scan/Dockerfile"
# The scan image's own version and checksum, so there is one pin.
arg() { sed -n "s/^ARG $1=//p" "$dockerfile"; }
version="$(arg TRIVY_VERSION)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
sh "$root/apps/machine/runner/fetch-release.sh" aquasecurity/trivy "v$version" "trivy_${version}_Linux-64bit.tar.gz" "$dir/trivy.tar.gz"
printf '%s  %s\n' "$(arg TRIVY_SHA256_AMD64)" "$dir/trivy.tar.gz" | sha256sum -c -
tar -xzf "$dir/trivy.tar.gz" -C "$dir" trivy
"$dir/trivy" image --cache-dir "$dir/cache" --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --disable-telemetry --skip-version-check --timeout 15m --format json --output "$dir/report.json" "$image"
node --input-type=module - "$dir/report.json" "$image" >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}" <<'JS'
import { readFileSync } from "node:fs";
const [file, image] = process.argv.slice(2);
const rows = new Map();
for (const result of JSON.parse(readFileSync(file, "utf8")).Results ?? [])
  for (const v of result.Vulnerabilities ?? []) {
    const key = `${v.PkgName} ${v.InstalledVersion}`;
    const row = rows.get(key) ?? { where: result.Type, critical: 0, high: 0, fixed: v.FixedVersion };
    row[v.Severity === "CRITICAL" ? "critical" : "high"] += 1;
    rows.set(key, row);
  }
const sorted = [...rows].sort(([, a], [, b]) => b.critical - a.critical || b.high - a.high);
const total = (key) => sorted.reduce((n, [, row]) => n + row[key], 0);
console.log(`## ${image}: ${total("critical")} critical and ${total("high")} high problems with a fix\n`);
if (sorted.length > 0) {
  console.log("| Package | From | Critical | High | Fixed in |\n|---|---|---|---|---|");
  for (const [name, row] of sorted.slice(0, 40)) console.log(`| ${name} | ${row.where} | ${row.critical} | ${row.high} | ${String(row.fixed).replaceAll("|", "")} |`);
  if (sorted.length > 40) console.log(`\n${sorted.length - 40} more packages.`);
}
JS
