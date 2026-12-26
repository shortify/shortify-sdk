# Shortify for PHP

Requires PHP 8.2+, cURL and JSON on a trusted backend. Install with Composer.

```sh
composer require shortify/sdk
```

Load `vendor/autoload.php` before using the client.

```php
<?php
use Shortify\Client;
use Shortify\ShortifyException;

require __DIR__ . '/vendor/autoload.php';
$api = new Client(getenv('SHORTIFY_SERVER_KEY') ?: throw new RuntimeException('Missing key'));

try {
    $response = $api->links->create([
        'url' => 'https://example.com/products/tea',
        'domain' => 'go.example.com',
    ], 'catalog-tea-v1');
    echo $response->data->shortLink, PHP_EOL;
} catch (ShortifyException $error) {
    error_log($error->errorCode . ' ' . $error->requestId);
    throw $error;
}
```

Use a unique second argument for each create job. Reuse that value only for the same payload. The optional constructor arguments are `baseUrl` and `timeoutMs`. API errors expose `status`, `errorCode`, `requestId`, `retryAfter` in seconds and `details`.

- `$api->links` and `$api->deepLinks` support `create`, `list`, `get`, `update` and permanent `delete`. For app links send `['appId' => $appId, 'key' => 'tea', 'objects' => ['sku' => 'tea']]`. Clear notes with `['comments' => null]` on update.
- `$api->domains->list()` and `$api->domains->get($id)` inspect domains. Pass `['cursor' => $page->pagination->nextCursor]` along with existing filters when `hasMore` is true.
- `$api->analytics->link($id, ['range' => '7d'])` and `$api->analytics->app($id)` return reports. Use `$api->analytics->events(['eventType' => 'customer_event'])` for the raw export.
- `$api->events->track('purchase', ['linkId' => $id, 'eventId' => $orderId])` submits one event. `publish($events)` accepts 1–50 entries.

See the [API and event guidelines](../docs/api.md) in the source checkout. Never send tenant keys or full event payloads to error logs.
