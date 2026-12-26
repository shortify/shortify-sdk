<?php

declare(strict_types=1);

namespace Shortify;

use InvalidArgumentException;
use JsonException;
use RuntimeException;
use SensitiveParameter;
use stdClass;

final readonly class Response
{
    /** @param stdClass|list<stdClass> $data */
    public function __construct(
        public stdClass|array $data,
        public string $requestId,
        public ?stdClass $pagination = null
    ) {}
}

final class ShortifyException extends RuntimeException
{
    public function __construct(
        public readonly string $errorCode,
        string $message,
        public readonly int $status = 0,
        public readonly ?string $requestId = null,
        public readonly ?int $retryAfter = null,
        public readonly mixed $details = null
    ) {
        parent::__construct($message, $status);
    }
}

/** Use on a trusted server. Each instance is bound to one workspace. */
final readonly class Client
{
    public Links $links;
    public Links $deepLinks;
    public Domains $domains;
    public Analytics $analytics;
    public Events $events;

    public function __construct(
        #[SensitiveParameter] string $serverKey,
        string $baseUrl = 'https://api.shortify.com',
        int $timeoutMs = 10000
    ) {
        $http = new Transport($serverKey, $baseUrl, $timeoutMs);
        $this->links = new Links($http, 'links');
        $this->deepLinks = new Links($http, 'deep-links');
        $this->domains = new Domains($http);
        $this->analytics = new Analytics($http);
        $this->events = new Events($http);
    }
}

/** @internal */
final readonly class Transport
{
    private string $base;

    public function __construct(
        #[SensitiveParameter] private string $key,
        string $origin,
        private int $timeoutMs
    ) {
        if (!preg_match('/\Ask_(live|web)_[!-~]+\z/', $key)) {
            throw new InvalidArgumentException('Expected a Server API Key.');
        }
        $parts = parse_url($origin);
        $loopback = in_array($parts['host'] ?? '', ['127.0.0.1', 'localhost', '[::1]'], true);
        if (!$parts || !isset($parts['host'], $parts['scheme']) ||
            !preg_match('~\Ahttps?://(?:[a-zA-Z0-9.-]+|\[::1\])(?::[0-9]+)?/?\z~', $origin) ||
            ($parts['scheme'] !== 'https' && !$loopback) || $timeoutMs < 1) {
            throw new InvalidArgumentException('Use an HTTPS origin and a positive timeout.');
        }
        $this->base = rtrim($origin, '/') . '/v1/';
    }

    public function __debugInfo(): array { return ['baseUrl' => $this->base]; }

    public static function id(string $value): string
    {
        if (!preg_match('/\A[A-Za-z0-9_-]+\z/', $value)) {
            throw new InvalidArgumentException('Invalid resource ID.');
        }
        return $value;
    }

    public function send(string $method, string $path, array $query = [], ?array $body = null,
                         ?string $idempotencyKey = null): Response
    {
        $headers = [
            'api-key: ' . $this->key, 'Accept: application/json',
            'X-Shortify-Sdk-Name: shortify-php', 'X-Shortify-Sdk-Version: 0.1.0',
        ];
        if ($idempotencyKey !== null) {
            if (!preg_match('/\A[!-~]{1,255}\z/', $idempotencyKey)) {
                throw new InvalidArgumentException('Invalid idempotency key.');
            }
            $headers[] = 'Idempotency-Key: ' . $idempotencyKey;
        }
        foreach ($query as $key => $value) {
            if (is_bool($value)) {
                $query[$key] = $value ? 'true' : 'false';
            }
        }
        $url = $this->base . $path;
        if ($query) {
            $url .= '?' . http_build_query($query, '', '&', PHP_QUERY_RFC3986);
        }
        $curl = curl_init($url);
        if ($body !== null) {
            $headers[] = 'Content-Type: application/json';
            foreach (['objects', 'tracking', 'platformOverrides', 'socialPreview'] as $field) {
                if (($body[$field] ?? null) === []) {
                    $body[$field] = new stdClass();
                }
            }
            curl_setopt($curl, CURLOPT_POSTFIELDS, json_encode((object) $body, JSON_THROW_ON_ERROR));
        }
        $id = null;
        $delay = null;
        curl_setopt_array($curl, [
            CURLOPT_CUSTOMREQUEST => $method,
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_HTTPHEADER => $headers,
            CURLOPT_TIMEOUT_MS => $this->timeoutMs,
            CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_HEADERFUNCTION => static function ($handle, string $line) use (&$id, &$delay): int {
                $parts = explode(':', $line, 2);
                if (count($parts) === 2) {
                    $name = strtolower(trim($parts[0]));
                    $value = trim($parts[1]);
                    if ($name === 'x-request-id') $id = $value;
                    if ($name === 'retry-after' && preg_match('/^[0-9]+$/', $value)) $delay = (int) $value;
                }
                return strlen($line);
            },
        ]);
        $raw = curl_exec($curl);
        if ($raw === false) {
            $code = curl_errno($curl) === CURLE_OPERATION_TIMEDOUT ? 'timeout' : 'transport_error';
            throw new ShortifyException($code, 'Shortify request failed.');
        }
        $status = curl_getinfo($curl, CURLINFO_RESPONSE_CODE);
        try {
            $result = json_decode($raw, false, 512, JSON_THROW_ON_ERROR | JSON_BIGINT_AS_STRING);
        } catch (JsonException) {
            $result = null;
        }
        if (is_string($result->requestId ?? null)) $id = $result->requestId;
        $error = $result->error ?? null;
        if (($result->success ?? null) === false && is_string($error->code ?? null) && is_string($error->message ?? null)) {
            throw new ShortifyException($error->code, $error->message, $status, $id, $delay, $error->details ?? null);
        }
        $data = $result->data ?? null;
        $page = $result->pagination ?? null;
        if ($status < 200 || $status >= 300 || ($result->success ?? null) !== true || !$id ||
            !($data instanceof stdClass || is_array($data) && is_bool($page->hasMore ?? null)) ||
            ($page !== null && !($page instanceof stdClass))) {
            throw new ShortifyException('invalid_response', 'Invalid Shortify response.', $status, $id, $delay);
        }
        return new Response($data, $id, $page);
    }
}

