"""Build a self-contained SwiftPM source package with no Git format requirement."""

import hashlib
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

from version import ROOT, VERSION, validate

PREFIX = "Shortify"
SWIFT = ROOT / "swift"


def package(out):
    validate(VERSION)
    out.mkdir(parents=True, exist_ok=True)
    archive = out / f"Shortify-{VERSION}.zip"
    sources = [SWIFT / "Package.swift", SWIFT / "README.md", SWIFT / "Sources/Shortify/PrivacyInfo.xcprivacy"]
    for tree in ("Sources", "Tests"):
        files = sorted((SWIFT / tree).rglob("*.swift"))
        if not files:
            raise ValueError(f"Missing Swift {tree}")
        sources.extend(files)
    base = f"https://github.com/shortify/shortify-sdk/blob/v{VERSION}/"
    with ZipFile(archive, "w", compression=ZIP_DEFLATED) as bundle:
        for source in [ROOT / "LICENSE", *sources]:
            if source.resolve() != source or not source.is_file():
                raise ValueError(f"Unexpected file {source}")
            filename = source.relative_to(SWIFT) if source != ROOT / "LICENSE" else Path("LICENSE")
            data = source.read_bytes()
            if source.name == "README.md":
                data = data.replace(b"](../", f"]({base}".encode())
            info = ZipInfo(f"{PREFIX}/{filename.as_posix()}")
            info.external_attr = 0o100644 << 16
            bundle.writestr(info, data, compress_type=ZIP_DEFLATED)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    archive.with_suffix(".zip.sha256").write_text(f"{digest}  {archive.name}\n")
    print(f"{archive.name}  {digest}")


if __name__ == "__main__":
    package(ROOT / "dist" / "swift")
