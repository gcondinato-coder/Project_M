<?php
declare(strict_types=1);

namespace ProjectM\Postgresql;

use RuntimeException;
use stdClass;

require_once dirname(__DIR__) . '/validation.php';

$checks = 0;

function expect(bool $condition, string $message): void
{
    global $checks;
    if (!$condition) {
        throw new RuntimeException($message);
    }
    $checks++;
}

function rejects(callable $operation, int $status, string $message): void
{
    try {
        $operation();
    } catch (ApiException $error) {
        expect($error->status === $status, $message . ': unexpected HTTP status');
        return;
    }
    throw new RuntimeException($message . ': invalid input was accepted');
}

function sample_test(string $id = 'phone-a:soil-001'): stdClass
{
    return (object)[
        'client_test_id' => $id,
        'id' => '1720000000000000',
        'area_id' => 'temporary-01',
        'area_name' => 'Sampling point 1',
        'recorded_at' => '2026-10-13T12:34:56.123456+08:00',
        'salinity' => 32,
        'ph' => 7.8,
        'soil_type' => 'sandy clay',
        'moisture' => 95,
        'nitrogen' => 1450,
        'phosphorus' => 14.5,
        'potassium' => 290,
        'recommended_species' => 'Rhizophora mucronata',
    ];
}

$sample = sample_test();
$record = validate_sync((object)['tests' => [$sample]])[0];
expect($record['recorded_at'] === '2026-10-13T04:34:56.123456Z', 'Timestamp must retain the instant in UTC');

// Older app versions may still send these keys; they no longer affect saved
// records or retry identity, including when their old values are malformed.
$legacyMetadata = clone $sample;
$legacyMetadata->is_simulated = true;
$legacyMetadata->recommendation_is_exact_match = 'unused';
$legacyMetadata->matched_parameter_count = 100;
$legacyRecord = validate_soil_test($legacyMetadata);
foreach (['is_simulated', 'recommendation_is_exact_match', 'matched_parameter_count'] as $field) {
    expect(!array_key_exists($field, $record), 'New records must omit ' . $field);
    expect(!array_key_exists($field, $legacyRecord), 'Legacy records must omit ' . $field);
}
expect(payload_hash($legacyRecord) === payload_hash($record), 'Removed metadata must not affect retry identity');

$foreignOwner = clone $sample;
$foreignOwner->owner_user_id = 999;
$foreignOwner->user_id = 999;
$foreignOwner->owner_email = 'someone-else@example.test';
expect(payload_hash(validate_soil_test($foreignOwner)) === payload_hash($record), 'Payload ownership assertions must be ignored');
expect(!array_key_exists('user_id', validate_soil_test($foreignOwner)), 'Only the bearer session may supply a user ID');

$reordered = (object)array_reverse((array)$sample, true);
expect(payload_hash(validate_soil_test($reordered)) === payload_hash($record), 'JSON property ordering must not change retry identity');
$equivalent = clone $sample;
$equivalent->salinity = 32.0;
$equivalent->recorded_at = '2026-10-13T04:34:56.123456Z';
expect(payload_hash(validate_soil_test($equivalent)) === payload_hash($record), 'Equivalent numbers and timestamps must have equal retry hashes');
$changed = clone $sample;
$changed->moisture = 94;
expect(payload_hash(validate_soil_test($changed)) !== payload_hash($record), 'A changed immutable reading must change the retry hash');

$nullable = clone $sample;
foreach (['ph', 'soil_type', 'recommended_species'] as $field) {
    $nullable->{$field} = null;
}
$nullRecord = validate_soil_test($nullable);
expect($nullRecord['ph'] === null && $nullRecord['recommended_species'] === null, 'Unavailable nullable data must be supported');

$batch = [];
for ($index = 0; $index < MAX_SYNC_TESTS; $index++) {
    $batch[] = sample_test('test-' . $index);
}
expect(count(validate_sync((object)['tests' => $batch])) === 25, 'The maximum batch must be accepted');
$batch[] = sample_test('test-25');
rejects(fn() => validate_sync((object)['tests' => $batch]), 422, 'Oversized batch');
rejects(fn() => validate_sync((object)['tests' => []]), 422, 'Empty batch');
rejects(fn() => validate_sync((object)['tests' => (object)['0' => $sample]]), 422, 'Tests must be a JSON array');
rejects(fn() => validate_sync((object)['tests' => [$sample, clone $sample]]), 422, 'Duplicate client IDs in one batch');
rejects(fn() => validate_sync((object)['tests' => ['invalid']]), 422, 'A row must be an object');

