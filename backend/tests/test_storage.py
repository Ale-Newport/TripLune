"""S3-compatible storage: SigV4 signing (AWS's published example) and the R2/S3 request flow (faked)."""

import httpx
import respx
from pydantic import SecretStr

from app.config import get_settings
from app.services import storage


def test_sigv4_matches_aws_published_example():
    # "Example: GET Object" from the Amazon S3 SigV4 documentation (header-based auth).
    headers = {"host": "examplebucket.s3.amazonaws.com", "range": "bytes=0-9",
               "x-amz-content-sha256": storage.EMPTY_SHA256, "x-amz-date": "20130524T000000Z"}
    auth = storage.sign_v4("GET", "/test.txt", "", headers, storage.EMPTY_SHA256, "AKIAIOSFODNN7EXAMPLE",
                           "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", "us-east-1", "s3")
    assert auth.endswith("Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")
    assert "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date" in auth


def test_bucket_round_trip(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "storage_bucket", "triplune-docs")
    monkeypatch.setattr(s, "storage_endpoint", "https://acct.r2.cloudflarestorage.com")
    monkeypatch.setattr(s, "storage_access_key_id", SecretStr("key"))
    monkeypatch.setattr(s, "storage_secret_access_key", SecretStr("secret"))
    stored: dict[str, bytes] = {}
    with respx.mock() as mock:
        def put(request: httpx.Request) -> httpx.Response:
            assert request.headers["authorization"].startswith("AWS4-HMAC-SHA256 Credential=key/")
            stored[request.url.path] = request.content
            return httpx.Response(200)
        mock.put(url__regex=r"https://acct\.r2\.cloudflarestorage\.com/triplune-docs/\w+").mock(side_effect=put)
        mock.get(url__regex=r".*/triplune-docs/\w+").mock(side_effect=lambda r: httpx.Response(200, content=stored[r.url.path]))
        mock.delete(url__regex=r".*/triplune-docs/\w+").mock(return_value=httpx.Response(204))
        key, digest = storage.save(b"%PDF-1.7 ticket")
        assert storage.read(key) == b"%PDF-1.7 ticket" and len(digest) == 64
        storage.remove(key)
