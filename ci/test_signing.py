"""Exercise the production bundle code with an ephemeral test identity, entirely offline."""

import hashlib
import secrets
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZipFile

from central import CHECKSUMS, ROOT, artifacts, bundle, gpg


def main():
    password = secrets.token_hex(20).encode()
    with tempfile.TemporaryDirectory() as temp:
        home = Path(temp)
        identity = "Shortify CI <sdk@example.invalid>"
        flags = ["--pinentry-mode", "loopback", "--passphrase-fd", "0"]
        try:
            gpg(home, *flags, "--quick-generate-key", identity, "rsa2048", "sign", "0", data=password)
            key = subprocess.check_output(
                ["gpg", "--batch", "--homedir", home, *flags, "--armor", "--export-secret-keys", identity],
                input=password,
            )
            result = home / "rehearsal.zip"
            bundle(ROOT / "dist" / "maven", result, key, password)
            expected = set()
            with ZipFile(result) as archive:
                for name in artifacts():
                    item = str(name)
                    signature = home / "signature.asc"
                    signature.write_bytes(archive.read(item + ".asc"))
                    payload = archive.read(item)
                    subprocess.run(
                        ["gpg", "--batch", "--quiet", "--homedir", home, "--verify", signature, "-"],
                        input=payload, check=True, stderr=subprocess.PIPE,
                    )
                    expected.update([item, item + ".asc"])
                    for algorithm in CHECKSUMS:
                        path = item + "." + algorithm
                        expected.add(path)
                        digest = hashlib.new(algorithm, payload, usedforsecurity=False).hexdigest()
                        if archive.read(path).decode() != digest:
                            raise ValueError(f"Checksum mismatch for {path}")
                if sorted(archive.namelist()) != sorted(expected):
                    raise ValueError("Unexpected Central bundle entries")
                print(f"Verified all {len(list(artifacts()))} signatures and {len(expected)} archive entries")
        finally:
            subprocess.run(["gpgconf", "--homedir", home, "--kill", "gpg-agent"], check=False)


if __name__ == "__main__":
    main()
