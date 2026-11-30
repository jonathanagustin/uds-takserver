# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

"""coreConfig values reach CoreConfig.xml, and the defaults change nothing.

A value the template does not read is worse than no value: the install
succeeds and the setting is silently ignored. Every leaf under coreConfig is
changed in turn here and must change the rendered file.
"""

from pathlib import Path
import shutil
import subprocess
import unittest
import xml.etree.ElementTree as ET

import yaml


ROOT = Path(__file__).resolve().parents[1]
CHART = ROOT / "charts" / "takserver"
NS = "{http://bbn.com/marti/xml/config}"
FINGERPRINT = ":".join(["AB"] * 32)


def render(values=None):
    result = subprocess.run(
        ["helm", "template", "t", str(CHART), "-f", "-"],
        input=yaml.safe_dump(values or {}), capture_output=True, text=True, timeout=120,
    )
    if result.returncode:
        raise RuntimeError(result.stderr)
    for doc in yaml.safe_load_all(result.stdout):
        if doc and doc.get("kind") == "ConfigMap" and doc["metadata"]["name"] == "core-config":
            return doc["data"]["CoreConfig.xml"]
    raise AssertionError("no core-config ConfigMap rendered")


def leaves(node, path=()):
    for key, value in node.items():
        if isinstance(value, dict):
            yield from leaves(value, path + (key,))
        else:
            yield path + (key,), value


def nested(path, value):
    for key in reversed(path):
        value = {key: value}
    return value


@unittest.skipUnless(shutil.which("helm"), "helm CLI is not installed")
class CoreConfigValuesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.defaults = yaml.safe_load((CHART / "values.yaml").read_text(encoding="utf-8"))["coreConfig"]
        cls.default_xml = render()

    def test_the_defaults_render_the_settings_the_package_has_always_deployed(self):
        for line in (
            '\t<submission ignoreStaleMessages="false" validateXml="false"/>',
            '\t<subscription reloadPersistent="false">',
            '\t<repository enable="true" numDbConnections="100" primaryKeyBatchSize="500" insertionBatchSize="500">',
            '\t<repeater connectionPoolAutoSize="false" enable="true" numDbConnections="400" periodMillis="3000" staleDelayMillis="15000">',
            '\t<dissemination smartRetry="false" enabled="true"/>',
            '\t\t<latestSA enable="true" />',
            '\t\t<queue missionUidLimit="2048" missionContentLimit="2048" />',
            '\t\t\t\t<nameEntry name="O" value="TAK"/>',
            '\t\t\t\t<nameEntry name="OU" value="UDS"/>',
            '\t\t\tvalidityDays="30"',
            '\t<federation allowFederatedDelete="false" allowMissionFederation="true" enableFederation="true">',
            '\t  <federation-server port="9000" v1enabled="true" v2port="9001" v2enabled="true">',
        ):
            with self.subTest(line=line.strip()):
                self.assertIn("\n" + line + "\n", self.default_xml)
        self.assertNotIn("federation-outgoing", self.default_xml)
        self.assertNotIn("federateCA", self.default_xml)
        self.assertNotIn("<!-- TAK_", self.default_xml)
        ET.fromstring(self.default_xml)

    def test_every_value_changes_the_rendered_file(self):
        samples = {
            list: {
                ("certificateSigning", "nameEntries"): [{"name": "O", "value": "Other"}],
                ("federation", "outgoing"): [{"name": "hub", "address": "hub.example.com", "port": 9102}],
                ("federation", "federateCAs"): [{"fingerprint": FINGERPRINT, "inboundGroups": ["__ANON__"]}],
            },
        }
        for path, value in leaves(self.defaults):
            with self.subTest(value=".".join(path)):
                if isinstance(value, bool):
                    changed = not value
                elif isinstance(value, int):
                    changed = value + 1
                else:
                    changed = samples[list][path]
                self.assertNotEqual(render({"coreConfig": nested(path, changed)}), self.default_xml)

    def test_federation_peers_render_in_schema_order(self):
        xml = render({"coreConfig": {"federation": {
            "outgoing": [
                {"name": "hub", "address": "hub.example.com", "port": 9102},
                {"name": "old", "address": "10.0.0.9", "port": 9000, "protocolVersion": 1,
                 "enabled": False, "reconnectInterval": 5},
            ],
            "federateCAs": [{"fingerprint": FINGERPRINT, "inboundGroups": ["__ANON__", "Blue"],
                             "outboundGroups": ["__ANON__"], "maxHops": 2}],
        }}})
        federation = ET.fromstring(xml).find(f"{NS}federation")
        self.assertEqual(
            [child.tag.removeprefix(NS) for child in federation],
            ["federation-server", "federation-outgoing", "federation-outgoing", "fileFilter", "federateCA"],
        )
        hub, old = federation.findall(f"{NS}federation-outgoing")
        self.assertEqual(hub.attrib, {"displayName": "hub", "address": "hub.example.com", "port": "9102",
                                      "enabled": "true", "protocolVersion": "2", "reconnectInterval": "30"})
        self.assertEqual((old.get("enabled"), old.get("protocolVersion"), old.get("reconnectInterval")),
                         ("false", "1", "5"))
        ca = federation.find(f"{NS}federateCA")
        self.assertEqual((ca.get("fingerprint"), ca.get("maxHops")), (FINGERPRINT, "2"))
        self.assertEqual([g.text for g in ca.findall(f"{NS}inboundGroup")], ["__ANON__", "Blue"])
        self.assertEqual([g.text for g in ca.findall(f"{NS}outboundGroup")], ["__ANON__"])

    def test_a_value_cannot_break_out_of_its_attribute(self):
        hostile = 'x"/><connector port="1" tls="false"/><y a="'
        xml = render({"coreConfig": {
            "certificateSigning": {"nameEntries": [{"name": "O", "value": hostile}]},
            "federation": {"outgoing": [{"name": hostile, "address": hostile, "port": 9102}]},
        }})
        root = ET.fromstring(xml)
        self.assertEqual(root.find(f".//{NS}nameEntry").get("value"), hostile)
        self.assertEqual(root.find(f".//{NS}federation-outgoing").get("address"), hostile)
        self.assertEqual(len(root.findall(f".//{NS}connector")), len(ET.fromstring(self.default_xml).findall(f".//{NS}connector")))

    def test_incomplete_or_malformed_peers_are_refused(self):
        cases = {
            "an outgoing connection with no address": {"outgoing": [{"name": "hub", "port": 9102}]},
            "a lower-case fingerprint": {"federateCAs": [{"fingerprint": FINGERPRINT.lower()}]},
            "a fingerprint without colons": {"federateCAs": [{"fingerprint": "AB" * 32}]},
        }
        for name, federation in cases.items():
            with self.subTest(case=name):
                with self.assertRaises(RuntimeError):
                    render({"coreConfig": {"federation": federation}})

    def test_the_file_has_no_marker_the_templates_do_not_fill(self):
        source = (CHART / "files/config/CoreConfig.xml").read_text(encoding="utf-8")
        templates = (CHART / "templates/prereqs.yaml").read_text(encoding="utf-8")
        import re
        for marker in set(re.findall(r"<!-- (TAK_[A-Z_]+) -->", source)):
            with self.subTest(marker=marker):
                self.assertIn(f'"<!-- {marker} -->"', templates)


if __name__ == "__main__":
    unittest.main()
