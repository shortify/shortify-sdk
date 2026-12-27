from __future__ import annotations

import http.client
import json
import math
import re
from collections.abc import Mapping
from typing import Any
from urllib.parse import urlencode, urlsplit

from .models import Pagination, Response


class ShortifyError(Exception):
    """API, transport, timeout or malformed-response error without a raw body or key."""

    def __init__(
        self,
        code: str,
        message: str,
        status: int = 0,
        request_id: str | None = None,
        retry_after: int | None = None,
        details: Any = None,
    ):
        super().__init__(message)
        self.code = code
        self.status = status
        self.request_id = request_id
        self.retry_after = retry_after
        self.details = details


def wire(fields: Mapping[str, object]) -> dict[str, object]:
    """Translate only SDK argument names. Keep nested JSON and explicit nulls unmodified."""

    def camel(name: str) -> str:
        return re.sub(r"_([a-z])", lambda m: m[1].upper(), name)

    return {camel(name): value for name, value in fields.items()}


class Transport:
    def __init__(self, key: str, base_url: str, timeout: float):
        if not re.fullmatch(r"sk_(?:live|web)_[!-~]+", key):
            raise ValueError("Expected a Shortify Server API Key")
        url = urlsplit(base_url)
        local = url.hostname in ("localhost", "127.0.0.1", "::1")
        if (
            not url.hostname
            or url.scheme != "https"
            and not (local and url.scheme == "http")
            or url.path not in ("", "/")
            or url.query
            or url.fragment
            or url.username is not None
        ):
            raise ValueError("Use an HTTPS origin or HTTP loopback address")
        if not math.isfinite(timeout) or timeout <= 0:
            raise ValueError("Timeout must be positive")
        self._key = key
        self._host = url.hostname
        self._port = url.port
        self._timeout = timeout
        self._secure = url.scheme == "https"

    def send(
        self,
        method: str,
        path: str,
        *,
        query: Mapping[str, object] | None = None,
        body: Mapping[str, object] | None = None,
        idempotency_key: str | None = None,
    ) -> Response[Any]:
        target = "/v1/" + path
        if query:
            target += "?" + urlencode(
                {
                    k: str(v).lower() if isinstance(v, bool) else v
                    for k, v in wire(query).items()
                    if v is not None
                }
            )
        headers = {
            "api-key": self._key,
            "Accept": "application/json",
            "x-shortify-sdk-name": "shortify-python",
            "x-shortify-sdk-version": "0.2.1",
        }
        if idempotency_key is not None:
            if not re.fullmatch(r"[!-~]{1,255}", idempotency_key):
                raise ValueError("Invalid idempotency key")
            headers["Idempotency-Key"] = idempotency_key
        payload = None
        if body is not None:
            headers["Content-Type"] = "application/json"
            payload = json.dumps(body, allow_nan=False, ensure_ascii=False).encode("utf-8")

        # No automatic redirects, cookie jar, ambient proxy credentials or write retries.
        connection = http.client.HTTPSConnection if self._secure else http.client.HTTPConnection
        conn = connection(self._host, self._port, timeout=self._timeout)
        try:
            conn.request(method, target, body=payload, headers=headers)
            response = conn.getresponse()
            raw = response.read()
        except TimeoutError:
            raise ShortifyError("timeout", "Shortify request timed out") from None
        except (OSError, http.client.HTTPException):
            raise ShortifyError("transport_error", "Shortify request failed") from None
        finally:
            conn.close()

        status = response.status
        request_id = response.getheader("X-Request-Id")
        delay = response.getheader("Retry-After") or ""
        retry = int(delay) if delay.isdecimal() and len(delay) < 19 else None
        try:
            envelope = json.loads(raw)
            if not isinstance(envelope, dict):
                raise TypeError()
            if isinstance(envelope.get("requestId"), str):
                request_id = envelope["requestId"]
            if envelope.get("success") is False:
                error = envelope["error"]
                if not isinstance(error["code"], str) or not isinstance(error["message"], str):
                    raise ValueError()
                raise ShortifyError(
                    error["code"], error["message"], status, request_id, retry, error.get("details")
                )
            if not 200 <= status < 300 or envelope.get("success") is not True or not request_id:
                raise ValueError()
            data = envelope["data"]
            pagination = None
            if isinstance(data, list):
                page = envelope["pagination"]
                pagination = Pagination(page["limit"], page["nextCursor"], page["hasMore"])
                if (
                    type(pagination.has_more) is not bool
                    or pagination.has_more
                    and not pagination.next_cursor
                ):
                    raise ValueError()
            elif not isinstance(data, dict):
                raise TypeError()
            return Response(data, request_id, pagination)
        except (KeyError, ValueError, TypeError, AttributeError):
            raise ShortifyError(
                "invalid_response", "Invalid Shortify response", status, request_id, retry
            ) from None
