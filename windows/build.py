"""Build and package both Windows editions on macOS."""

import argparse
import base64
import re
import shutil
import struct
import subprocess
import uuid
from datetime import date
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


SOURCE = Path(__file__).resolve().parent
ROOT = SOURCE.parent
BUILD = ROOT / "build" / "windows"
DIST = ROOT / "dist"
RESOURCES = SOURCE / "Resources"
INTERFACES = {
    "EnvironmentHandler": "ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler",
    "ControllerHandler": "ICoreWebView2CreateCoreWebView2ControllerCompletedHandler",
    "MessageHandler": "ICoreWebView2WebMessageReceivedEventHandler",
    "Controller2": "ICoreWebView2Controller2",
    "NavigationHandler": "ICoreWebView2NavigationStartingEventHandler",
    "PreviewHandler": "ICoreWebView2CapturePreviewCompletedHandler",
}
VERSION = "1.0.1"
MANIFEST = f"""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity version="{VERSION}.0" processorArchitecture="*" name="Interval.Timer" type="win32"/>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security><requestedPrivileges>
      <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
    </requestedPrivileges></security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1"><application>
    <supportedOS Id="{{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}}"/>
  </application></compatibility>
</assembly>
"""


def write_interface_ids(include):
    header = (include / "WebView2.h").read_text()
    constants = []
    for name, interface in INTERFACES.items():
        pattern = r'MIDL_INTERFACE\("([\da-fA-F-]+)"\)\s+' + interface + r"\s*:"
        match = re.search(pattern, header)
        if match is None:
            raise ValueError(f"Missing {interface} in the supplied WebView2 SDK")
        guid = uuid.UUID(match[1])
        tail = ",".join(hex(byte) for byte in guid.bytes[8:])
        parts = [hex(guid.time_low), hex(guid.time_mid), hex(guid.time_hi_version), "{" + tail + "}"]
        constants.append("constexpr GUID guid" + name + "={" + ",".join(parts) + "};")
    (BUILD / "web_guids.h").write_text("\n".join(constants))


def write_html():
    ui = SOURCE / "ui"
    html = (ui / "index.html").read_text()
    for tag, filename in [("STYLE", "style.css"), ("MODEL", "model.js"), ("APP", "app.js")]:
        html = html.replace(f"/*{tag}*/", (ui / filename).read_text())
    glyphs = []
    for icon in sorted((RESOURCES / "glyphs").glob("*.svg")):
        symbol = f'<symbol id="glyph-{icon.stem}" viewBox="0 0 512 512">'
        markup = re.sub(r"<svg[^>]*>", symbol, icon.read_text().strip(), count=1)
        glyphs.append(markup.replace("</svg>", "</symbol>"))
    html = html.replace("<!--GLYPHS-->", "".join(glyphs))
    font = base64.b64encode((RESOURCES / "InterVariable.woff2").read_bytes()).decode("ascii")
    (BUILD / "timer.html").write_text(html.replace("__INTER_FONT__", font))


def strip_png_metadata(data):
    output = bytearray(data[:8])
    offset = 8
    while offset < len(data):
        size, kind = struct.unpack_from(">I4s", data, offset)
        end = offset + size + 12
        if kind not in {b"eXIf", b"tEXt", b"iTXt", b"zTXt", b"tIME"}:
            output.extend(data[offset:end])
        offset = end
    return output


def write_icon():
    frames = []
    for size in (16, 24, 32, 48, 64, 128, 256):
        png = BUILD / f"icon-{size}.png"
        subprocess.run(
            ["sips", "-s", "format", "png", "-z", str(size), str(size),
             RESOURCES / "timer.svg", "--out", png],
            check=True, stdout=subprocess.DEVNULL,
        )
        frames.append((size, strip_png_metadata(png.read_bytes())))
    directory = bytearray(struct.pack("<HHH", 0, 1, len(frames)))
    offset = 6 + 16 * len(frames)
    for size, pixels in frames:
        directory.extend(struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(pixels), offset))
        offset += len(pixels)
    (BUILD / "StudyTimer.ico").write_bytes(directory + b"".join(pixels for _, pixels in frames))


def package(arch, exe, dll, sdk, toolchain):
    files = [
        (exe, exe.name),
        (dll, dll.name),
        (RESOURCES / "Inter-LICENSE.txt", "Licenses/Inter.txt"),
        (RESOURCES / "Ionicons-LICENSE.txt", "Licenses/Ionicons.txt"),
        (sdk / "LICENSE.txt", "Licenses/WebView2.txt"),
        (toolchain / "LICENSE.TXT", "Licenses/LLVM-MinGW.txt"),
        (toolchain / "aarch64-w64-mingw32/share/mingw32/COPYING", "Licenses/MinGW.txt"),
    ]
    dest = DIST / f"StudyTimer-{VERSION}-Windows-{arch}.zip"
    staged = dest.with_suffix(".tmp")
    today = date.today()
    with ZipFile(staged, "w") as archive:
        for file, name in files:
            entry = ZipInfo("StudyTimer/" + name, (today.year, today.month, today.day, 0, 0, 0))
            entry.compress_type = ZIP_DEFLATED
            archive.writestr(entry, file.read_bytes())
    staged.replace(dest)
    print(dest.relative_to(ROOT))


def build(arch, triple, toolchain, sdk, include):
    target = BUILD / arch
    target.mkdir(exist_ok=True)
    prefix = toolchain / "bin" / (triple + "-w64-mingw32")
    resource = target / "resources.o"
    subprocess.run([str(prefix) + "-windres", "timer.rc", resource], cwd=BUILD, check=True)
    exe = target / "StudyTimer.exe"
    subprocess.run([
        str(prefix) + "-clang++", "-std=c++17", "-O2", "-fms-extensions",
        "-D_WIN32_WINNT=0x0A00", "-DWINVER=0x0A00", "-I" + str(include),
        "-I" + str(BUILD), "-ffile-prefix-map=" + str(ROOT) + "=.",
        "-static", "-s", "-municode", "-mwindows", SOURCE / "host.cpp", resource,
        "-ldwmapi", "-lshell32", "-lole32", "-luuid", "-lcomdlg32", "-lwinmm",
        "-lgdi32", "-lgdiplus", "-ladvapi32", "-o", exe,
    ], check=True)
    dll = sdk / "runtimes" / ("win-" + arch.lower()) / "native" / "WebView2Loader.dll"
    shutil.copyfile(dll, target / dll.name)
    package(arch, exe, dll, sdk, toolchain)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--toolchain", required=True, type=Path, help="Extracted LLVM-MinGW directory")
    parser.add_argument("--webview-sdk", required=True, type=Path, help="Extracted Microsoft.Web.WebView2 package")
    args = parser.parse_args()
    toolchain, sdk = args.toolchain.resolve(), args.webview_sdk.resolve()
    include = sdk / "build/native/include"
    BUILD.mkdir(parents=True, exist_ok=True)
    DIST.mkdir(exist_ok=True)
    write_interface_ids(include)
    write_html()
    write_icon()
    (BUILD / "StudyTimer.manifest").write_text(MANIFEST)
    (BUILD / "timer.rc").write_text('1 ICON "StudyTimer.ico"\n101 RCDATA "timer.html"\n1 24 "StudyTimer.manifest"\n')
    for arch, triple in [("ARM64", "aarch64"), ("x64", "x86_64")]:
        build(arch, triple, toolchain, sdk, include)


if __name__ == "__main__":
    main()
