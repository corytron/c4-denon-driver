#!/usr/bin/env python3
"""Frozen surface check (docs/stage3-design.md section 5, design.md D19).

Reads src/realavr_x2600h/driver.xml (and the variable list of dn/surface.lua)
and compares it with docs/frozen-surface.json.

  python3 -I tools/frozen_surface.py           check (exit 1 on a failure)
  python3 -I tools/frozen_surface.py --write   regenerate the manifest

While the manifest says "frozen": false, any difference fails. Once it says
true, additions pass and a removal or a change fails, naming the item.
The variable list is read by running lua5.1 on dn/surface.lua; it is empty
when that file does not exist yet.
"""
import argparse
import json
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DRIVER = ROOT / "src" / "realavr_x2600h"
XML_PATH = DRIVER / "driver.xml"
MANIFEST = ROOT / "docs" / "frozen-surface.json"

LUA_SCRIPT = (
    'package.path = arg[1] .. "?.lua;" .. package.path\n'
    'local s = require("dn.surface")\n'
    'local function add(n, v)\n'
    '  io.write(tostring(v.name or n), "\\t", tostring(v.type), "\\n")\n'
    'end\n'
    'for k, v in ipairs(s.VARIABLES or {}) do add(k, v) end\n'
)


def text(el, tag, default=""):
    child = el.find(tag)
    if child is None or child.text is None:
        return default
    return child.text.strip()


def items(el):
    box = el.find("items")
    if box is None:
        return []
    return [(i.text or "").strip() for i in box.findall("item")]


def extract_xml(root):
    """Return the surface of a parsed driver.xml (an Element) as a dict."""
    out = {}
    out["proxies"] = {
        p.get("proxybindingid", ""): {"name": p.get("name", ""), "type": (p.text or "").strip()}
        for p in root.findall("./proxies/proxy")
    }
    conns = {}
    for c in root.findall("./connections/connection"):
        conns[text(c, "id")] = {
            "name": text(c, "connectionname"),
            "type": text(c, "type"),
            "proxybindingid": c.get("proxybindingid", ""),
            "classes": sorted(
                text(k, "classname") for k in c.findall("./classes/class")
            ),
        }
    out["connections"] = conns
    caps = {}
    for c in root.findall("./capabilities/*"):
        kids = list(c)
        if kids:
            caps[c.tag] = {
                # <surround_mode><id>N</id><name>X</name></surround_mode>: id -> name, so every id is frozen
                (k.get("id") or text(k, "id") or k.tag): (text(k, "name") or (k.text or "").strip())
                for k in kids
            }
        else:
            caps[c.tag] = (c.text or "").strip()
    out["capabilities"] = caps
    out["properties"] = {
        text(p, "name"): {"type": text(p, "type")}
        for p in root.findall("./config/properties/property")
    }
    out["actions"] = {
        text(a, "name"): {"command": text(a, "command")}
        for a in root.findall("./config/actions/action")
    }
    cmds = {}
    for c in root.findall("./config/commands/command"):
        params = {}
        for p in c.findall("./params/param"):
            entry = {"type": text(p, "type")}
            vals = items(p)
            if vals:
                entry["values"] = vals
            params[text(p, "name")] = entry
        cmds[text(c, "name")] = {"params": params}
    out["commands"] = cmds
    out["events"] = {
        text(e, "id"): {"name": text(e, "name")}
        for e in root.findall("./events/event")
    }
    conds = {}
    for c in root.findall("./config/conditionals/conditional") + root.findall("./conditionals/conditional"):
        entry = {"type": text(c, "type")}
        vals = items(c)
        if vals:
            entry["values"] = vals
        conds[text(c, "name")] = entry
    out["conditionals"] = conds
    return out


def read_variables(driver_dir=DRIVER):
    """["NAME:TYPE", ...] in AddVariable order, from dn/surface.lua via lua5.1 (empty if absent).

    A list, so that a reorder is a change: variable ids follow the order they are added in."""
    if not (driver_dir / "dn" / "surface.lua").exists():
        return []
    res = subprocess.run(
        ["lua5.1", "-e", LUA_SCRIPT.replace("arg[1]", repr(str(driver_dir) + "/")), "-"],
        input="", capture_output=True, text=True, check=False,
    )
    if res.returncode != 0:
        raise SystemExit("frozen_surface: lua5.1 failed reading dn/surface.lua:\n" + res.stderr)
    out = []
    for line in res.stdout.splitlines():
        name, _, vtype = line.partition("\t")
        out.append(name + ":" + vtype)
    return out


def build_surface(xml_path=XML_PATH, driver_dir=DRIVER):
    surface = extract_xml(ET.parse(xml_path).getroot())
    surface["variables"] = read_variables(driver_dir)
    return surface


def flatten(value, path=""):
    """Yield (path, scalar-or-list) leaves of a nested dict."""
    if isinstance(value, dict):
        for k in sorted(value):
            yield from flatten(value[k], f"{path}/{k}")
    else:
        yield path, value


def diff(old, new, path=""):
    """Return (removed_or_changed, added) as lists of readable strings."""
    bad, added = [], []
    if isinstance(old, dict) and isinstance(new, dict):
        for k in sorted(set(old) | set(new)):
            sub = f"{path}/{k}"
            if k not in new:
                bad.append(f"removed {sub}")
            elif k not in old:
                added.append(f"added {sub}")
            else:
                b, a = diff(old[k], new[k], sub)
                bad += b
                added += a
    elif isinstance(old, list) and isinstance(new, list):
        for v in old:
            if v not in new:
                bad.append(f"removed {path} value {v!r}")
        for v in new:
            if v not in old:
                added.append(f"added {path} value {v!r}")
        common = [v for v in old if v in new]
        if common != [v for v in new if v in old]:
            bad.append(f"reordered {path}")
    elif old != new:
        bad.append(f"changed {path}: {old!r} -> {new!r}")
    return bad, added


def check(manifest, surface):
    """Return (ok, messages)."""
    bad, added = diff(manifest.get("surface", {}), surface)
    if not manifest.get("frozen", False):
        msgs = bad + added
        return (not msgs), [m + " (surface not frozen: run with --write)" for m in msgs]
    return (not bad), bad


def make_manifest(surface, frozen=False):
    return {"frozen": frozen, "surface": surface}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--write", action="store_true", help="regenerate the manifest")
    ap.add_argument("--xml", default=str(XML_PATH))
    ap.add_argument("--manifest", default=str(MANIFEST))
    args = ap.parse_args(argv)
    manifest_path = Path(args.manifest)
    surface = build_surface(Path(args.xml))
    if args.write:
        frozen = False
        if manifest_path.exists():
            frozen = json.loads(manifest_path.read_text()).get("frozen", False)
        if frozen:
            bad, _ = diff(json.loads(manifest_path.read_text())["surface"], surface)
            if bad:
                print("frozen: refusing to write over a removal or change:", file=sys.stderr)
                for m in bad:
                    print("  " + m, file=sys.stderr)
                return 1
        manifest_path.write_text(
            json.dumps(make_manifest(surface, frozen), indent=1, sort_keys=True) + "\n"
        )
        print(f"wrote {manifest_path}")
        return 0
    if not manifest_path.exists():
        print(f"frozen: {manifest_path} missing; run with --write", file=sys.stderr)
        return 1
    ok, msgs = check(json.loads(manifest_path.read_text()), surface)
    for m in msgs:
        print(m)
    if not ok:
        print("frozen surface check FAILED")
        return 1
    print("frozen surface ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
