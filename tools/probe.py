#!/usr/bin/env python3
"""Read-only probe of a Denon AVR's web and HEOS interfaces (issue #3).

    python3 -I tools/probe.py --host <receiver> --out local/probe-<date>

Reads only:
- the UPnP description (port 60006);
- Deviceinfo.xml on ports 80, 8080, 10080;
- AppCommand.xml / AppCommand0300.xml "Get…" queries;
- the HEOS CLI on TCP 1255 (heart_beat, get_players).

It never opens telnet (TCP 23): the receiver allows one telnet client, and the
installed driver holds it. Every query is a read and changes nothing on the
receiver.

Raw answers are written to --out (keep it under local/: they hold the
receiver's address, serial and MACs). The summary on stdout replaces the
address with the placeholder 10.0.2.170. Standard library only.
"""

import argparse
import json
import os
import re
import socket
import sys
import urllib.error
import urllib.request

PLACEHOLDER = "10.0.2.170"
TIMEOUT = 4

APP1 = [
    "GetFriendlyName",
    "GetAllZonePowerStatus",
    "GetAllZoneSource",
    "GetAllZoneVolume",
    "GetAllZoneMuteStatus",
    "GetSurroundModeStatus",
    "GetToneControl",
    "GetECO",
    "GetDimmer",
    "GetAutoStandby",
    "GetQuickSelectName",
    "GetRenameSource",
]
APP3 = [
    ("GetAudioInfo", ["inputmode", "output", "signal", "sound", "fs"]),
    ("GetVideoInfo", ["videooutput", "hdmisigin", "hdmisigout"]),
    ("GetAudyssey", ["dynamiceq", "reflevoffset", "dynamicvol", "multeq"]),
    ("GetSoundMode", ["movie", "music", "game", "pure"]),
    ("GetActiveSpeaker", ["activespall"]),
    ("GetInputSignal", ["inputsigall"]),
]


def save(out, name, data):
    with open(os.path.join(out, name), "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode())


def http(url, body=None):
    req = urllib.request.Request(url, data=body, method="POST" if body else "GET")
    if body:
        req.add_header("Content-Type", "text/xml")
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()
    except (OSError, urllib.error.URLError) as e:
        return None, str(e).encode()


def app1_body(names):
    return ("<?xml version=\"1.0\" encoding=\"utf-8\"?><tx>"
            + "".join('<cmd id="1">%s</cmd>' % n for n in names) + "</tx>").encode()


def app3_body(name, params):
    plist = "".join('<param name="%s"/>' % p for p in params)
    return ('<?xml version="1.0" encoding="utf-8"?><tx><cmd id="3"><name>%s</name><list>%s</list></cmd></tx>'
            % (name, plist)).encode()


def heos(host, out):
    lines = []
    try:
        with socket.create_connection((host, 1255), timeout=TIMEOUT) as s:
            s.settimeout(TIMEOUT)
            buf = b""
            for cmd in ("heos://system/heart_beat", "heos://player/get_players"):
                s.sendall((cmd + "\r\n").encode())
                while not buf.endswith(b"\r\n"):
                    chunk = s.recv(65536)
                    if not chunk:
                        break
                    buf += chunk
                lines.append(buf.decode(errors="replace").strip())
                buf = b""
    except OSError as e:
        return "error: %s" % e
    save(out, "heos.txt", "\n".join(lines))
    summary = []
    for line in lines:
        try:
            j = json.loads(line)
            h = j.get("heos", {})
            summary.append("%s -> %s" % (h.get("command"), h.get("result")))
            for p in j.get("payload", []) or []:
                summary.append("  player: model=%s version=%s" % (p.get("model"), p.get("version")))
        except ValueError:
            summary.append("unparsed: %s" % line[:80])
    return "\n".join(summary)


def short(data, n=160):
    t = data.decode(errors="replace") if isinstance(data, bytes) else data
    return re.sub(r"\s+", " ", t)[:n]


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--host", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    rep = []

    st, body = http("http://%s:60006/upnp/desc/aios_device/aios_device.xml" % a.host)
    save(a.out, "upnp.xml", body)
    m = re.search(rb"<modelName>([^<]*)</modelName>", body or b"")
    rep.append("UPnP 60006: %s model=%s" % (st, m.group(1).decode() if m else "?"))

    web = None
    for port in (80, 8080, 10080):
        st, body = http("http://%s:%d/goform/Deviceinfo.xml" % (a.host, port))
        save(a.out, "deviceinfo-%d.xml" % port, body)
        api = re.search(rb"<CommApiVers>([^<]*)<", body or b"")
        rep.append("Deviceinfo :%d -> %s CommApiVers=%s" % (port, st, api.group(1).decode() if api else "-"))
        if st == 200 and web is None:
            web = port

    if web is None:
        rep.append("no web port answered; AppCommand skipped")
    else:
        for name in APP1:
            st, body = http("http://%s:%d/goform/AppCommand.xml" % (a.host, web), app1_body([name]))
            save(a.out, "app1-%s.xml" % name, body)
            rep.append("AppCommand %s -> %s %s" % (name, st, short(body)))
        for name, params in APP3:
            st, body = http("http://%s:%d/goform/AppCommand0300.xml" % (a.host, web), app3_body(name, params))
            save(a.out, "app3-%s.xml" % name, body)
            rep.append("AppCommand0300 %s -> %s %s" % (name, st, short(body)))

    rep.append("HEOS 1255:\n" + heos(a.host, a.out))
    text = "\n".join(rep).replace(a.host, PLACEHOLDER)
    save(a.out, "SUMMARY.txt", text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
