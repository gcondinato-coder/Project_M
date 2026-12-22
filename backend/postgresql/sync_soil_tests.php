<?php
declare(strict_types=1);

namespace ProjectM\Postgresql;

use Throwable;

require_once __DIR__ . '/bootstrap.php';

configure_http();
$pdo = null;
try {
    $tests = validate_sync(read_json_request(MAX_SYNC_BODY_BYTES));
    $token = bearer_token(authorization_header());
    $pdo = database();
    $pdo->beginTransaction();
    $userId = authenticated_user_id($pdo, $token);
    $insert = $pdo->prepare(
        'INSERT INTO soil_tests (
            user_id, client_test_id, source_record_id, area_id, area_name, recorded_at,
            salinity, ph, soil_type, moisture, nitrogen, phosphorus, potassium,
            recommended_species, payload_sha256
         ) VALUES (
            :user_id, :client_test_id, :source_record_id, :area_id, :area_name, :recorded_at,
            :salinity, :ph, :soil_type, :moisture, :nitrogen, :phosphorus, :potassium,
            :recommended_species, :payload_sha256
         ) ON CONFLICT (user_id, client_test_id) DO NOTHING RETURNING client_test_id'
    );
    // Compare retained columns directly: older hashes also included metadata
    // that is no longer stored. PostgreSQL compares timestamps/numbers using
    // their column types, and nullable values must match null exactly.
    $existing = $pdo->prepare(
        'SELECT 1 FROM soil_tests
         WHERE user_id = :user_id AND client_test_id = :client_test_id
           AND source_record_id = :source_record_id
           AND area_id = :area_id AND area_name = :area_name
           AND recorded_at = :recorded_at AND salinity = :salinity
           AND ph IS NOT DISTINCT FROM :ph
           AND soil_type IS NOT DISTINCT FROM :soil_type
           AND moisture = :moisture AND nitrogen = :nitrogen
           AND phosphorus = :phosphorus AND potassium = :potassium
           AND recommended_species IS NOT DISTINCT FROM :recommended_species'
    );
    $acknowledged = [];
    foreach ($tests as $test) {
        $fingerprint = payload_hash($test);
        $parameters = $test + ['user_id' => $userId, 'payload_sha256' => $fingerprint];
        // Preserve fractional values when PDO binds numeric parameters.
        foreach ($parameters as $key => $value) {
            if (is_float($value)) {
                $parameters[$key] = json_encode($value, JSON_THROW_ON_ERROR | JSON_PRESERVE_ZERO_FRACTION);
            }
        }
        $insert->execute($parameters);
        if ($insert->fetchColumn() === false) {
            $existingParameters = $parameters;
            unset($existingParameters['payload_sha256']);
            $existing->execute($existingParameters);
            if ($existing->fetchColumn() === false) {
                throw new ApiException(409, 'A saved test ID already exists with different data.');
            }
        }
        $acknowledged[] = $test['client_test_id'];
    }
    $pdo->commit();
    // A dropped response is safe: a retry matches the unique key and readings.
    // Never acknowledge an insertion before the entire batch has committed.
    json_response(200, ['success' => true, 'acknowledged_ids' => $acknowledged]);
} catch (Throwable $error) {
    roll_back_safely($pdo);
    fail_request($error, 'soil sync');
}
