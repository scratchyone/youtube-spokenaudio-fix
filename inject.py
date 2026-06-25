#!/usr/bin/env python3
"""
Inject SpokenAudioFix.dylib into a (decrypted) YouTube .ipa.

Copies the dylib into Payload/<App>.app/Frameworks/ and adds an LC_LOAD_DYLIB
to the main executable so it loads at launch. The existing (now-invalid) code
signature is stripped — re-sign the output with Feather / Sideloadly / zsign.

Requires: pip install lief

Usage:
    python3 inject.py YouTube.ipa build/SpokenAudioFix.dylib -o YouTube-SpokenAudioFix.ipa
"""
import argparse, os, plistlib, shutil, subprocess, sys, tempfile, zipfile

try:
    import lief
except ImportError:
    sys.exit("Need lief:  pip install lief")

LOAD_NAME = "@executable_path/Frameworks/SpokenAudioFix.dylib"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("dylib")
    ap.add_argument("-o", "--out", default="injected.ipa")
    args = ap.parse_args()

    work = tempfile.mkdtemp(prefix="saf-")
    try:
        with zipfile.ZipFile(args.ipa) as z:
            z.extractall(work)

        apps = [d for d in os.listdir(os.path.join(work, "Payload"))
                if d.endswith(".app")]
        if not apps:
            sys.exit("No .app inside Payload/")
        app = os.path.join(work, "Payload", apps[0])

        with open(os.path.join(app, "Info.plist"), "rb") as f:
            exe = plistlib.load(f)["CFBundleExecutable"]
        binary = os.path.join(app, exe)

        fw = os.path.join(app, "Frameworks")
        os.makedirs(fw, exist_ok=True)
        shutil.copy2(args.dylib, os.path.join(fw, "SpokenAudioFix.dylib"))
        print(f"[*] copied dylib -> Frameworks/SpokenAudioFix.dylib")

        fat = lief.MachO.parse(binary)
        b = fat.at(0)
        if any(LOAD_NAME == l.name for l in b.libraries):
            print("[*] load command already present")
        else:
            b.remove_signature()
            b.add_library(LOAD_NAME)
            fat.write(binary)
            print(f"[*] injected LC_LOAD_DYLIB into {exe} (signature stripped)")

        # repackage, preserving symlinks
        out = os.path.abspath(args.out)
        if os.path.exists(out):
            os.remove(out)
        subprocess.check_call(["zip", "-qr", "-y", out, "Payload"], cwd=work)
        print(f"[*] wrote {out}")
        print("[*] now sign with Feather / Sideloadly and install")
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
