"""Assemble all targets, sign an isolated copy and submit for manual Central review."""

import argparse
import base64
import hashlib
import http.client
import json
import os
import shutil
import subprocess
import tempfile
import time
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

from version import ROOT, VERSION, validate

GROUP = Path("com/shortify")
MODULES = {
    "shortify": ".jar",
    "shortify-jvm": ".jar",
    "shortify-android": ".aar",
    "shortify-iosarm64": ".klib",
    "shortify-iossimulatorarm64": ".klib",
    "shortify-java": ".jar",
}
CHECKSUMS = ("md5", "sha1", "sha256", "sha512")


def artifacts():
    validate(VERSION)
    for module, extension in MODULES.items():
        prefix = f"{module}-{VERSION}"
        suffixes = [".pom", ".module", extension, "-sources.jar", "-javadoc.jar"]
        if extension == ".klib":
            suffixes.append("-metadata.jar")
        if module == "shortify":
            suffixes.append("-kotlin-tooling-metadata.json")
        for suffix in suffixes:
            yield GROUP / module / VERSION / (prefix + suffix)


def validate_tree(root):
    expected = set(artifacts())
    actual = set()
    for item in root.rglob("*"):
        if item.is_symlink():
            raise ValueError("Symlinks are not valid Maven artifacts")
        if item.is_file():
            actual.add(item.relative_to(root))
    if expected != actual:
        raise ValueError(f"Missing or unexpected Maven artifacts: {expected ^ actual}")
    for module in MODULES:
        base = root / GROUP / module / VERSION
        name = f"{module}-{VERSION}"
        pom = ET.parse(base / (name + ".pom")).getroot()
        ns = {"": "http://maven.apache.org/POM/4.0.0"}
        for key, value in (("groupId", "com.shortify"), ("artifactId", module), ("version", VERSION)):
            if pom.findtext(key, namespaces=ns) != value:
                raise ValueError(f"Wrong {key} in {name}")
        for field in ("name", "description", "url", "licenses/license/url", "scm/connection",
                      "scm/developerConnection", "scm/url", "developers/developer/name"):
            if not pom.findtext(field, namespaces=ns):
                raise ValueError(f"Missing {field} in {name}")
        with ZipFile(base / (name + "-javadoc.jar")) as docs:
            if "index.html" not in docs.namelist():
                raise ValueError(f"Missing API documentation for {module}")
        with ZipFile(base / (name + "-sources.jar")) as sources:
            if not any(s.endswith((".kt", ".java")) for s in sources.namelist()):
                raise ValueError(f"Missing source code for {module}")
        metadata = json.loads((base / (name + ".module")).read_text())
        for variant in metadata["variants"]:
            for part in variant.get("files", []):
                file = base / part["url"]
                if file.parent != base or hashlib.sha256(file.read_bytes()).hexdigest() != part["sha256"]:
                    raise ValueError(f"Bad Gradle reference for {module}")
            if "available-at" in variant:
                target = variant["available-at"]
                if (target["group"] != "com.shortify" or target["module"] not in MODULES
                        or target["version"] != VERSION or not (base / target["url"]).is_file()):
                    raise ValueError(f"Missing Gradle variant for {module}")


def stage(root):
    root.mkdir(parents=True, exist_ok=True)
    for path in artifacts():
        project = "java" if path.parts[2] == "shortify-java" else "kotlin"
        file = ROOT / project / "build/repository" / path
        (root / path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(file, root / path)
    validate_tree(root)
    print(f"Checked {len(MODULES)} Maven publications")


def gpg(home, *args, data=None):
    subprocess.run(
        ["gpg", "--batch", "--no-tty", "--homedir", home, *args],
        env={"PATH": os.environ["PATH"], "HOME": str(home), "LANG": "C"},
        input=data, check=True, stdout=subprocess.DEVNULL,
    )


def bundle(root, destination, key, password):
    """Sign only the exact staged files. Never export the private key or the keyring."""
    validate_tree(root)
    with tempfile.TemporaryDirectory() as temporary:
        home = Path(temporary)
        try:
            gpg(home, "--import", data=key)
            with ZipFile(destination, "x", ZIP_DEFLATED) as archive:
                for name in sorted(artifacts()):
                    file = root / name
                    signature = home / (file.name + ".asc")
                    gpg(home, "--pinentry-mode", "loopback", "--passphrase-fd", "0",
                        "--armor", "--detach-sign", "--output", signature, file, data=password)
                    content = file.read_bytes()
                    archive.writestr(str(name), content)
                    archive.write(signature, str(name) + ".asc")
                    # Central requires legacy checksum sidecars alongside modern digests.
                    for algorithm in CHECKSUMS:
                        digest = hashlib.new(algorithm, content, usedforsecurity=False).hexdigest()
                        archive.writestr(str(name) + "." + algorithm, digest)
        finally:
            subprocess.run(["gpgconf", "--homedir", str(home), "--kill", "gpg-agent"], check=False)
    print(f"Created {destination.name} for {len(MODULES)} modules")


def request(endpoint, token, payload=b"", content_type="application/json"):
    connection = http.client.HTTPSConnection("central.sonatype.com", timeout=90)
    try:
        connection.request("POST", "/api/v1/publisher/" + endpoint, payload, {
            "Authorization": "Bearer " + token,
            "Content-Type": content_type,
            "User-Agent": "shortify-sdk/" + VERSION,
        })
        response = connection.getresponse()
        if not 200 <= response.status < 300:
            raise RuntimeError(f"Central returned HTTP {response.status}. Check deployments before retrying.")
        return response.read().decode("utf8")
    finally:
        connection.close()


def upload(file, token):
    boundary = uuid.uuid4().hex
    payload = (
        f'--{boundary}\r\nContent-Disposition: form-data; name="bundle"; filename="{file.name}"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n'
    ).encode() + file.read_bytes() + f"\r\n--{boundary}--\r\n".encode()
    result = request(f"upload?name=Shortify-{VERSION}&publishingType=USER_MANAGED", token,
                     payload, f"multipart/form-data; boundary={boundary}")
    deployment = uuid.UUID(result.strip())
    print(f"Central deployment {deployment}", flush=True)
    for _ in range(60):
        status = json.loads(request(f"status?id={deployment}", token))
        state = status["deploymentState"]
        if state == "VALIDATED":
            print("Validated. Complete the release in https://central.sonatype.com/publishing/deployments")
            return
        if state not in ("PENDING", "VALIDATING"):
            raise RuntimeError(f"Central deployment {deployment} is {state}. Check the portal.")
        time.sleep(10)
    raise TimeoutError(f"Check {deployment} in Central. Do not upload again.")


def secret(name):
    value = os.environ.get(name)
    if not value:
        raise ValueError(f"Configure {name} in the maven environment")
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("task", choices=["stage", "sign", "submit"])
    parser.add_argument("--directory", type=Path, default=ROOT / "dist" / "maven")
    args = parser.parse_args()
    if args.task == "stage":
        stage(args.directory)
        return
    archive = ROOT / f"shortify-central-{VERSION}.zip"
    if args.task == "submit":
        pair = secret("MAVEN_CENTRAL_USERNAME") + ":" + secret("MAVEN_CENTRAL_PASSWORD")
        token = base64.b64encode(pair.encode()).decode("ascii")
    bundle(args.directory, archive, secret("MAVEN_SIGNING_KEY").encode(),
           secret("MAVEN_SIGNING_PASSWORD").encode())
    if args.task == "submit":
        upload(archive, token)


if __name__ == "__main__":
    main()
