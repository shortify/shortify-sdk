# frozen_string_literal: true

require "minitest/autorun"
require "shortify"

class ShortifyTest < Minitest::Test
  def test_input
    assert_raises(ArgumentError) { Shortify::Client.new("pk_live_test") }
    assert_raises(ArgumentError) { Shortify::Client.new("sk_live_test", base_url: "http://example.org") }
    api = Shortify::Client.new("sk_web_legacy")
    refute_includes api.inspect, "sk_web_legacy"
    assert_raises(ArgumentError) { api.links.get("..") }
    assert_raises(ArgumentError) { api.events.publish([]) }
  end

  def test_contract
    api = Shortify::Client.new("sk_live_test", base_url: ENV.fetch("SHORTIFY_MOCK_URL"))
    links = api.links.each(limit: 2, search: "A + B/東京", archived: false).to_a
    assert_equal "link_1", links.first["id"]
    assert_nil links.last["objects"]
    result = api.links.create(domain: "go.example.com", url: "https://example.com/item", idempotency_key: "create-1")
    assert_equal "req_1", result.request_id
    api.deep_links.list
    api.deep_links.create(app_id: "app_1", key: "offer", objects: { sku: "A1" }, idempotency_key: "create-2")
    [[api.links, "link_1"], [api.deep_links, "deep_1"]].each do |group, id|
      assert_equal id, group.get(id).data["id"]
      group.update(id, comments: nil)
      assert group.delete(id).data["deleted"]
    end
    api.domains.list
    assert api.domains.get("dom_1").data["verified"]
    assert_equal 9, api.analytics.link("link_1", range: "30d", traffic: "bots").data["summary"]["totalClicks"]
    api.analytics.app("app_1")
    assert_equal "purchase", api.analytics.events(event_type: "customer_event").data.first["sdkEventName"]
    receipt = api.events.track("purchase", link_id: "link_1", event_id: "sale-1", properties: { amount: 12.5, trial: false })
    assert_equal "queued", receipt.data["accepted"].first["status"]
    { "limited" => 429, "broken" => 200, "redirect" => 307 }.each do |id, status|
      error = assert_raises(Shortify::Error) { api.links.get(id) }
      assert_equal status, error.status
      assert_equal "req_1", error.request_id
      next unless id == "limited"
      assert_equal 7, error.retry_after
      assert_equal "rate_limited", error.code
    end
  end
end
