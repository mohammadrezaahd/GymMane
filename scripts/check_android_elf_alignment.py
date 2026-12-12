#!/usr/bin/env python3
"""Check all 64-bit ELF LOAD segments in an APK for 16 KiB alignment.
ZIP alignment is independently checked by Android build-tools zipalign.
This does not replace running the APK on a 16 KiB page-size device.
"""
import pathlib
import subprocess
import sys
import tempfile
import zipfile

apk = pathlib.Path(sys.argv[1])
checked = 0
with zipfile.ZipFile(apk) as archive, tempfile.TemporaryDirectory() as tmp:
    for info in archive.infolist():
        if not info.filename.startswith(("lib/arm64-v8a/", "lib/x86_64/")) or not info.filename.endswith(".so"):
            continue
        file = pathlib.Path(tmp) / f"{checked}.so"
        file.write_bytes(archive.read(info))
        headers = subprocess.check_output(["readelf", "-lW", str(file)], text=True)
        loads = [line.split() for line in headers.splitlines() if line.strip().startswith("LOAD ")]
        if not loads or any(int(line[-1], 16) < 16384 for line in loads):
            raise SystemExit(f"16 KiB ELF alignment failed: {info.filename}")
        checked += 1
if checked == 0:
    raise SystemExit("No 64-bit native libraries were found")
print(f"Verified 16 KiB ELF alignment for {checked} 64-bit libraries")
