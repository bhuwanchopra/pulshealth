#!/usr/bin/env python3
"""Advisory IDs for .github/workflows/advisories.yml.

  advisory_ids.py extract KIND REPORT   print one advisory ID per line
  advisory_ids.py compare DIR           report DIR/head/*.txt against DIR/base/*.txt

KIND is the format of REPORT:
  npm         `npm audit --json`, high and critical only
  bun         `bun audit --json`, high and critical only
  govulncheck govulncheck's text output (it lists only called vulnerabilities)
  trivy       `trivy fs --format json` (already filtered to HIGH,CRITICAL)

compare exits 1 when head has an ID that base does not. Without a base
directory (schedule, workflow_dispatch) every head ID counts as new. An ID
already present on the base branch is printed as a warning annotation instead:
it is a standing fact about the dependency tree that the scheduled run reports,
not something the pull request introduced, so it must not turn the pull
request red (GitHub mails a failure notice for every such run).
"""

import json
import re
import sys
from pathlib import Path

SEVERE = {"high", "critical"}
GHSA = re.compile(r"GHSA-[0-9a-z]{4}-[0-9a-z]{4}-[0-9a-z]{4}")


def load_json(text):
    # bun prints a banner line before the JSON on some versions.
    start = text.find("{")
    if start < 0:
        raise SystemExit("no JSON object in the audit report")
    return json.loads(text[start:])


def ghsa(url):
    match = GHSA.search(url or "")
    return match.group(0) if match else url


def npm_ids(text):
    report = load_json(text)
    if "error" in report:
        raise SystemExit(f"npm audit failed: {report['error']}")
    ids = set()
    for vuln in report.get("vulnerabilities", {}).values():
        for via in vuln.get("via", []):
            # A string names another vulnerable package; its own entry carries
            # the advisory.
            if isinstance(via, dict) and via.get("severity") in SEVERE:
                ids.add(ghsa(via.get("url")))
    return ids


def bun_ids(text):
    ids = set()
    for package, advisories in load_json(text).items():
        if not isinstance(advisories, list):
            continue
        for advisory in advisories:
            if advisory.get("severity") in SEVERE:
                ids.add(ghsa(advisory.get("url")))
    return ids


def govulncheck_ids(text):
    return set(re.findall(r"^Vulnerability #\d+: (\S+)", text, re.M))


def trivy_ids(text):
    ids = set()
    for result in load_json(text).get("Results") or []:
        for vuln in result.get("Vulnerabilities") or []:
            ids.add(f"{vuln['VulnerabilityID']} ({vuln.get('PkgName', '?')}, {result.get('Target', '?')})")
    return ids


EXTRACTORS = {"npm": npm_ids, "bun": bun_ids, "govulncheck": govulncheck_ids, "trivy": trivy_ids}


def read_ids(path):
    return {line.strip() for line in path.read_text().splitlines() if line.strip()}


def compare(root):
    head_dir, base_dir = root / "head", root / "base"
    have_base = base_dir.is_dir()
    new_total = 0
    for head_file in sorted(head_dir.glob("*.txt")):
        name = head_file.stem
        head = read_ids(head_file)
        base_file = base_dir / head_file.name
        if have_base and not base_file.exists():
            # The base scan of this ecosystem failed or did not run: judge the
            # pull request on everything it carries.
            print(f"::notice::{name}: no base-branch result; reporting every finding")
        base = read_ids(base_file) if have_base and base_file.exists() else set()
        new, standing = sorted(head - base), sorted(head & base)
        for finding in new:
            print(f"::error title={name} advisory::{finding}")
        for finding in standing:
            print(f"::warning title={name} advisory (also on the base branch)::{finding}")
        print(f"{name}: {len(new)} new, {len(standing)} already on the base branch")
        new_total += len(new)
    return 1 if new_total else 0


def main(argv):
    if len(argv) == 4 and argv[1] == "extract" and argv[2] in EXTRACTORS:
        for finding in sorted(EXTRACTORS[argv[2]](Path(argv[3]).read_text())):
            print(finding)
        return 0
    if len(argv) == 3 and argv[1] == "compare":
        return compare(Path(argv[2]))
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