final readonly class Links
{
    /** @internal */
    public function __construct(private Transport $http, private string $path) {}

    public function list(array $filters = []): Response
    {
        return $this->http->send('GET', $this->path, $filters);
    }

    public function create(array $fields, ?string $idempotencyKey = null): Response
    {
        return $this->http->send('POST', $this->path, body: $fields, idempotencyKey: $idempotencyKey);
    }

    public function get(string $id): Response
    {
        return $this->http->send('GET', $this->path . '/' . Transport::id($id));
    }

    public function update(string $id, array $patch): Response
    {
        return $this->http->send('PATCH', $this->path . '/' . Transport::id($id), body: $patch);
    }

    /** Permanently deletes the link. */
    public function delete(string $id): Response
    {
        return $this->http->send('DELETE', $this->path . '/' . Transport::id($id));
    }
}

final readonly class Domains
{
    public function __construct(private Transport $http) {}

    public function list(array $filters = []): Response
    {
        return $this->http->send('GET', 'domains', $filters);
    }

    public function get(string $id): Response
    {
        return $this->http->send('GET', 'domains/' . Transport::id($id));
    }
}

final readonly class Analytics
{
    public function __construct(private Transport $http) {}

    public function link(string $id, array $query = []): Response
    {
        return $this->http->send('GET', 'analytics/links/' . Transport::id($id), $query);
    }

    public function app(string $id, array $query = []): Response
    {
        return $this->http->send('GET', 'analytics/deep-link-apps/' . Transport::id($id), $query);
    }

    public function events(array $query = []): Response
    {
        return $this->http->send('GET', 'analytics/events', $query);
    }
}

final readonly class Events
{
    public function __construct(private Transport $http) {}

    public function track(string $name, array $context): Response
    {
        return $this->publish([['name' => $name] + $context]);
    }

    public function publish(array $events): Response
    {
        if (!array_is_list($events) || !$events || count($events) > 50) {
            throw new InvalidArgumentException('Send 1 to 50 events.');
        }
        foreach ($events as $i => $event) {
            if (empty($event['linkId']) && empty($event['clickId']) && empty($event['attributionId'])) {
                throw new InvalidArgumentException('Each event needs link context.');
            }
            if (($event['properties'] ?? null) === []) $events[$i]['properties'] = new stdClass();
        }
        return $this->http->send('POST', 'events', body: ['events' => $events]);
    }
}
