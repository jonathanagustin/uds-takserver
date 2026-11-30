# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

"""Render Portal defaults and bundle overrides without an upstream chart."""

import base64
import hashlib
import re
import shutil
import subprocess
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("helm"), "helm CLI is not installed")
class ExposeAnnotationsTests(unittest.TestCase):
    def render(self, chart, overrides=None):
        result = subprocess.run(
            ["helm", "template", chart, str(ROOT / "charts" / chart), "-f", "-"],
            input=yaml.safe_dump({"exposeAnnotations": overrides or {}}),
            text=True, capture_output=True, check=True,
        )
        package = next(doc for doc in yaml.safe_load_all(result.stdout)
                       if doc and doc.get("kind") == "Package")
        return {entry["description"]: entry.get("annotations", {})
                for entry in package["spec"]["network"]["expose"]}

    def test_defaults_include_distinct_icons(self):
        annotations = self.render("takserver")["tak-web-http"]
        self.assertEqual(annotations["uds.dev/title"], "TAK Server")
        prefix, encoded = annotations["uds.dev/icon"].split(",", 1)
        self.assertEqual(prefix, "data:image/x-icon;base64")
        self.assertEqual(base64.b64decode(encoded),
                         (ROOT / "charts/takserver/files/icon.ico").read_bytes())
        annotations = self.render("cloudtak")["cloudtak-map"]
        self.assertEqual(annotations["uds.dev/title"], "CloudTAK")
        prefix, encoded = annotations["uds.dev/icon"].split(",", 1)
        self.assertEqual(prefix, "data:image/svg+xml;base64")
        self.assertEqual(base64.b64decode(encoded),
                         (ROOT / "charts/cloudtak/files/icon.svg").read_bytes())

    def test_overrides_merge_defaults_and_preserve_hidden_entries(self):
        overrides = {"uds.dev/title": "Operations", "portal.uds.dev/test": "example"}
        for chart, browser in (("takserver", "tak-web-http"), ("cloudtak", "cloudtak-map")):
            with self.subTest(chart=chart):
                entries = self.render(chart, overrides)
                for key, value in overrides.items():
                    self.assertEqual(entries[browser][key], value)
                for name, annotations in entries.items():
                    if name != browser:
                        self.assertEqual(annotations, {"uds.dev/visible": "false"})
                self.assertTrue(entries[browser]["uds.dev/icon"].startswith("data:image/"))

    def test_icon_can_be_replaced(self):
        for chart, browser in (("takserver", "tak-web-http"), ("cloudtak", "cloudtak-map")):
            with self.subTest(chart=chart):
                annotations = self.render(chart, {"uds.dev/icon": "https://example.com/map.svg"})
                self.assertEqual(annotations[browser]["uds.dev/icon"], "https://example.com/map.svg")


class UpstreamIconTests(unittest.TestCase):
    """The tile icons are upstream files, copied unchanged at the pinned tags."""

    def test_icons_match_the_recorded_upstream_files(self):
        recorded = {
            # upstream/takserver 5.7-RELEASE-14
            # src/takserver-core/src/main/webapp-angular/src/assets/tak-logo.ico
            "charts/takserver/files/icon.ico":
                "310ab0e6fd8eaf6c71432b1efb02c569f7229a637a34214827b2ec4f4199996c",
            # upstream/atak-civ 5.5.1.10
            # atak/ATAK/app/src/main/res/drawable-xhdpi/ic_atak_launcher.png
            "atak/deploy/icon.png":
                "47aae2956ed46b06a46541f38588cd9074b8d5f7db5ac2c23c5674b10f04a03b",
        }
        for path, digest in recorded.items():
            with self.subTest(path=path):
                self.assertEqual(hashlib.sha256((ROOT / path).read_bytes()).hexdigest(), digest)

    def test_atak_viewer_tile_embeds_the_icon_file(self):
        text = (ROOT / "atak/deploy/device.yaml").read_text(encoding="utf-8")
        match = re.search(r'uds\.dev/icon: "data:image/png;base64,([A-Za-z0-9+/=]+)"', text)
        self.assertIsNotNone(match)
        self.assertEqual(base64.b64decode(match.group(1)),
                         (ROOT / "atak/deploy/icon.png").read_bytes())
        self.assertIn("uds.dev/title: ATAK test device", text)


if __name__ == "__main__":
    unittest.main()
