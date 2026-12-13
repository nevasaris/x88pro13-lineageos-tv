#!/usr/bin/env python3
"""Generate the tested combined audio policy from the pinned Black vendor XMLs."""

import argparse
import hashlib
from pathlib import Path


POLICY_SHA256 = "bec1e0672409d70cbed43d8f3964bb49f16f0af2fe495bb8877abe1bc39fa9f7"
BLEHID_SHA256 = "275071d4d38715b0da1bc6609a78808a61f32ba7ca5208edf8b85b3679c9bcd3"
FIXED_SHA256 = "87baff1e30638b74fa9deb4036932ae28b964f00778e075f5df35f1e859c01b3"


def require_hash(data: bytes, expected: str, name: str) -> None:
    if hashlib.sha256(data).hexdigest() != expected:
        raise SystemExit(f"Unexpected SHA-256 for {name}; refusing audio policy patch")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("policy", type=Path)
    parser.add_argument("blehid", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    policy = args.policy.read_bytes()
    blehid = args.blehid.read_bytes()
    require_hash(policy, POLICY_SHA256, str(args.policy))
    require_hash(blehid, BLEHID_SHA256, str(args.blehid))

    # Keep the vendor HAL/port/routes; give the port a type LineageOS recognizes.
    start = blehid.index(b'<module name="blehid"')
    end = blehid.index(b"</module>", start) + len(b"</module>")
    module = blehid[start:end].replace(b"AUDIO_DEVICE_IN_BLEHID", b"AUDIO_DEVICE_IN_BUILTIN_MIC")
    module = module.replace(b"\t", b"    ")
    indented = b"\n".join(b"        " + line for line in module.splitlines())
    patched = policy.replace(b'\t<xi:include href="blehid_audio_policy_configuration.xml"/>\n', b"")
    patched = patched.replace(b"    </modules>", b"\n" + indented + b"\n    </modules>")
    require_hash(patched, FIXED_SHA256, "generated policy")
    with args.output.open("xb") as output:
        output.write(patched)


if __name__ == "__main__":
    main()
