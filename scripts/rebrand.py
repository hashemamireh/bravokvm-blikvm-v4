#!/usr/bin/env python3
"""Replace PiKVM's branding with bravoKVM's in a root filesystem.

    rebrand.py <root> [<assets>]      assets default: branding/web next to scripts/

Run by build-rootfs.sh on the built rootfs. It is idempotent, so it can also
be run on a live board (as root, between `rw` and `ro`) to try changes.

PiKVM is a registered trademark, and we ship PiKVM's kvmd on hardware PiKVM
does not make, so the device presents itself as bravoKVM. What changes:
  - web UI: logo, icons, page titles, the device's name in messages, and the
    credits line, which becomes "bravoKVM | a port of PiKVM's kvmd for the
    BliKVM v4"
  - web UI: the slogan, and a copyright line for our changes under kvmd's own,
    whose link goes to kvmd's repository instead of its author's mailbox
  - web UI: the Support link, which goes to our issues: PiKVM does not support
    this hardware
  - `rw` / `ro` banners, the self-signed TLS certificate's subject, and the
    name the device announces over mDNS
What stays, on purpose:
  - links to docs.pikvm.org: the documentation applies unchanged
  - credits and PiKVM's own messages about the PiKVM project, its donations
    and its products (PiKVM Switch)
  - copyright notices and licence headers (GPL-3.0 sections 4 and 5)
  - the mDNS service type _pikvm._tcp, which PiKVM's apps look for
The USB device and drive names come from otg.manufacturer and otg.product in
packages/kvmd-platform-blikvm-v4/files/usr/lib/kvmd/main.yaml.
On devices, the platform package's pacman hook reruns this after kvmd updates.

These are changes to GPL-3.0 files, so every changed file gets a notice saying
so (GPL-3.0 section 5a).
"""
import os
import re
import shutil
import sys

ROOT = sys.argv[1]
ASSETS = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "branding", "web")
NAME = "bravoKVM"
URL = "https://github.com/hashemamireh/bravokvm-blikvm-v4"
WEB = os.path.join(ROOT, "usr/share/kvmd/web")
NOTICE = "Modified by bravoKVM: PiKVM branding replaced; see scripts/rebrand.py in " + URL

# Lines mentioning PiKVM that are about the PiKVM project, not this device.
KEEP = re.compile(r"PiKVM Project|PiKVM project|PiKVM Switch|PiKVM daemon|PiKVM is created|DIY PiKVM"
                  r"|keep PiKVM open|Shortcuts Composer|Reverse proxy over PiKVM|a port of|Powered by|PiKVM branding|\(PiKVM's kvmd\)")

SLOGAN = "The Open Source KVM over IP"
AUTHOR_MAIL = 'href="mailto:mdevaev@gmail.com"'
SUPPORT = 'href="https://pikvm.org/support"'

changed = []


def edit(rel, fn):
    path = os.path.join(ROOT, rel)
    with open(path, encoding="utf-8") as f:
        old = f.read()
    new = fn(old)
    if new != old:
        with open(path, "w", encoding="utf-8") as f:
            f.write(new)
        changed.append(rel)


def notice(text, rel):
    if NOTICE in text:
        return text
    if rel.endswith(".html"):
        return text.replace("<!DOCTYPE html>\n", f"<!DOCTYPE html>\n<!-- {NOTICE} -->\n", 1)
    if rel.endswith(".js"):
        return f"// {NOTICE}\n" + text
    if text.startswith("#!"):
        first, rest = text.split("\n", 1)
        return f"{first}\n# {NOTICE}\n{rest}"
    return text   # JSON (site.webmanifest) cannot carry a comment


def device_name(text):
    """PiKVM -> bravoKVM where it names this device."""
    return "\n".join(line if KEEP.search(line) else line.replace("PiKVM", NAME) for line in text.split("\n"))


