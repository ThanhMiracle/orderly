#!/usr/bin/env bash
set -euo pipefail
mkdir -p reports
status=0
gitleaks git .. --redact --report-format json --report-path reports/gitleaks.json || status=1
options=(--scanners vuln --no-progress --severity 'HIGH,CRITICAL' --format json)
trivy fs "${options[@]}" --include-dev-deps --skip-dirs reports --output reports/dependencies.json . || status=1
for service in backend web; do
  image="orderly-$service:${RELEASE_TAG:?}"
  trivy image "${options[@]}" --output "reports/$service.json" "$image" || status=1
  trivy image --format cyclonedx --output "reports/$service.cdx.json" "$image" || status=1
done
# Retain unfixed findings in the reports. Block every HIGH/CRITICAL with a fix.
for report in reports/{dependencies,backend,web}.json; do
  jq -e '[.Results[]?.Vulnerabilities[]? | select(.FixedVersion | length > 0)
    | [.PkgName,.VulnerabilityID,.FixedVersion]] | (if length == 0 then true else .,false end)' "$report" || status=1
done
exit "$status"
