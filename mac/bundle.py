#!/usr/bin/env python3
"""Glassline.app from a native macOS build: copies every library the program needs that macOS does not have
into Contents/Frameworks, points the references at @rpath and signs the result ad hoc."""
import argparse
import glob
import os
import re
import shutil
import subprocess
import sys

SYSTEM = ("/usr/lib/", "/System/")


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def references(path):
    own = [line.strip() for line in run("otool", "-D", path).splitlines()[1:]]
    out = []
    for line in run("otool", "-L", path).splitlines()[1:]:
        ref = line.strip().split(" (compatibility")[0]
        if ref and ref not in own:
            out.append(ref)
    return out


def rpaths(path):
    return re.findall(r"cmd LC_RPATH\n\s+cmdsize \d+\n\s+path (.+?) \(offset", run("otool", "-l", path))


def find(ref, source, search):
    """The file a reference of the library at `source` means, or None for one macOS provides."""
    if ref.startswith(SYSTEM):
        return None
    here = os.path.dirname(source)
    if ref.startswith("@loader_path/"):
        candidates = [os.path.join(here, ref[len("@loader_path/"):])]
    elif ref.startswith(("@rpath/", "@executable_path/")):
        tail = ref.split("/", 1)[1]
        dirs = [here] + [r.replace("@loader_path", here) for r in rpaths(source)] + search
        candidates = [os.path.join(d, tail) for d in dirs] + [os.path.join(d, os.path.basename(tail)) for d in dirs]
    else:
        candidates = [ref]
    for c in candidates:
        if os.path.isfile(c):
            return os.path.realpath(c)
    sys.exit("%s: %s is not found" % (source, ref))


def licenses(source, out):
    """Homebrew keeps a formula's licence next to it: Cellar/<formula>/<version>/."""
    m = re.match(r"(.*/Cellar/([^/]+)/[^/]+)/", source)
    if not m:
        return
    for f in glob.glob(m.group(1) + "/*"):
        if os.path.isfile(f) and re.match(r"(COPYING|LICEN[SC]E|NOTICE|FTL)", os.path.basename(f), re.I):
            os.makedirs(os.path.join(out, m.group(2)), exist_ok=True)
            shutil.copy(f, os.path.join(out, m.group(2)))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--app", required=True, help="Glassline.app, with the program already in Contents/MacOS")
    ap.add_argument("--program", required=True, help="the program's name in Contents/MacOS")
    ap.add_argument("--add", action="append", default=[], metavar="FILE[=NAME]",
                    help="a library the program loads by name at run time")
    ap.add_argument("--search", action="append", default=[], help="a folder to look for @rpath libraries in")
    args = ap.parse_args()
    frameworks = os.path.join(args.app, "Contents", "Frameworks")
    notices = os.path.join(args.app, "Contents", "Resources", "licenses")
    os.makedirs(frameworks, exist_ok=True)
    program = os.path.join(args.app, "Contents", "MacOS", args.program)

    copied = {}  # name in Frameworks -> where it came from
    queue = [(program, program)]

    def take(source, name):
        if name in copied:
            return
        dest = os.path.join(frameworks, name)
        shutil.copyfile(source, dest)
        os.chmod(dest, 0o755)
        run("install_name_tool", "-id", "@rpath/" + name, dest)
        copied[name] = source
        licenses(source, notices)
        queue.append((dest, source))

    for item in args.add:
        source, _, name = item.partition("=")
        take(os.path.realpath(source), name or os.path.basename(source))
    for old in rpaths(program):
        run("install_name_tool", "-delete_rpath", old, program)
    run("install_name_tool", "-add_rpath", "@executable_path/../Frameworks", program)
    while queue:
        dest, source = queue.pop(0)
        for ref in references(dest):
            found = find(ref, source, args.search)
            if not found:
                continue
            name = os.path.basename(ref)
            take(found, name)
            if ref != "@rpath/" + name:
                run("install_name_tool", "-change", ref, "@rpath/" + name, dest)
        if dest != program:
            for old in rpaths(dest):
                if old.startswith("/"):
                    run("install_name_tool", "-delete_rpath", old, dest)

    for name in sorted(copied):
        dest = os.path.join(frameworks, name)
        left = [r for r in references(dest) if not r.startswith(SYSTEM + ("@rpath/",))]
        if left:
            sys.exit("%s still refers to %s" % (name, ", ".join(left)))
        run("codesign", "--force", "--sign", "-", "--timestamp=none", dest)
    left = [r for r in references(program) if not r.startswith(SYSTEM + ("@rpath/",))]
    if left:
        sys.exit("%s still refers to %s" % (args.program, ", ".join(left)))
    run("codesign", "--force", "--sign", "-", "--timestamp=none", args.app)
    run("codesign", "--verify", "--deep", "--strict", args.app)
    print("%s: %d libraries" % (args.app, len(copied)))


if __name__ == "__main__":
    main()
