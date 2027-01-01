#!/usr/bin/env python3
"""Aggiunge un .ipa alla sorgente per AltStore e SideStore (specs/010-ios-app/contracts/sideload-source.md).

Uso: make_ios_source.py <file.ipa> <novità.txt> <source.json da scrivere> [source.json attuale]

AltStore rifiuta l'app se versione o permessi non corrispondono al file: qui si leggono dal file, mai da altrove.
"""
import datetime
import json
import os
import plistlib
import re
import sys
import zipfile

BASE = "https://github.com/nardiiiii/ClaudeCollection/releases/download/ios/"
BUNDLE = "local.claudeprojects.ios"
MOST = 10


def read(ipa):
    with zipfile.ZipFile(ipa) as z:
        names = z.namelist()
        plists = [n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)]
        if len(plists) != 1:
            sys.exit("L'.ipa deve contenere una sola app.")
        # Una firma porterebbe con sé l'account di chi compila.
        if any("embedded.mobileprovision" in n or "/_CodeSignature/" in n for n in names):
            sys.exit("L'.ipa non deve essere firmato.")
        # I percorsi di chi compila restano nell'eseguibile: su GitHub sono di "runner", altrove hanno il nome di una persona.
        if any(re.search(rb"/Users/(?!runner/|Shared/)[^/\x00]+/", z.read(n)) for n in names if not n.endswith("/")):
            sys.exit("L'.ipa contiene percorsi di un computer personale: va creato su GitHub.")
        return plistlib.loads(z.read(plists[0]))


def main():
    if len(sys.argv) not in (4, 5):
        sys.exit(__doc__)
    ipa, news, out = sys.argv[1:4]
    info = read(ipa)
    if info["CFBundleIdentifier"] != BUNDLE:
        sys.exit(f"Identificativo inatteso: {info['CFBundleIdentifier']}. Cambiarlo farebbe perdere il collegamento.")
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or os.path.basename(ipa) != f"ClaudeCollection-{version}.ipa":
        sys.exit(f"Nome del file e versione non corrispondono: {os.path.basename(ipa)}, {version}")
    with open(news, encoding="utf-8") as f:
        text = f.read().strip()

    before = []
    if len(sys.argv) == 5:
        with open(sys.argv[4], encoding="utf-8") as f:
            before = json.load(f)["apps"][0]["versions"]
    if any(v["version"] == version for v in before):
        sys.exit(f"La versione {version} è già nella sorgente.")

    def number(v):
        return [int(n) for n in v["version"].split(".")]

    new = {
        "version": version,
        "buildVersion": info["CFBundleVersion"],
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": text,
        "downloadURL": BASE + os.path.basename(ipa),
        "size": os.path.getsize(ipa),
        "minOSVersion": info["MinimumOSVersion"],
    }
    if before and number(new) < max(map(number, before)):
        sys.exit(f"La versione {version} è più vecchia di quella già pubblicata.")
    source = {
        "name": "ClaudeCollection",
        "subtitle": "I tuoi progetti di Claude Code, dal telefono",
        "iconURL": BASE + "icon.png",
        "website": "https://github.com/nardiiiii/ClaudeCollection",
        "apps": [{
            "name": "ClaudeCollection",
            "bundleIdentifier": BUNDLE,
            "developerName": "nardiiiii",
            "subtitle": "Chat, file e Git del tuo Mac",
            "localizedDescription": "Segue dal vivo le chat di Claude Code, i file e lo stato Git dei progetti sul tuo Mac, e scrive a Claude. "
                                    "Serve ClaudeCollection aperta sul Mac; da fuori casa serve WireGuard.",
            "iconURL": BASE + "icon.png",
            "category": "developer",
            "versions": ([new] + before)[:MOST],
            "appPermissions": {
                "entitlements": [],
                "privacy": {k: v for k, v in sorted(info.items()) if re.fullmatch(r"NS\w+UsageDescription", k)},
            },
        }],
        "news": [],
    }
    with open(out, "w", encoding="utf-8") as f:
        json.dump(source, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"Sorgente pronta: {version}")


main()
