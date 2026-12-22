"""The APNs .p8 key is stored on one line (\\n escapes) in .env files and hosting dashboards."""

from __future__ import annotations

import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

from app.services import notify


def test_one_line_p8_key_signs_like_the_original():
    key = ec.generate_private_key(ec.SECP256R1())
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                            serialization.NoEncryption()).decode()
    one_line = pem.strip().replace("\n", "\\n")
    assert "\n" not in one_line
    restored = notify.pem_from_env(one_line)
    token = jwt.encode({"iss": "TEAM"}, restored, algorithm="ES256")
    assert jwt.decode(token, key.public_key(), algorithms=["ES256"])["iss"] == "TEAM"
    assert notify.pem_from_env(pem) == pem  # a real multi-line value is left alone
