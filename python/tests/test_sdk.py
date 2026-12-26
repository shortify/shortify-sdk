import os
import unittest

from shortify_sdk import Shortify, ShortifyError


class ShortifyTest(unittest.TestCase):
    def test_validation(self) -> None:
        for key in ("pk_live_test", "pk_app_live_test", "sk_live_x\nfoo"):
            with self.assertRaises(ValueError):
                Shortify(key)
        with self.assertRaises(ValueError):
            Shortify("sk_live_test", base_url="http://example.org")
        api = Shortify("sk_web_legacy")
        with self.assertRaises(ValueError):
            api.links.get("../bad")
        with self.assertRaises(ValueError):
            api.events.publish([])
        with self.assertRaises(ValueError):
            api.events.track("purchase")

    @unittest.skipUnless(os.getenv("SHORTIFY_MOCK_URL"), "Run via the HTTP contract suite")
    def test_contract(self) -> None:
        origin = os.environ["SHORTIFY_MOCK_URL"]
        api = Shortify("sk_live_test", base_url=origin)
        links = list(api.links.iter_all(limit=2, search="A + B/東京", archived=False))
        self.assertEqual(links[0]["id"], "link_1")
        self.assertIsNone(links[1]["objects"])
        link = api.links.create(
            "https://example.com/item", "go.example.com", idempotency_key="create-1"
        )
        self.assertEqual(link.request_id, "req_1")
        api.deep_links.create(
            app_id="app_1", key="offer", objects={"sku": "A1"}, idempotency_key="create-2"
        )
        self.assertEqual(api.deep_links.list().data[0]["id"], "deep_1")
        for group, identifier in ((api.links, "link_1"), (api.deep_links, "deep_1")):
            self.assertEqual(group.get(identifier).data["id"], identifier)
            self.assertIsNone(group.update(identifier, comments=None).data["comments"])
            self.assertTrue(group.delete(identifier).data["deleted"])
        self.assertEqual(len(list(api.domains.iter_all())), 1)
        self.assertTrue(api.domains.get("dom_1").data["verified"])
        self.assertEqual(
            api.analytics.link("link_1", range="30d", traffic="bots").data["summary"][
                "totalClicks"
            ],
            9,
        )
        self.assertEqual(api.analytics.app("app_1").data["topLinks"], [])
        event = next(api.analytics.iter_events(event_type="customer_event"))
        self.assertEqual(event["sdkEventName"], "purchase")
        receipt = api.events.track(
            "purchase",
            link_id="link_1",
            event_id="sale-1",
            properties={"amount": 12.5, "trial": False},
        )
        self.assertEqual(receipt.data["accepted"][0]["status"], "queued")
        for name, status in [("limited", 429), ("broken", 200), ("redirect", 307)]:
            with self.assertRaises(ShortifyError) as result:
                api.links.get(name)
            error = result.exception
            self.assertEqual(error.status, status)
            self.assertEqual(error.request_id, "req_1")
            if name == "limited":
                self.assertEqual(error.code, "rate_limited")
                self.assertEqual(error.retry_after, 7)
        with self.assertRaises(ShortifyError) as slow:
            Shortify("sk_live_test", base_url=origin, timeout=0.05).links.get("slow")
        self.assertEqual(slow.exception.code, "timeout")
