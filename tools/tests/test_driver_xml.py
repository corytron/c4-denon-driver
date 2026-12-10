"""driver.xml structure checks (#33): every proxy has its proxy-binding connection."""
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

XML = Path(__file__).resolve().parents[2] / "src" / "realavr_x2600h" / "driver.xml"

PROXY_CLASS = {"receiver": "RECEIVER", "tuner": "TUNER", "media_player": "MEDIA_PLAYER"}


class DriverXmlTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root = ET.parse(XML).getroot()
        cls.proxies = {p.get("proxybindingid"): p.text.strip() for p in cls.root.find("proxies")}
        cls.connections = cls.root.find("connections").findall("connection")

    def test_each_proxy_has_its_binding_connection(self):
        by_id = {c.findtext("id"): c for c in self.connections}
        for pid, kind in self.proxies.items():
            c = by_id.get(pid)
            self.assertIsNotNone(c, f"proxy {pid} ({kind}) has no <connection> with id {pid}")
            self.assertEqual("2", c.findtext("type"), pid)
            self.assertEqual("False", c.findtext("consumer"), pid)
            classes = [x.findtext("classname") for x in c.iter("class")]
            self.assertEqual([PROXY_CLASS[kind]], classes, pid)

    def test_every_proxied_connection_names_a_declared_proxy(self):
        for c in self.connections:
            pid = c.get("proxybindingid")
            if pid is not None:
                self.assertIn(pid, self.proxies, c.findtext("id"))

    def test_rooms_can_select_inputs(self):
        # #36: without discrete input select, Director sends the receiver no SET_INPUT at all.
        caps = self.root.find("capabilities")
        self.assertEqual("True", caps.findtext("has_discrete_input_select"))
        self.assertEqual("False", caps.findtext("has_toad_input_select"))

    def test_connection_ids_are_unique(self):
        ids = [c.findtext("id") for c in self.connections]
        self.assertEqual(len(ids), len(set(ids)))


if __name__ == "__main__":
    unittest.main()