$validBody = json_encode((object)['tests' => [$sample]], JSON_THROW_ON_ERROR);
$exactLimit = $validBody . str_repeat(' ', MAX_SYNC_BODY_BYTES - strlen($validBody));
expect(count(validate_sync(decode_json_body($exactLimit, MAX_SYNC_BODY_BYTES))) === 1, 'Body at byte limit must work');
rejects(fn() => decode_json_body($exactLimit . ' ', MAX_SYNC_BODY_BYTES), 413, 'Body over byte limit');
rejects(fn() => decode_json_body('{broken', MAX_SYNC_BODY_BYTES), 400, 'Malformed JSON');
rejects(fn() => decode_json_body('[]', MAX_SYNC_BODY_BYTES), 400, 'Top-level array');
rejects(fn() => decode_json_body('null', MAX_SYNC_BODY_BYTES), 400, 'Top-level null');

foreach ([
    ['salinity', -1], ['salinity', 1001], ['moisture', 101], ['ph', 14.1],
    ['nitrogen', 1000001], ['phosphorus', -0.1], ['potassium', '290'],
    ['nitrogen', INF], ['nitrogen', NAN], ['area_name', str_repeat('a', 201)],
    ['area_id', "bad\0id"], ['client_test_id', 'bad id'],
    ['recorded_at', '2026-10-13T12:34:56'], ['recorded_at', '2026-02-30T12:34:56Z'],
    ['recorded_at', '2026-10-13T24:00:00Z'], ['recorded_at', '2026-10-13T12:34:56+14:01'],
] as [$field, $value]) {
    $invalid = clone $sample;
    $invalid->{$field} = $value;
    rejects(fn() => validate_soil_test($invalid), 422, 'Reject invalid ' . $field);
}
$overflowBody = str_replace('"salinity":32', '"salinity":1e309', $validBody);
rejects(fn() => validate_sync(decode_json_body($overflowBody, MAX_SYNC_BODY_BYTES)), 422, 'JSON numeric overflow must not store infinity');

$boundaries = clone $sample;
$boundaries->salinity = 1000;
$boundaries->ph = 14;
$boundaries->moisture = 100;
$boundaries->nitrogen = 1000000;
$boundaries->phosphorus = 0;
$boundaries->potassium = 0;
expect(validate_soil_test($boundaries)['ph'] === 14.0, 'Inclusive numeric bounds');

$credentials = validate_login((object)['email' => '  PERSON@EXAMPLE.TEST ', 'password' => 'secret']);
expect($credentials['email'] === 'person@example.test', 'Login email normalization');
rejects(fn() => validate_login((object)['email' => 'bad', 'password' => 'secret']), 422, 'Invalid login email');
rejects(fn() => validate_login((object)['email' => 'person@example.test', 'password' => '']), 422, 'Empty password');
expect(validate_login((object)['email' => 'person@example.test', 'password' => str_repeat('p', 72)])['password'] === str_repeat('p', 72), 'A 72-byte password must be accepted');
rejects(fn() => validate_login((object)['email' => 'person@example.test', 'password' => str_repeat('p', 73)]), 422, 'Reject passwords over bcrypt byte limit');
$multibytePassword = str_repeat('é', 36);
expect(strlen($multibytePassword) === 72 && validate_login((object)['email' => 'person@example.test', 'password' => $multibytePassword])['password'] === $multibytePassword, 'A 72-byte UTF-8 password must be accepted');
rejects(fn() => validate_login((object)['email' => 'person@example.test', 'password' => str_repeat('é', 37)]), 422, 'Password limit counts UTF-8 bytes, not characters');

$token = bin2hex(random_bytes(32));
expect(bearer_token('Bearer ' . $token) === $token, 'Issued bearer format');
expect(hash('sha256', $token) !== $token, 'Database session value must not be the raw bearer');
rejects(fn() => bearer_token(''), 401, 'Missing bearer');
rejects(fn() => bearer_token('Basic ' . $token), 401, 'Wrong authentication scheme');
rejects(fn() => bearer_token('Bearer short'), 401, 'Malformed bearer');

fwrite(STDOUT, "Passed {$checks} PostgreSQL API validation checks (no database required).\n");
