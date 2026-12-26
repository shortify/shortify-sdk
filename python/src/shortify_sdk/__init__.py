"""Shortify v1 SDK for trusted Python services."""

from __future__ import annotations

import re
from collections.abc import Iterator, Mapping, Sequence
from typing import TypeVar, Unpack

from ._http import ShortifyError, Transport, wire
from .models import (
    CustomerEvent,
    DeleteResult,
    Domain,
    DomainOptions,
    EventFields,
    EventReceipt,
    ExportOptions,
    Link,
    LinkFields,
    ListOptions,
    Pagination,
    Patch,
    RawEvent,
    Report,
    ReportOptions,
    Response,
)

__all__ = ["CustomerEvent", "Domain", "Link", "Pagination", "Response", "Shortify", "ShortifyError"]
T = TypeVar("T")


def _id(value: str) -> str:
    if not re.fullmatch(r"[A-Za-z0-9_-]+", value):
        raise ValueError("Invalid resource ID")
    return value


class _Resource:
    def __init__(self, http: Transport, path: str):
        self._http = http
        self._path = path

    def _iterate(self, query: Mapping[str, object]) -> Iterator[T]:
        params = dict(query)
        seen = {params.get("cursor")}
        while True:
            page = self._http.send("GET", self._path, query=params)
            if page.pagination is None:
                raise ShortifyError("invalid_response", "Missing pagination", 200, page.request_id)
            yield from page.data
            if not page.pagination.has_more:
                return
            cursor = page.pagination.next_cursor
            if not cursor or cursor in seen:
                raise ShortifyError("invalid_response", "Invalid next cursor", 200, page.request_id)
            seen.add(cursor)
            params["cursor"] = cursor


class _LinkCollection(_Resource):
    def list(self, **query: Unpack[ListOptions]) -> Response[list[Link]]:
        return self._http.send("GET", self._path, query=query)

    def iter_all(self, **query: Unpack[ListOptions]) -> Iterator[Link]:
        """Yield matching links one page at a time. Stops requesting pages when the caller stops."""
        return self._iterate(query)

    def get(self, link_id: str) -> Response[Link]:
        return self._http.send("GET", self._path + "/" + _id(link_id))

    def update(self, link_id: str, **fields: Unpack[Patch]) -> Response[Link]:
        """Use None to clear a nullable field. Omitted fields are left alone."""
        return self._http.send("PATCH", self._path + "/" + _id(link_id), body=wire(fields))

    def delete(self, link_id: str) -> Response[DeleteResult]:
        """Permanently delete a link."""
        return self._http.send("DELETE", self._path + "/" + _id(link_id))


class Links(_LinkCollection):
    def create(
        self,
        url: str,
        domain: str,
        *,
        key: str | None = None,
        idempotency_key: str | None = None,
        **fields: Unpack[LinkFields],
    ) -> Response[Link]:
        body = wire(fields)
        body.update(url=url, domain=domain)
        if key is not None:
            body["key"] = key
        return self._http.send("POST", self._path, body=body, idempotency_key=idempotency_key)


class DeepLinks(_LinkCollection):
    def create(
        self,
        app_id: str,
        key: str,
        *,
        url: str | None = None,
        idempotency_key: str | None = None,
        **fields: Unpack[LinkFields],
    ) -> Response[Link]:
        body = wire(fields)
        body.update(appId=app_id, key=key)
        if url is not None:
            body["url"] = url
        return self._http.send("POST", self._path, body=body, idempotency_key=idempotency_key)


class Domains(_Resource):
    def list(self, **query: Unpack[DomainOptions]) -> Response[list[Domain]]:
        return self._http.send("GET", self._path, query=query)

    def iter_all(self, **query: Unpack[DomainOptions]) -> Iterator[Domain]:
        return self._iterate(query)

    def get(self, domain_id: str) -> Response[Domain]:
        return self._http.send("GET", "domains/" + _id(domain_id))


class Analytics(_Resource):
    def link(self, link_id: str, **query: Unpack[ReportOptions]) -> Response[Report]:
        return self._http.send("GET", "analytics/links/" + _id(link_id), query=query)

    def app(self, app_id: str, **query: Unpack[ReportOptions]) -> Response[Report]:
        return self._http.send("GET", "analytics/deep-link-apps/" + _id(app_id), query=query)

    def events(self, **query: Unpack[ExportOptions]) -> Response[list[RawEvent]]:
        return self._http.send("GET", self._path, query=query)

    def iter_events(self, **query: Unpack[ExportOptions]) -> Iterator[RawEvent]:
        return self._iterate(query)


class Events(_Resource):
    def publish(self, events: Sequence[CustomerEvent]) -> Response[EventReceipt]:
        if not 1 <= len(events) <= 50:
            raise ValueError("Send 1 to 50 events at a time")
        batch = [wire(event) for event in events]
        for entry in batch:
            if not any(entry.get(field) for field in ("linkId", "attributionId", "clickId")):
                raise ValueError("An event needs link_id, click_id or attribution_id")
        return self._http.send("POST", self._path, body={"events": batch})

    def track(self, name: str, **fields: Unpack[EventFields]) -> Response[EventReceipt]:
        event: CustomerEvent = {"name": name, **fields}
        return self.publish([event])


class Shortify:
    """One client per workspace. Timeout is in seconds per socket operation."""

    def __init__(
        self, server_key: str, *, base_url: str = "https://api.shortify.com", timeout: float = 10
    ):
        http = Transport(server_key, base_url, timeout)
        self.links = Links(http, "links")
        self.deep_links = DeepLinks(http, "deep-links")
        self.domains = Domains(http, "domains")
        self.analytics = Analytics(http, "analytics/events")
        self.events = Events(http, "events")
