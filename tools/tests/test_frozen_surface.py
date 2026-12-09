import sys
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import frozen_surface as fs  # noqa: E402

BASE = """<devicedata>
<proxies><proxy proxybindingid="5001" name="A" primary="True">receiver</proxy></proxies>
<capabilities><audio_consumer_count>13</audio_consumer_count></capabilities>
<connections><connection proxybindingid="5001"><id>7000</id><connectionname>Main</connectionname>
<type>7</type><classes><class><classname>HDMI</classname></class></classes></connection></connections>
<config>
<properties><property><name>P</name><type>STRING</type></property></properties>
<actions><action><name>Reconnect</name><command>Reconnect</command></action></actions>
<commands>%s</commands>
</config>
<events>%s</events>
<conditionals></conditionals>
</devicedata>"""

CMD = ("<command><name>Dimmer</name><params><param><name>Level</name><type>LIST</type>"
       "<items><item>Bright</item><item>Dim</item></items></param></params></command>")
EVT = "<event><id>1</id><name>Dimmer Changed</name></event>"


def surf(cmds=CMD, evts=EVT, mutate=None):
    s = fs.extract_xml(ET.fromstring(BASE % (cmds, evts)))
    s["variables"] = {"DIMMER": {"type": "STRING"}}
    if mutate:
        mutate(s)
    return s


class FrozenSurfaceTest(unittest.TestCase):
    def manifest(self, frozen):
        return fs.make_manifest(surf(), frozen)

    def test_same_input_passes(self):
        for frozen in (False, True):
            ok, msgs = fs.check(self.manifest(frozen), surf())
            self.assertTrue(ok, msgs)

    def test_frozen_addition_passes(self):
        new = surf(evts=EVT + "<event><id>2</id><name>New</name></event>")
        ok, msgs = fs.check(self.manifest(True), new)
        self.assertTrue(ok, msgs)

    def test_frozen_added_list_value_passes(self):
        new = surf(cmds=CMD.replace("</items>", "<item>Dark</item></items>"))
        ok, _ = fs.check(self.manifest(True), new)
        self.assertTrue(ok)

    def test_frozen_removal_fails(self):
        ok, msgs = fs.check(self.manifest(True), surf(evts=""))
        self.assertFalse(ok)
        self.assertIn("removed /events/1", msgs)

    def test_frozen_removed_list_value_fails(self):
        new = surf(cmds=CMD.replace("<item>Dim</item>", ""))
        ok, msgs = fs.check(self.manifest(True), new)
        self.assertFalse(ok)
        self.assertTrue(any("Dim" in m for m in msgs))

    def test_frozen_changed_type_fails(self):
        new = surf(cmds=CMD.replace("LIST", "STRING"))
        ok, msgs = fs.check(self.manifest(True), new)
        self.assertFalse(ok)
        self.assertTrue(any("/commands/Dimmer/params/Level/type" in m for m in msgs))

    def test_frozen_changed_variable_type_fails(self):
        def mut(s):
            s["variables"]["DIMMER"]["type"] = "NUMBER"
        ok, msgs = fs.check(self.manifest(True), surf(mutate=mut))
        self.assertFalse(ok)
        self.assertTrue(any("/variables/DIMMER/type" in m for m in msgs))

    def test_unfrozen_any_change_fails(self):
        added = surf(evts=EVT + "<event><id>2</id><name>New</name></event>")
        ok, _ = fs.check(self.manifest(False), added)
        self.assertFalse(ok)
        ok, _ = fs.check(self.manifest(False), surf(evts=""))
        self.assertFalse(ok)

    def test_empty_regions(self):
        s = surf(cmds="", evts="")
        self.assertEqual(s["commands"], {})
        self.assertEqual(s["events"], {})
        self.assertEqual(s["conditionals"], {})
        ok, msgs = fs.check(fs.make_manifest(s, False), s)
        self.assertTrue(ok, msgs)

    def test_surround_capability_as_id_to_name(self):
        xml = ("<devicedata><capabilities><surround_modes>"
               '<mode id="21603">Matrix</mode></surround_modes></capabilities></devicedata>')
        s = fs.extract_xml(ET.fromstring(xml))
        self.assertEqual(s["capabilities"]["surround_modes"], {"21603": "Matrix"})


if __name__ == "__main__":
    unittest.main()
