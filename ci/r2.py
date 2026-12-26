"""Publish the signed Maven bundle to a dedicated R2 bucket, or verify it anonymously."""

import argparse
import hashlib
import os
import re
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path
from zipfile import ZipFile

from central import CHECKSUMS, GROUP, MODULES, artifacts, validate_tree
from version import ROOT, VERSION, validate

PUBLIC = "https://maven.shortify.com/"
BUCKET = "shortify-maven"
STAGED = ROOT / "dist" / "maven"
SIGNER = "C1611072D20B7B359A16B402F1BC3EAEB1DD80DB"


def checksums(key, data):
    return {key + "." + alg: hashlib.new(alg, data, usedforsecurity=False).hexdigest().encode()
            for alg in CHECKSUMS}


def index(module, previous):
    """Keep older releases discoverable, even on a retry or an out-of-order release."""
    versions = {VERSION}
    if previous:
        prior = ET.fromstring(previous)
        if prior.findtext("groupId") != "com.shortify" or prior.findtext("artifactId") != module:
            raise ValueError("Unexpected repository metadata")
        versions.update(v.text for v in prior.findall("versioning/versions/version"))
        for version in versions:
            validate(version)
    ordered = sorted(versions, key=lambda v: tuple(map(int, v.split("."))))
    root = ET.Element("metadata")
    ET.SubElement(root, "groupId").text = "com.shortify"
    ET.SubElement(root, "artifactId").text = module
    details = ET.SubElement(root, "versioning")
    for field in ("latest", "release"):
        ET.SubElement(details, field).text = ordered[-1]
    entries = ET.SubElement(details, "versions")
    for version in ordered:
        ET.SubElement(entries, "version").text = version
    ET.SubElement(details, "lastUpdated").text = datetime.now(timezone.utc).strftime("%Y%m%d%H%M%S")
    ET.indent(root)
    return ET.tostring(root, encoding="utf-8", xml_declaration=True)


def s3(command, key, *args):
    account = os.environ["R2_ACCOUNT_ID"]
    if not re.fullmatch("[a-f0-9]{32}", account):
        raise ValueError("Invalid R2 account ID")
    return subprocess.run([
        "aws", "--region", "auto", "--endpoint-url", f"https://{account}.r2.cloudflarestorage.com",
        "--no-cli-pager", "s3api", command, "--bucket", BUCKET, "--key", key, *args
    ], capture_output=True, text=True, timeout=90,
        env={**os.environ, "AWS_REQUEST_CHECKSUM_CALCULATION": "when_required",
             "AWS_EC2_METADATA_DISABLED": "true"})


def existing(key):
    with tempfile.TemporaryDirectory() as folder:
        file = Path(folder) / "object"
        result = s3("get-object", key, str(file))
        if result.returncode == 0:
            return file.read_bytes()
        if "(NoSuchKey)" in result.stderr:
            return None
        raise RuntimeError(f"Cannot read {key}: {result.stderr[:300]}")


def put(key, data, immutable=True):
    # A conditional PUT protects version files even if two runners race.
    headers = ["--if-none-match", "*"] if immutable else []
    cache = "public, max-age=31536000, immutable" if immutable else "no-cache"
    mime = {".pom": "application/xml", ".xml": "application/xml", ".module": "application/json",
            ".jar": "application/java-archive", ".asc": "application/pgp-signature"}
    with tempfile.TemporaryDirectory() as folder:
        file = Path(folder) / "object"
        file.write_bytes(data)
        result = s3("put-object", key, "--body", str(file), "--cache-control", cache,
                    "--content-type", mime.get(Path(key).suffix, "application/octet-stream"), *headers)
    if result.returncode:
        if immutable and ("(PreconditionFailed)" in result.stderr or "(412)" in result.stderr):
            old = existing(key)
            if old == data:
                return
            if key.endswith(".asc") and old:
                # Detached signatures include the signing time. A previous valid signature wins.
                verify_signature(key[:-4], old)
                return
            raise ValueError(f"Refusing to replace {key}")
        raise RuntimeError(f"Cannot upload {key}: {result.stderr[:300]}")


def verify_signature(key, signature):
    with tempfile.TemporaryDirectory() as folder:
        pub = ROOT / "ci" / "release-public.asc"
        gpg = ["gpg", "--homedir", folder, "--batch", "--quiet", "--no-auto-key-retrieve"]
        subprocess.run([*gpg, "--import", str(pub)], check=True, capture_output=True)
        result = subprocess.run([*gpg, "--status-fd", "1", "--verify", "-", str(STAGED / key)],
                                input=signature, check=True, capture_output=True)
        if not any(line.startswith("[GNUPG:] VALIDSIG ") and line.endswith(" " + SIGNER)
                   for line in result.stdout.decode().splitlines()):
            raise ValueError(f"Unexpected signing identity for {key}")


def publish():
    validate_tree(STAGED)
    files = {}
    with ZipFile(ROOT / f"shortify-central-{VERSION}.zip") as archive:
        for path in artifacts():
            key = str(path)
            data = (STAGED / path).read_bytes()
            signature = archive.read(key + ".asc")
            if archive.read(key) != data:
                raise ValueError(f"Signed bundle differs from build for {key}")
            verify_signature(key, signature)
            files.update({key: data, key + ".asc": signature, **checksums(key, data)})
    # Finish all binaries and sidecars first, then expose variant metadata and POMs.
    with ThreadPoolExecutor(max_workers=6) as pool:
        for metadata in (False, True):
            keys = [k for k in files if k.endswith((".module", ".pom")) == metadata]
            list(pool.map(lambda k: put(k, files[k]), keys))
        list(pool.map(update_index, MODULES))
    print(f"Published {len(files)} signed release files and {len(MODULES)} version indexes")


def update_index(module):
    key = str(GROUP / module / "maven-metadata.xml")
    data = index(module, existing(key))
    for name, digest in checksums(key, data).items():
        put(name, digest, immutable=False)
    put(key, data, immutable=False)


def fetch(key):
    for i in range(5):
        try:
            with urllib.request.urlopen(PUBLIC + key, timeout=30) as response:
                if response.geturl() != PUBLIC + key:
                    raise ValueError(f"Unexpected redirect for {key}")
                return response.read()
        except (urllib.error.URLError, TimeoutError):
            if i == 4:
                raise
            time.sleep(2 ** i)


def verify_file(path):
    key = str(path)
    data = fetch(key)
    if path.name == "maven-metadata.xml":
        if VERSION not in [v.text for v in ET.fromstring(data).findall("versioning/versions/version")]:
            raise ValueError(f"Missing {VERSION} in {key}")
    else:
        if data != (STAGED / path).read_bytes():
            raise ValueError(f"Published bytes differ for {key}")
        verify_signature(key, fetch(key + ".asc"))
    for name, digest in checksums(key, data).items():
        if fetch(name) != digest:
            raise ValueError(f"Incorrect checksum {name}")


def verify():
    validate_tree(STAGED)
    paths = [*artifacts(), *(GROUP / m / "maven-metadata.xml" for m in MODULES)]
    with ThreadPoolExecutor(max_workers=5) as pool:
        list(pool.map(verify_file, paths))
    print(f"Verified {len(MODULES)} modules at {PUBLIC} including signatures, checksums and metadata")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["publish", "verify"])
    {"publish": publish, "verify": verify}[parser.parse_args().mode]()
