<?php
declare(strict_types=1);

namespace ProjectM\Postgresql;

use PDO;
use RuntimeException;
use stdClass;
use Throwable;

require_once __DIR__ . '/validation.php';

function configure_http(): void
{
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store, max-age=0');
    header('X-Content-Type-Options: nosniff');
    header('Referrer-Policy: no-referrer');
    $origin = trim((string)($_SERVER['HTTP_ORIGIN'] ?? ''));
    $allowed = array_values(array_filter(array_map('trim', explode(',',
        (string)(getenv('MANGROVE_ALLOWED_ORIGINS') ?: '')))));
    if ($origin !== '' && !in_array($origin, $allowed, true)) {
        json_response(403, ['success' => false, 'message' => 'Origin is not allowed.']);
    }
    if ($origin !== '') {
        header('Access-Control-Allow-Origin: ' . $origin);
        header('Vary: Origin');
    }
    header('Access-Control-Allow-Methods: POST, OPTIONS');
    header('Access-Control-Allow-Headers: Content-Type, Accept, Authorization');
    header('Access-Control-Max-Age: 600');
    if (($_SERVER['REQUEST_METHOD'] ?? '') === 'OPTIONS') {
        http_response_code(204);
        exit;
    }
}

/** @param array<string, mixed> $payload */
function json_response(int $statusCode, array $payload): never
{
    http_response_code($statusCode);
    echo json_encode($payload, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR);
    exit;
}

function read_json_request(int $maximumBytes): stdClass
{
    if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
        header('Allow: POST, OPTIONS');
        throw new ApiException(405, 'Only POST requests are allowed.');
    }
    $type = strtolower(trim(explode(';', (string)($_SERVER['CONTENT_TYPE'] ?? ''))[0]));
    if ($type !== 'application/json') {
        throw new ApiException(415, 'Content-Type must be application/json.');
    }
    if ((int)($_SERVER['CONTENT_LENGTH'] ?? 0) > $maximumBytes) {
        throw new ApiException(413, 'Request body is too large.');
    }
    $body = file_get_contents('php://input', false, null, 0, $maximumBytes + 1);
    if ($body === false) {
        throw new ApiException(400, 'Could not read the request body.');
    }
    return decode_json_body($body, $maximumBytes);
}

function required_environment(string $name): string
{
    $value = getenv($name);
    if ($value === false || $value === '' || str_contains($value, "\0")) {
        throw new RuntimeException("Missing or invalid environment setting: {$name}.");
    }
    return $value;
}

function database(): PDO
{
    $host = required_environment('MANGROVE_PG_HOST');
    $port = required_environment('MANGROVE_PG_PORT');
    $name = required_environment('MANGROVE_PG_NAME');
    $user = required_environment('MANGROVE_PG_USER');
    $password = required_environment('MANGROVE_PG_PASSWORD');
    $sslMode = (string)(getenv('MANGROVE_PG_SSLMODE') ?: 'verify-full');
    if (!preg_match('/\A[A-Za-z0-9_.:\[\]-]+\z/D', $host)
        || !ctype_digit($port) || (int)$port < 1 || (int)$port > 65535
        || !preg_match('/\A[A-Za-z_][A-Za-z0-9_-]{0,62}\z/D', $name)
        || !preg_match('/\A[A-Za-z_][A-Za-z0-9_-]{0,62}\z/D', $user)
        || !in_array($sslMode, ['disable', 'require', 'verify-ca', 'verify-full'], true)) {
        throw new RuntimeException('Invalid PostgreSQL connection settings.');
    }
    $environment = strtolower((string)(getenv('APP_ENV') ?: 'production'));
    if ($environment !== 'development' && ($user === 'postgres' || $sslMode === 'disable')) {
        throw new RuntimeException('Production requires a dedicated database user and TLS.');
    }
    $pdo = new PDO("pgsql:host={$host};port={$port};dbname={$name};sslmode={$sslMode}", $user, $password, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        PDO::ATTR_EMULATE_PREPARES => false,
        PDO::ATTR_STRINGIFY_FETCHES => false,
    ]);
    $pdo->exec("SET TIME ZONE 'UTC'");
    return $pdo;
}

function session_lifetime_seconds(): int
{
    $value = (string)(getenv('MANGROVE_SESSION_TTL_SECONDS') ?: '604800');
    if (!ctype_digit($value) || (int)$value < 300 || (int)$value > 2592000) {
        throw new RuntimeException('Session lifetime must be between 300 and 2592000 seconds.');
    }
    return (int)$value;
}

function authorization_header(): string
{
    return (string)($_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '');
}

function authenticated_user_id(PDO $pdo, string $token): int
{
    $statement = $pdo->prepare(
        "SELECT u.id FROM api_sessions s JOIN users u ON u.id = s.user_id
         WHERE s.token_hash = :token_hash AND s.expires_at > CURRENT_TIMESTAMP
           AND s.revoked_at IS NULL AND u.account_status = 'active'
         FOR SHARE OF s, u"
    );
    $statement->execute(['token_hash' => hash('sha256', $token)]);
    $id = $statement->fetchColumn();
    if ($id === false) {
        throw new ApiException(401, 'Your upload session expired. Sign in again.');
    }
    return (int)$id;
}

function roll_back_safely(?PDO $pdo): void
{
    try {
        if ($pdo !== null && $pdo->inTransaction()) {
            $pdo->rollBack();
        }
    } catch (Throwable) {
        // A lost database connection can also make rollback fail. Preserve the
        // original error and still return the generic JSON failure contract.
    }
}

function fail_request(Throwable $error, string $operation): never
{
    if ($error instanceof ApiException) {
        json_response($error->status, ['success' => false, 'message' => $error->getMessage()]);
    }
    // Do not log bearer tokens, passwords, request bodies or connection details.
    error_log('Project M PostgreSQL ' . $operation . ' failed (' . get_class($error) . ').');
    json_response(500, ['success' => false, 'message' => 'The service is temporarily unavailable.']);
}
