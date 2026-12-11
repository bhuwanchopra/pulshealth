"""Tests for advisory_ids.py, the Advisories workflow's PR-vs-base comparison."""

import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

import advisory_ids


def ids(root, side, name, values):
    directory = Path(root) / side
    directory.mkdir(parents=True, exist_ok=True)
    (directory / f"{name}.txt").write_text("".join(f"{v}\n" for v in values))


def run_compare(root):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        status = advisory_ids.compare(Path(root))
    return status, out.getvalue()


class ExtractTests(unittest.TestCase):
    def test_npm_keeps_high_and_critical_only(self):
        report = {"vulnerabilities": {
            "cross-spawn": {"via": [
                {"severity": "critical", "url": "https://github.com/advisories/GHSA-ghv9-86vm-4v8m"},
                {"severity": "low", "url": "https://github.com/advisories/GHSA-3924-r96c-gp9w"}]},
            "eslint": {"via": ["cross-spawn"]}}}
        self.assertEqual(advisory_ids.npm_ids(json.dumps(report)), {"GHSA-ghv9-86vm-4v8m"})

    def test_bun_skips_banner_and_low(self):
        report = '[0.03ms] ".env.production"\n' + json.dumps({"minimatch": [
            {"severity": "low", "url": "https://github.com/advisories/GHSA-3924-r96c-gp9w"},
            {"severity": "high", "url": "https://github.com/advisories/GHSA-m6qr-m48x-3xhh"}]})
        self.assertEqual(advisory_ids.bun_ids(report), {"GHSA-m6qr-m48x-3xhh"})

    def test_govulncheck_reads_called_vulnerabilities(self):
        text = "Vulnerability #1: GO-2026-6859\n  More info: x\nYour code is affected by 1 vulnerability.\n"
        self.assertEqual(advisory_ids.govulncheck_ids(text), {"GO-2026-6859"})


class CompareTests(unittest.TestCase):
    def test_standing_finding_does_not_fail_a_pull_request(self):
        with tempfile.TemporaryDirectory() as root:
            ids(root, "head", "npm-web", ["GHSA-a"])
            ids(root, "base", "npm-web", ["GHSA-a"])
            status, out = run_compare(root)
            self.assertEqual(status, 0)
            self.assertIn("::warning", out)

    def test_new_finding_fails(self):
        with tempfile.TemporaryDirectory() as root:
            ids(root, "head", "npm-web", ["GHSA-a", "GHSA-b"])
            ids(root, "base", "npm-web", ["GHSA-a"])
            status, out = run_compare(root)
            self.assertEqual(status, 1)
            self.assertIn("::error title=npm-web advisory::GHSA-b", out)

    def test_without_base_every_finding_counts(self):
        with tempfile.TemporaryDirectory() as root:
            ids(root, "head", "govulncheck", ["GO-1"])
            self.assertEqual(run_compare(root)[0], 1)

    def test_missing_base_scan_judges_everything(self):
        with tempfile.TemporaryDirectory() as root:
            ids(root, "head", "bun-site", ["GHSA-a"])
            ids(root, "base", "npm-web", [])
            self.assertEqual(run_compare(root)[0], 1)


if __name__ == "__main__":
    unittest.main()
