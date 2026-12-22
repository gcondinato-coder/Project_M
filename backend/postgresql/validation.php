<?php
declare(strict_types=1);

namespace ProjectM\Postgresql;

use DateTimeImmutable;
use DateTimeZone;
use JsonException;
use RuntimeException;
use stdClass;

const MAX_SYNC_BODY_BYTES = 65536;
const MAX_LOGIN_BODY_BYTES = 8192;
const MAX_SYNC_TESTS = 25;

final class ApiException extends RuntimeException
{
    public function __construct(public readonly int $status, string $message)
    {
        parent::__construct($message);
    }
}

function decode_json_body(string $body, int $maximumBytes): stdClass
{
    if (strlen($body) > $maximumBytes) {
        throw new ApiException(413, 'Request body is too large.');
    }
    try {
        $input = json_decode($body, false, 16, JSON_THROW_ON_ERROR);
    } catch (JsonException) {
        throw new ApiException(400, 'Invalid JSON request body.');
    }
    if (!$input instanceof stdClass) {
        throw new ApiException(400, 'The request body must be a JSON object.');
    }
    return $input;
}

/** @return array{email: string, password: string} */
function validate_login(stdClass $input): array
{
    if (!is_string($input->email ?? null) || !is_string($input->password ?? null)) {
        throw new ApiException(422, 'Email and password are required.');
    }
    $email = strtolower(trim($input->email));
    $password = $input->password;
    if (strlen($email) > 254 || filter_var($email, FILTER_VALIDATE_EMAIL) === false
        // PASSWORD_DEFAULT can use bcrypt, which truncates after 72 bytes.
        // Reject longer input rather than allowing different passwords to match.
        || $password === '' || strlen($password) > 72 || str_contains($password, "\0")) {
        throw new ApiException(422, 'Enter valid login details.');
    }
    return ['email' => $email, 'password' => $password];
}

function bearer_token(string $authorization): string
{
    // Tokens issued by login.php are 32 cryptographically random bytes as hex.
    if (!preg_match('/\ABearer ([a-f0-9]{64})\z/iD', trim($authorization), $matches)) {
        throw new ApiException(401, 'Sign in again to upload saved tests.');
    }
    return $matches[1];
}

/** @return list<array<string, mixed>> */
function validate_sync(stdClass $input): array
{
    if (!is_array($input->tests ?? null) || !array_is_list($input->tests)
        || count($input->tests) < 1 || count($input->tests) > MAX_SYNC_TESTS) {
        throw new ApiException(422, 'Send between 1 and 25 soil tests per request.');
    }
    $records = [];
    $seen = [];
    foreach ($input->tests as $index => $test) {
        if (!$test instanceof stdClass) {
            throw new ApiException(422, 'Each soil test must be a JSON object.');
        }
        $record = validate_soil_test($test);
        if (isset($seen[$record['client_test_id']])) {
            throw new ApiException(422, 'A request cannot contain duplicate client_test_id values.');
        }
        $seen[$record['client_test_id']] = true;
        $records[] = $record;
    }
    return $records;
}

/** @return array<string, mixed> */
function validate_soil_test(stdClass $test): array
{
    $id = required_text($test, 'client_test_id', 128);
    if (!preg_match('/\A[A-Za-z0-9._:-]+\z/D', $id)) {
        throw new ApiException(422, 'Invalid client_test_id.');
    }
    // Ownership fields, local queue state and unknown fields are deliberately
    // excluded. Only the authenticated session decides the server user_id.
    return [
        'client_test_id' => $id,
        'source_record_id' => required_text($test, 'id', 128),
        'area_id' => required_text($test, 'area_id', 128),
        'area_name' => required_text($test, 'area_name', 200),
        'recorded_at' => validate_recorded_at(required_text($test, 'recorded_at', 40)),
        'salinity' => numeric_reading($test, 'salinity', 0, 1000),
        'ph' => numeric_reading($test, 'ph', 0, 14, true),
        'soil_type' => optional_text($test, 'soil_type', 100),
        'moisture' => numeric_reading($test, 'moisture', 0, 100),
        'nitrogen' => numeric_reading($test, 'nitrogen', 0, 1000000),
        'phosphorus' => numeric_reading($test, 'phosphorus', 0, 1000000),
        'potassium' => numeric_reading($test, 'potassium', 0, 1000000),
        'recommended_species' => optional_text($test, 'recommended_species', 200),
    ];
}

function required_text(stdClass $input, string $field, int $maximumBytes): string
{
    $value = $input->{$field} ?? null;
    if (!is_string($value) || trim($value) === '' || strlen($value) > $maximumBytes
        || preg_match('/[\x00-\x1f\x7f]/', $value)) {
        throw new ApiException(422, "Invalid {$field}.");
    }
    return $value;
}

function optional_text(stdClass $input, string $field, int $maximumBytes): ?string
{
    if (($input->{$field} ?? null) === null) {
        return null;
    }
    return required_text($input, $field, $maximumBytes);
}

function numeric_reading(stdClass $input, string $field, float $minimum, float $maximum, bool $nullable = false): ?float
{
    $value = $input->{$field} ?? null;
    if ($nullable && $value === null) {
        return null;
    }
    if ((!is_int($value) && !is_float($value)) || !is_finite((float)$value)
        || $value < $minimum || $value > $maximum) {
        throw new ApiException(422, "Invalid {$field} reading.");
    }
    return (float)$value;
}

function validate_recorded_at(string $value): string
{
    // A timezone is mandatory: a phone-local timestamp must not become a
    // different instant when the database/server runs in another timezone.
    if (!preg_match('/\A(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}:\d{2})\z/D', $value, $parts)
        || !checkdate((int)$parts[2], (int)$parts[3], (int)$parts[1])
        || (int)$parts[4] > 23 || (int)$parts[5] > 59 || (int)$parts[6] > 59) {
        throw new ApiException(422, 'recorded_at must be an ISO 8601 timestamp with a timezone.');
    }
    $zone = $parts[8];
    if ($zone !== 'Z') {
        $hours = (int)substr($zone, 1, 2);
        $minutes = (int)substr($zone, 4, 2);
        if ($hours > 14 || $minutes > 59 || ($hours === 14 && $minutes !== 0)) {
            throw new ApiException(422, 'Invalid recorded_at timezone.');
        }
    }
    return (new DateTimeImmutable($value))->setTimezone(new DateTimeZone('UTC'))
        ->format('Y-m-d\TH:i:s.u\Z');
}

/** @param array<string, mixed> $record */
function payload_hash(array $record): string
{
    // validate_soil_test supplies a fixed key order and normalized numbers/time.
    return hash('sha256', json_encode($record, JSON_THROW_ON_ERROR | JSON_PRESERVE_ZERO_FRACTION));
}
