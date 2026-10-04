<?php

declare(strict_types=1);
use Yhub\Sdk\Client;

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');
function respond(int $status, array $body): never
{
    http_response_code($status);
    echo json_encode($body, JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR);
    exit;
}
function fail(int $status, string $code): never
{
    respond($status, ['error' => $code]);
}
function season(int $ms): int
{
    $d = new DateTimeImmutable('@'.intdiv($ms, 1000));
    return (int)$d->modify('monday this week')->setTime(0, 0)->format('U') * 1000;
}
function category(array $h): ?string
{
    $chip = $h['chip'] ?? '';
    $ram = $h['ramBytes'] ?? 0;
    if (!is_string($chip) || !is_int($ram) || $ram < 4294967296 || $ram > 2199023255552) {
        return null;
    }
    if (preg_match('/^Apple M[1-5]( Pro| Max| Ultra)?$/D', $chip)) {
        $c = str_ends_with($chip, 'Pro') ? 'apple-pro' : ((str_ends_with($chip, 'Max') || str_ends_with($chip, 'Ultra')) ? 'apple-max-ultra' : 'apple-base');
    } elseif (str_starts_with($chip, 'Intel(R)')) {
        $c = 'intel';
    } else {
        return null;
    }
    return $c.'-'.($ram <= 17179869184 ? 'small' : ($ram <= 51539607552 ? 'medium' : 'large'));
}
function rows(Client $db, string $table): array
{
    $all = [];
    for ($offset = 0; $offset < 10000; $offset += 100) {
        $r = $db->collection($table)->list(['limit' => 100,'offset' => $offset]);
        $page = $r['data'] ?? $r;
        if (!is_array($page)) {
            fail(503, 'database_shape');
        }
        foreach ($page as $row) {
            $all[] = $row;
        }
        if (count($page) < 100) {
            return $all;
        }
    }
    fail(503, 'capacity');
}
function save(Client $db, string $table, array $row): void
{
    $db->collection($table)->patch($row['id'], ['payload' => $row['payload']]);
}
function uuid(mixed $v): bool
{
    return is_string($v) && preg_match('/^[a-f0-9-]{36}$/Di', $v) === 1;
}
function integer(array $b, string $k): int
{
    if (!isset($b[$k]) || !is_int($b[$k])) {
        fail(422, 'invalid_'.$k);
    }
    return $b[$k];
}


