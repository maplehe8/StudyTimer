"""Create a shareable ZIP from the signed StudyTimer app bundle."""

import argparse
import plistlib
import stat
import subprocess
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


FILES = {
    "Contents/Info.plist",
    "Contents/MacOS/StudyTimer",
    "Contents/Resources/FluentEmoji-LICENSE.txt",
    "Contents/Resources/StudyTimer.icns",
    "Contents/_CodeSignature/CodeResources",
}


def package(app, destination):
    files = {p.relative_to(app).as_posix() for p in app.rglob("*") if p.is_file()}
    if files != FILES or any(p.is_symlink() for p in app.rglob("*")):
        raise SystemExit("Unexpected bundle contents. Rebuild in an empty directory.")
    subprocess.run(["codesign", "--verify", "--strict", "--all-architectures", app], check=True)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    filename = f"StudyTimer-{version}-macOS.zip"
    date = datetime.now(timezone.utc).date()
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination) as temp:
        staged = Path(temp) / filename
        with ZipFile(staged, "w") as archive:
            for relative in sorted(FILES):
                # Build ZIP headers from scratch so ownership, xattrs and source
                # timestamps never travel with the payload.
                entry = ZipInfo(f"StudyTimer.app/{relative}", (date.year, date.month, date.day, 0, 0, 0))
                entry.create_system = 3
                mode = 0o755 if relative == "Contents/MacOS/StudyTimer" else 0o644
                entry.external_attr = (stat.S_IFREG | mode) << 16
                entry.compress_type = ZIP_DEFLATED
                archive.writestr(entry, (app / relative).read_bytes())
        staged.replace(destination / filename)
    return destination / filename


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    print(package(args.app, args.destination))