def web_page(rel):
    def fn(text):
        new = device_name(text)
        # Logo links and the credits line.
        new = new.replace('<a href="https://pikvm.org" target="_blank"><img', f'<a href="{URL}" target="_blank"><img')
        credit = (f'<a target="_blank" href="{URL}">{NAME}</a>&nbsp; | &nbsp;a port of '
                  '<a target="_blank" href="https://pikvm.org">PiKVM</a>\'s kvmd for the BliKVM v4')
        new = new.replace('<a target="_blank" href="https://pikvm.org">PiKVM Project</a>', credit)
        # The first version's wording, on boards rebranded before the change.
        new = re.sub(r'<a target="_blank" href="[^"]*">bravoKVM</a>&nbsp; \| &nbsp;Powered by '
                     r'<a target="_blank" href="https://pikvm.org">PiKVM</a>\'s kvmd', lambda m: credit, new)
        new = new.replace("https://github.com/hashemamireh/blikvm-v4-open", URL)
        new = new.replace(SUPPORT, f'href="{URL}/issues"')
        # The header of the main page and of the KVM page's About box.
        new = new.replace(f">{SLOGAN}<", ' style="white-space: nowrap">Open-source firmware for the BliKVM v4<')
        new = re.sub(r'^( *)<tr>\n( *<td class="copyright" colspan="2">Copyright &copy; [0-9-]+ <a target="_blank" )'
                     + AUTHOR_MAIL + r'>Maxim Devaev</a></td>\n *</tr>\n',
                     lambda m: f'{m[1]}<tr>\n{m[2]}href="https://github.com/pikvm/kvmd">Maxim Devaev</a> (PiKVM\'s kvmd)</td>\n'
                               f'{m[1]}</tr>\n{m[1]}<tr>\n{m[1]}  <td class="copyright" colspan="2">Changes &copy; 2026 '
                               f'<a target="_blank" href="{URL}">Hashem Amireh</a></td>\n{m[1]}</tr>\n',
                     new, flags=re.M)
        return notice(new, rel) if new != text else text
    edit(rel, fn)


# --- web UI ------------------------------------------------------------------
for name, dest in [("logo.svg", "share/svg/logo.svg"), ("favicon.svg", "share/svg/favicon.svg"),
                   ("favicon.ico", "favicon.ico"), ("favicon-16x16.png", "share/favicon-16x16.png"),
                   ("favicon-32x32.png", "share/favicon-32x32.png"), ("apple-touch-icon.png", "share/apple-touch-icon.png"),
                   ("android-chrome-192x192.png", "share/android-chrome-192x192.png")]:
    shutil.copyfile(os.path.join(ASSETS, name), os.path.join(WEB, dest))
    changed.append("usr/share/kvmd/web/" + dest)

for dirpath, _, files in os.walk(WEB):
    for f in sorted(files):
        if f.endswith((".html", ".js")):
            web_page(os.path.relpath(os.path.join(dirpath, f), ROOT))
edit("usr/share/kvmd/web/share/site.webmanifest", lambda t: t.replace('"PiKVM"', f'"{NAME}"'))

# --- system --------------------------------------------------------------------
for rel in ("usr/bin/rw", "usr/bin/ro"):
    edit(rel, lambda t, rel=rel: notice(t.replace("=== PiKVM is in", f"=== {NAME} is in"), rel)
         if "=== PiKVM is in" in t else t)
edit("usr/bin/kvmd-gencert", lambda t: notice(t.replace("/O=PiKVM/OU=PiKVM/", f"/O={NAME}/OU={NAME}/"), "x.sh")
     if "/O=PiKVM/OU=PiKVM/" in t else t)
edit("usr/bin/kvmd-bootconfig", lambda t: notice(
    t.replace("description=PiKVM Web Server", f"description={NAME} Web Server")
     .replace(">pikvm-$_serial.local<", f">{NAME.lower()}-$_serial.local<"), "x.sh")
     if "description=PiKVM Web Server" in t else t)

# Anything left that names the device as PiKVM in the web UI is a miss, and so
# are the slogan, the author's address and PiKVM's support page: PiKVM changed
# the lines around them.
left = []
for dirpath, _, files in os.walk(WEB):
    for f in files:
        if f.endswith((".html", ".js", ".webmanifest")):
            p = os.path.join(dirpath, f)
            for n, line in enumerate(open(p, encoding="utf-8"), 1):
                if ("PiKVM" in line and not KEEP.search(line)) \
                        or any(s in line for s in (SLOGAN, AUTHOR_MAIL, SUPPORT)):
                    left.append(f"{os.path.relpath(p, ROOT)}:{n}: {line.strip()[:100]}")
print(f"rebrand: {len(set(changed))} files changed")
if left:
    print("rebrand: PiKVM's branding is still in:\n  " + "\n  ".join(left))
    sys.exit(1)