function intervalError(int $start, int $end, int $load, int $idle, int $joined, int $now): ?string
{
    if ($end <= $start || $end - $start > 900000 || $load < 0 || $idle < 0 || $load + $idle > $end - $start || $end > $now + 2000 || $start < $now - 172800000 || $start < $joined) {
        return 'invalid_interval';
    }
    return season($start) !== season($end - 1) ? 'season_boundary' : null;
}
if (defined('PRESSURE_RULES_ONLY')) {
    return;
}
try {
    require_once __DIR__.'/yhub.php';
    $config = require __DIR__.'/config.php';
    $now = (int)floor(microtime(true) * 1000);
    $action = $_GET['action'] ?? 'health';
    $method = $_SERVER['REQUEST_METHOD'];
    if ($action === 'health') {
        respond(200, ['service' => 'Pressure','apiVersion' => 1,'ruleVersion' => 1,'classificationVersion' => 1,'serverTime' => $now]);
    }
    if ((int)($_SERVER['CONTENT_LENGTH'] ?? 0) > 4096) {
        fail(413, 'request_too_large');
    }
    $raw = file_get_contents('php://input', false, null, 0, 4097);
    if (strlen($raw) > 4096) {
        fail(413, 'request_too_large');
    }
    $b = $raw === '' ? [] : json_decode($raw, true, 16, JSON_THROW_ON_ERROR);
    if (!is_array($b)) {
        fail(400, 'invalid_json');
    }
    $auth = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
    if (!preg_match('/^Bearer (yusr_[A-Za-z0-9]+)$/D', $auth, $match)) {
        fail(401, 'sign_in_required');
    }
    // One small PHP runtime per site. All Pressure writes serialize through this lock.
    // Persistent state is exclusively in the managed Database API, never in this lock file.
    $lock = fopen(sys_get_temp_dir().'/pressure-api-v1.lock', 'c');
    if (!$lock || !flock($lock, LOCK_EX | LOCK_NB)) {
        fail(429, 'busy_retry');
    }
    $userClient = new Client($config['url'].'/api', $match[1]);
    $me = $userClient->request('GET', 'auth/me');
    $user = $me['user'] ?? $me['data']['user'] ?? $me['data'] ?? null;
    if (!is_array($user) || !isset($user['id'])) {
        fail(401, 'invalid_session');
    }
    $uid = (int)$user['id'];
    $db = new Client($config['url'].'/api', $config['token']);
    $profiles = rows($db, 'profiles');
    $devices = rows($db, 'devices');
    $profile = null;
    foreach ($profiles as $r) {
        if (($r['payload']['uid'] ?? null) === $uid) {
            $profile = $r;
        }
    }
    // Bounded opportunistic retention cleanup. One managed row per request avoids write bursts.
    foreach ($devices as &$prune) {
        $before = $prune['payload'];
        $cutoff = season($now) - 604800000;
        $prune['payload']['seasons'] = array_filter($before['seasons'], fn ($k) => (int)$k >= $cutoff, ARRAY_FILTER_USE_KEY);
        $prune['payload']['receipts'] = array_values(array_filter($before['receipts'], fn ($r) => $r['end'] >= $now - 172800000));
        if ($before !== $prune['payload']) {
            save($db, 'devices', $prune);
            break;
        }
    }
    unset($prune);
    if ($action === 'join' && $method === 'POST') {
        $nick = $b['nickname'] ?? '';
        if (!is_string($nick) || !preg_match('/^[\p{L}\p{N} _.-]{2,24}$/uD', $nick)) {
            fail(422, 'invalid_nickname');
        }
        $hardware = $b['hardware'] ?? [];
        $cat = category($hardware);
        if (!$cat) {
            fail(422, 'unknown_hardware');
        }
        $device = $b['device'] ?? null;
        if (!uuid($device)) {
            fail(422, 'invalid_device');
        }
        $recovery = null;
        if (!$profile) {
            $recovery = bin2hex(random_bytes(24));
            $profile = $db->collection('profiles')->create(['payload' => ['uid' => $uid,'nickname' => $nick,'recoveryHash' => hash('sha256', $recovery),'blocked' => false]]);
        }
        if ($profile['payload']['blocked'] ?? false) {
            fail(403, 'excluded');
        }
        foreach ($devices as $d) {
            if (($d['payload']['device'] ?? null) === $device) {
                if ($d['payload']['uid'] !== $uid) {
                    fail(403, 'device_owner');
                }
                if ($d['payload']['category'] !== $cat || $d['payload']['hardware'] !== $hardware) {
                    fail(409, 'hardware_changed');
                }
                respond(200, ['device' => $device,'category' => $cat,'serverTime' => $now,'joinedAt' => $d['payload']['joinedAt'],'recoveryCode' => $recovery]);
            }
        }
        $count = count(array_filter($devices, fn ($d) => $d['payload']['uid'] === $uid));
        if ($count >= 5) {
            fail(422, 'device_limit');
        }
        $db->collection('devices')->create(['payload' => ['uid' => $uid,'device' => $device,'category' => $cat,'hardware' => $hardware,'joinedAt' => $now,'seasons' => [],'receipts' => [],'lastWrite' => 0,'excluded' => false]]);
        respond(201, ['device' => $device,'category' => $cat,'serverTime' => $now,'joinedAt' => $now,'recoveryCode' => $recovery]);
    }
    if ($action === 'recover' && $method === 'POST') {
        $code = $b['recoveryCode'] ?? '';
        if (!is_string($code) || !preg_match('/^[a-f0-9]{48}$/D', $code)) {
            fail(422, 'invalid_recovery');
        }
        if ($profile) {
            fail(409, 'already_participating');
        }
        foreach ($profiles as $old) {
            if (hash_equals($old['payload']['recoveryHash'] ?? '', hash('sha256', $code))) {
                if ($old['payload']['blocked'] ?? false) {
                    fail(403, 'excluded');
                }
                $oldUID = $old['payload']['uid'];
                // Retry-safe transfer: devices first, profile last. Existing session cannot alter a transferred device.
                foreach ($devices as $d) {
                    if ($d['payload']['uid'] === $oldUID) {
                        $d['payload']['uid'] = $uid;
                        save($db, 'devices', $d);
                    }
                }
                $newCode = bin2hex(random_bytes(24));
                $old['payload']['uid'] = $uid;
                $old['payload']['recoveryHash'] = hash('sha256', $newCode);
                save($db, 'profiles', $old);
                respond(200, ['recoveryCode' => $newCode]);
            }
        }
        fail(403, 'invalid_recovery');
    }
    if (!$profile) {
        fail(403, 'not_participating');
    }
    if ($action === 'leave' && $method === 'POST') {
        foreach ($devices as $d) {
            if ($d['payload']['uid'] === $uid) {
                $db->collection('devices')->delete($d['id']);
            }
        }
        $db->collection('profiles')->delete($profile['id']);
        respond(200, ['deleted' => true]);
    }
    if ($profile['payload']['blocked'] ?? false) {
        fail(403, 'excluded');
    }
    if ($action === 'recovery-code' && $method === 'POST') {
        $code = bin2hex(random_bytes(24));
        $profile['payload']['recoveryHash'] = hash('sha256', $code);
        save($db, 'profiles', $profile);
        respond(200, ['recoveryCode' => $code]);
    }
    $device = $b['device'] ?? $_GET['device'] ?? '';
    $own = null;
    foreach ($devices as $d) {
        if (($d['payload']['device'] ?? null) === $device) {
            $own = $d;
        }
    }
    if (!$own || $own['payload']['uid'] !== $uid) {
        fail(403, 'device_owner');
    }
    if ($own['payload']['excluded'] ?? false) {
        fail(403, 'excluded');
    }
    if ($action === 'submit' && $method === 'POST') {
        if (integer($b, 'ruleVersion') !== 1 || integer($b, 'policyVersion') !== 2 || integer($b, 'classificationVersion') !== 1) {
            fail(422, 'unsupported_version');
        }
        if (!uuid($b['id'] ?? null)) {
            fail(422, 'invalid_id');
        }
        $start = integer($b, 'start');
        $end = integer($b, 'end');
        $load = integer($b, 'load');
        $idle = integer($b, 'idle');
        $canonical = hash('sha256', json_encode([$b['id'],$device,$start,$end,$load,$idle,1,2,1]));
        $p = $own['payload'];
        foreach ($p['receipts'] as $receipt) {
            if ($receipt['id'] === $b['id']) {
                if ($receipt['hash'] !== $canonical) {
                    fail(409, 'id_conflict');
                }
                respond(200, ['accepted' => true,'duplicate' => true,'serverTime' => $now]);
            }
        }
        if ($error = intervalError($start, $end, $load, $idle, $p['joinedAt'], $now)) {
            fail(422, $error);
        }
        foreach ($p['receipts'] as $r) {
            if ($start < $r['end'] && $end > $r['start']) {
                fail(409, 'overlap');
            }
        }
        if ($now - $p['lastWrite'] < 5000) {
            fail(429, 'rate_limit');
        }
        $p['receipts'] = array_values(array_filter($p['receipts'], fn ($r) => $r['end'] >= $now - 172800000));
        if (count($p['receipts']) >= 512) {
            fail(429, 'receipt_limit');
        }
        $week = (string)season($start);
        $p['seasons'] = array_filter($p['seasons'], fn ($k) => (int)$k >= season($now) - 604800000, ARRAY_FILTER_USE_KEY);
        $total = $p['seasons'][$week] ?? ['load' => 0,'idle' => 0];
        $total['load'] += $load;
        $total['idle'] += $idle;
        if ($total['load'] + $total['idle'] > 604800000) {
            fail(422, 'impossible_total');
        }
        $p['seasons'][$week] = $total;
        $p['receipts'][] = ['id' => $b['id'],'hash' => $canonical,'start' => $start,'end' => $end];
        $p['lastWrite'] = $now;
        $own['payload'] = $p;
        save($db, 'devices', $own);
        respond(200, ['accepted' => true,'duplicate' => false,'serverTime' => $now]);
    }
    if ($action === 'board' && $method === 'GET') {
        $track = $_GET['track'] ?? 'load';
        if (!in_array($track, ['load','idle'], true)) {
            fail(422, 'invalid_track');
        }
        $period = $_GET['period'] ?? 'current';
        if (!in_array($period, ['current','previous'], true)) {
            fail(422, 'invalid_period');
        }
        $week = season($now) - ($period === 'previous' ? 604800000 : 0);
        $cat = $own['payload']['category'];
        $ranking = [];
        foreach ($devices as $d) {
            $p = $d['payload'];
            if ($p['category'] !== $cat || ($p['excluded'] ?? false)) {
                continue;
            }
            $owner = null;
            foreach ($profiles as $pr) {
                if ($pr['payload']['uid'] === $p['uid']) {
                    $owner = $pr['payload'];
                }
            }
            if (!$owner || ($owner['blocked'] ?? false)) {
                continue;
            }
            $time = (int)($p['seasons'][(string)$week][$track] ?? 0);
            if ($time === 0) {
                continue;
            }
            $ranking[] = ['device' => $p['device'],'nickname' => $owner['nickname'],'milliseconds' => $time,'own' => $p['device'] === $device];
        }
        usort($ranking, fn ($a, $b) => ($b['milliseconds'] <=> $a['milliseconds']) ?: strcmp($a['device'], $b['device']));
        $rank = 0;
        $last = null;
        $mine = null;
        foreach ($ranking as $i => &$r) {
            if ($r['milliseconds'] !== $last) {
                $rank = $i + 1;
            }
            $last = $r['milliseconds'];
            $r['rank'] = $rank;
            if ($r['own']) {
                $mine = $r;
            }
        }
        unset($r);
        respond(200, ['serverTime' => $now,'season' => $week,'category' => $cat,'track' => $track,'rows' => array_slice($ranking,0,100),'own' => $mine,'ownMilliseconds' => $mine['milliseconds'] ?? 0]);
    }
    fail(405,'method_not_allowed');
} catch (\Yhub\Sdk\Exceptions\YhubException $e) {
    fail($e->status >= 400 && $e->status < 500 ? $e->status : 503,'platform_unavailable');
} catch (JsonException) {
    fail(400,'invalid_json');
} catch (Throwable) {
    fail(503,'temporarily_unavailable');
}
