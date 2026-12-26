# frozen_string_literal: true

require "json"
require "net/http"
require "uri"
require "openssl"

module Shortify
  Response = Struct.new(:data, :request_id, :pagination, keyword_init: true)

  class Error < StandardError
    attr_reader :code, :status, :request_id, :retry_after, :details

    def initialize(code, message, status: 0, request_id: nil, retry_after: nil, details: nil)
      super(message)
      @code = code
      @status = status
      @request_id = request_id
      @retry_after = retry_after
      @details = details
    end
  end

  class Transport
    def initialize(key, base_url, timeout)
      unless key.is_a?(String) && key.match?(/\Ask_(live|web)_[!-~]+\z/)
        raise ArgumentError, "Expected a Shortify Server API Key"
      end
      origin = URI.parse(base_url)
      local = %w[localhost 127.0.0.1 ::1].include?(origin.hostname)
      unless origin.host && (origin.scheme == "https" || (local && origin.scheme == "http")) &&
             ["", "/"].include?(origin.path) && !origin.userinfo && !origin.query && !origin.fragment
        raise ArgumentError, "Use an HTTPS origin or HTTP loopback address"
      end
      raise ArgumentError, "Invalid timeout" unless timeout.positive? && timeout.finite?

      @base = origin
      @key = key.dup.freeze
      @timeout = timeout
    end

    def inspect
      "#<Shortify::Transport host=#{@base.host}>"
    end

    # Convert SDK keyword arguments only. Preserve user JSON keys and values.
    def wire(fields)
      fields.transform_keys { |name| name.to_s.gsub(/_([a-z])/) { Regexp.last_match(1).upcase } }
    end

    def call(verb, path, query: {}, body: nil, idempotency_key: nil)
      target = "/v1/#{path}"
      encoded = URI.encode_www_form(wire(query).compact)
      target += "?#{encoded}" unless encoded.empty?
      http = Net::HTTP.new(@base.hostname, @base.port, nil)
      http.use_ssl = @base.scheme == "https"
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER if http.use_ssl?
      http.open_timeout = http.read_timeout = http.write_timeout = @timeout
      http.max_retries = 0
      request = verb.new(target, {
        "api-key" => @key, "Accept" => "application/json",
        "X-Shortify-Sdk-Name" => "shortify-ruby", "X-Shortify-Sdk-Version" => "0.1.0"
      })
      if idempotency_key
        raise ArgumentError, "Invalid idempotency key" unless idempotency_key.match?(/\A[!-~]{1,255}\z/)
        request["Idempotency-Key"] = idempotency_key
      end
      if body
        request.content_type = "application/json"
        request.body = JSON.generate(body)
      end
      parse(http.request(request))
    rescue Timeout::Error
      raise Error.new("timeout", "Shortify request timed out"), cause: nil
    rescue SystemCallError, IOError, SocketError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse
      raise Error.new("transport_error", "Shortify request failed"), cause: nil
    end

    private

    def parse(response)
      status = response.code.to_i
      request_id = response["x-request-id"]
      delay = response["retry-after"]
      delay = delay && delay.match?(/\A\d+\z/) ? delay.to_i : nil
      begin
        result = JSON.parse(response.body.to_s)
      rescue JSON::ParserError
        result = nil
      end
      if result.is_a?(Hash)
        request_id = result["requestId"] if result["requestId"].is_a?(String)
        error = result["error"]
        if result["success"] == false && error.is_a?(Hash) && error["code"].is_a?(String)
          raise Error.new(error["code"], error["message"], status: status, request_id: request_id,
                          retry_after: delay, details: error["details"])
        end
        data = result["data"]
        page = result["pagination"]
        valid = data.is_a?(Hash) || (data.is_a?(Array) && page.is_a?(Hash) && page.key?("hasMore"))
        if (200..299).cover?(status) && result["success"] == true && request_id && valid
          return Response.new(data: data, request_id: request_id, pagination: page)
        end
      end
      raise Error.new("invalid_response", "Invalid Shortify response", status: status,
                      request_id: request_id, retry_after: delay)
    end
  end

  class Resource
    def initialize(http, path)
      @http = http
      @path = path
    end

    private

    def id(value)
      raise ArgumentError, "Invalid resource ID" unless value.is_a?(String) && value.match?(/\A[\w-]+\z/)
      value
    end
  end

  class Inventory < Resource
    def list(**query)
      @http.call(Net::HTTP::Get, @path, query: query)
    end

    def get(resource_id)
      @http.call(Net::HTTP::Get, "#{@path}/#{id(resource_id)}")
    end

    def each(**query)
      return enum_for(__method__, **query) unless block_given?

      seen = { query[:cursor] => true }
      loop do
        page = list(**query)
        page.data.each { |entry| yield entry }
        break unless page.pagination.fetch("hasMore")

        cursor = page.pagination["nextCursor"]
        if !cursor || seen[cursor]
          raise Error.new("invalid_response", "Invalid next cursor", status: 200, request_id: page.request_id)
        end
        seen[cursor] = true
        query[:cursor] = cursor
      end
    end
  end

  class Links < Inventory
    def create(idempotency_key: nil, **fields)
      @http.call(Net::HTTP::Post, @path, body: @http.wire(fields), idempotency_key: idempotency_key)
    end

    def update(link_id, **patch)
      @http.call(Net::HTTP::Patch, "#{@path}/#{id(link_id)}", body: @http.wire(patch))
    end

    # Permanently removes the link.
    def delete(link_id)
      @http.call(Net::HTTP::Delete, "#{@path}/#{id(link_id)}")
    end
  end

  class Analytics < Resource
    def link(link_id, **query)
      @http.call(Net::HTTP::Get, "analytics/links/#{id(link_id)}", query: query)
    end

    def app(app_id, **query)
      @http.call(Net::HTTP::Get, "analytics/deep-link-apps/#{id(app_id)}", query: query)
    end

    def events(**query)
      @http.call(Net::HTTP::Get, "analytics/events", query: query)
    end
  end

  class Events < Resource
    def track(name, **fields)
      publish([fields.merge(name: name)])
    end

    def publish(events)
      raise ArgumentError, "Send 1 to 50 events" unless (1..50).cover?(events.size)
      batch = events.map do |event|
        item = @http.wire(event)
        unless %w[linkId clickId attributionId].any? { |field| !item[field].to_s.strip.empty? }
          raise ArgumentError, "Each event must have link context"
        end
        item
      end
      @http.call(Net::HTTP::Post, @path, body: { events: batch })
    end
  end

  class Client
    attr_reader :links, :deep_links, :domains, :analytics, :events

    def initialize(server_key, base_url: "https://api.shortify.com", timeout: 10)
      http = Transport.new(server_key, base_url, timeout)
      @links = Links.new(http, "links")
      @deep_links = Links.new(http, "deep-links")
      @domains = Inventory.new(http, "domains")
      @analytics = Analytics.new(http, "analytics")
      @events = Events.new(http, "events")
    end
  end
end
