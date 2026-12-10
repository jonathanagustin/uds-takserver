# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

"""Render CloudTAK's optional tile server without a cluster."""

import shutil
import subprocess
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
ENABLED = {"fileStore": {"enabled": True}, "tiles": {"enabled": True}, "domain": "uds.dev"}


@unittest.skipUnless(shutil.which("helm"), "helm CLI is not installed")
class TileServerRenderTests(unittest.TestCase):
    def render(self, values, check=True):
        return subprocess.run(
            ["helm", "template", "cloudtak", str(ROOT / "charts/cloudtak"), "-f", "-"],
            input=yaml.safe_dump(values), text=True, capture_output=True, check=check,
        )

    def docs(self, values):
        return [doc for doc in yaml.safe_load_all(self.render(values).stdout) if doc]

    @staticmethod
    def find(docs, kind, name):
        return next((doc for doc in docs if doc["kind"] == kind and doc["metadata"]["name"] == name), None)

    def test_default_renders_no_tile_server_and_no_tile_url(self):
        docs = self.docs({"domain": "uds.dev"})
        self.assertIsNone(self.find(docs, "Deployment", "cloudtak-tiles"))
        self.assertIsNone(self.find(docs, "Service", "cloudtak-tiles"))
        deployment = self.find(docs, "Deployment", "cloudtak")
        names = {e["name"] for c in deployment["spec"]["template"]["spec"]["containers"] for e in c.get("env", [])}
        self.assertNotIn("PMTILES_URL", names)
        package = self.find(docs, "Package", "cloudtak")
        self.assertFalse([e for e in package["spec"]["network"]["expose"] if e["service"] == "cloudtak-tiles"])

    def test_it_needs_the_file_store(self):
        result = self.render({"tiles": {"enabled": True}, "domain": "uds.dev"}, check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("tiles.enabled needs fileStore.enabled", result.stderr)

    def test_enabled_runs_the_tile_server_from_the_cloudtak_image(self):
        docs = self.docs(ENABLED)
        deployment = self.find(docs, "Deployment", "cloudtak-tiles")
        pod = deployment["spec"]["template"]["spec"]
        container = pod["containers"][0]
        cloudtak = self.find(docs, "Deployment", "cloudtak")["spec"]["template"]["spec"]["containers"][0]
        self.assertEqual(container["image"], cloudtak["image"])
        self.assertEqual(container["command"], ["node", "dist/index.js"])
        self.assertEqual(container["workingDir"], "/home/etl/pmtiles")
        self.assertEqual(pod["serviceAccountName"], "cloudtak-tiles")
        self.assertTrue(pod["securityContext"]["runAsNonRoot"])
        self.assertTrue(container["securityContext"]["readOnlyRootFilesystem"])
        env = {e["name"]: e for e in container["env"]}
        self.assertEqual(env["PMTILES_URL"]["value"], "https://tiles.uds.dev")
        self.assertEqual(env["API_URL"]["value"], "http://cloudtak:5000")
        for name in ("SigningSecret", "ASSET_BUCKET", "AWS_S3_Endpoint", "AWS_S3_AccessKeyId", "AWS_S3_SecretAccessKey"):
            self.assertIn(name, env)
        # The API and the tile server must agree on the browser-facing address.
        api_env = {e["name"]: e for e in cloudtak["env"]}
        self.assertEqual(api_env["PMTILES_URL"]["value"], env["PMTILES_URL"]["value"])
        self.assertEqual(self.find(docs, "Service", "cloudtak-tiles")["spec"]["ports"][0]["port"], 5002)

    def test_enabled_exposes_a_host_and_allows_only_the_needed_paths(self):
        docs = self.docs(ENABLED)
        spec = self.find(docs, "Package", "cloudtak")["spec"]["network"]
        expose = [e for e in spec["expose"] if e["service"] == "cloudtak-tiles"]
        self.assertEqual(len(expose), 1)
        self.assertEqual((expose[0]["host"], expose[0]["port"], expose[0]["gateway"]), ("tiles", 5002, "tenant"))
        wanted = {
            ("Egress", "cloudtak-tiles", "cloudtak", 5000),
            ("Ingress", "cloudtak", "cloudtak-tiles", 5000),
            ("Egress", "cloudtak-tiles", "cloudtak-garage", 3900),
            ("Ingress", "cloudtak-garage", "cloudtak-tiles", 3900),
        }
        seen = {(r["direction"], r["selector"]["app"], r["remoteSelector"]["app"], r["port"])
                for r in spec["allow"] if "cloudtak-tiles" in (r["selector"].get("app"), r.get("remoteSelector", {}).get("app"))}
        self.assertEqual(seen, wanted)
        for rule in spec["allow"]:
            if rule["direction"] == "Ingress" and rule["remoteSelector"].get("app") == "cloudtak-tiles":
                self.assertEqual(rule["remoteServiceAccount"], "cloudtak-tiles")


if __name__ == "__main__":
    unittest.main()


class TileFetchWiringTests(unittest.TestCase):
    def test_fetch_script_is_wired_and_strict_by_default(self):
        shell = (ROOT / "tests/cloudtak-tiles.sh").read_text()
        script = (ROOT / "tests/cloudtak-tiles-fetch.mjs").read_text()
        self.assertIn("cloudtak-tiles-fetch.mjs", shell)
        self.assertIn("CLOUDTAK_TILES_FETCH_STRICT:-true", shell)
        # Skips when the file store is not deployed.
        self.assertIn("cloudtak-garage", shell)
        # The archive is always deleted, and the token is short-lived.
        self.assertIn("finally", script)
        self.assertIn("DeleteObjectCommand", script)
        self.assertIn('expiresIn: "5m"', script)
        # The header is the PMTiles v3 size and tile type PNG.
        self.assertIn("Buffer.alloc(127)", script)
        self.assertIn("header[99] = 2", script)
