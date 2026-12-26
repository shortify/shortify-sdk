<?php
declare(strict_types=1);

use Shortify\Client;
use Shortify\ShortifyException;

require __DIR__ . '/../src/Shortify.php';

function check(bool $ok): void
{
    if (!$ok) throw new RuntimeException("SDK assertion failed");
}

function rejects(callable $fn): void
{
    try { $fn(); } catch (InvalidArgumentException) { return; }
    throw new RuntimeException("Expected local rejection");
}

rejects(fn() => new Client('pk_live_test'));
rejects(fn() => new Client('sk_live_test', 'http://example.org'));
$api = new Client('sk_live_test', getenv('SHORTIFY_MOCK_URL'));
rejects(fn() => $api->links->get('..'));
rejects(fn() => $api->events->publish([]));
$filters = ['search' => 'A + B/東京', 'limit' => 2, 'archived' => false];
$page = $api->links->list($filters);
check($page->requestId === 'req_1' && $page->data[1]->objects === null);
check($api->links->list($filters + ['cursor' => $page->pagination->nextCursor])->data === []);
$api->links->create(['url' => 'https://example.com/item', 'domain' => 'go.example.com'], 'create-1');
$api->deepLinks->list();
$api->deepLinks->create(['appId' => 'app_1', 'key' => 'offer', 'objects' => ['sku' => 'A1']], 'create-2');
foreach ([['link_1', $api->links], ['deep_1', $api->deepLinks]] as [$id, $group]) {
    check($group->get($id)->data->id === $id);
    $group->update($id, ['comments' => null]);
    check($group->delete($id)->data->deleted);
}
$api->domains->list();
check($api->domains->get('dom_1')->data->verified);
$report = $api->analytics->link('link_1', ['range' => '30d', 'traffic' => 'bots']);
check($report->data->summary->totalClicks === 9);
$api->analytics->app('app_1');
check($api->analytics->events(['eventType' => 'customer_event'])->data[0]->sdkEventName === 'purchase');
$receipt = $api->events->track('purchase', ['linkId' => 'link_1', 'eventId' => 'sale-1',
    'properties' => ['amount' => 12.5, 'trial' => false]]);
check($receipt->data->accepted[0]->status === 'queued');
foreach (['limited' => 429, 'redirect' => 307, 'broken' => 200] as $name => $status) {
    try {
        $api->links->get($name);
        throw new RuntimeException('Expected error');
    } catch (ShortifyException $error) {
        check($error->status === $status && $error->requestId === 'req_1');
        if ($name === 'limited') check($error->errorCode === 'rate_limited' && $error->retryAfter === 7);
    }
}
echo "PHP contract passed\n";
