"""Symmetric encryption for user secrets at rest (Fernet / MultiFernet for key rotation)."""

from __future__ import annotations

import hashlib
import secrets

from cryptography.fernet import Fernet, InvalidToken, MultiFernet

from app.config import get_settings


class CryptoUnavailable(RuntimeError):
    pass


def _fernet() -> MultiFernet:
    raw = get_settings().encryption_keys.get_secret_value().strip()
    if not raw:
        raise CryptoUnavailable(
            "TRIPLUNE_ENCRYPTION_KEYS is not set; storing third-party secrets is disabled. "
            "Generate one with: python -c 'from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())'"
        )
    return MultiFernet([Fernet(k.strip().encode()) for k in raw.split(",") if k.strip()])


def encrypt(plaintext: str) -> str:
    return _fernet().encrypt(plaintext.encode()).decode()


def decrypt(ciphertext: str) -> str:
    try:
        return _fernet().decrypt(ciphertext.encode()).decode()
    except InvalidToken as exc:  # wrong/rotated-out key or tampering
        raise CryptoUnavailable("Stored secret could not be decrypted") from exc


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def new_token(nbytes: int = 24) -> str:
    return secrets.token_urlsafe(nbytes)
