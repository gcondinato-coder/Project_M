<?php
declare(strict_types=1);

const MAX_JSON_BODY_BYTES = 8192;

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, max-age=0');
header('X-Content-Type-Options: nosniff');
header('Referrer-Policy: no-referrer');

configure_cors();

function configure_cors(): void
{
    $origin = trim((string)($_SERVER['HTTP_ORIGIN'] ?? ''));
    $configured = (string)(getenv('MANGROVE_ALLOWED_ORIGINS') ?: '');
    $allowedOrigins = array_values(array_filter(array_map('trim', explode(',', $configured))));

    if ($origin !== '' && in_array($origin, $allowedOrigins, true)) {
        header('Access-Control-Allow-Origin: ' . $origin);
        header('Vary: Origin');
    }

    header('Access-Control-Allow-Methods: POST, OPTIONS');
    header('Access-Control-Allow-Headers: Content-Type, Accept');
    header('Access-Control-Max-Age: 600');

    if (($_SERVER['REQUEST_METHOD'] ?? '') === 'OPTIONS') {
        if ($origin !== '' && !in_array($origin, $allowedOrigins, true)) {
            json_response(403, ['success' => false, 'message' => 'Origin is not allowed.']);
        }
        http_response_code(204);
        exit;
    }
}

/** @param array<string, mixed> $payload */
function json_response(int $statusCode, array $payload): never
{
    http_response_code($statusCode);
    echo json_encode(
        $payload,
        JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE,
    );
    exit;
}

/** @return array<string, mixed> */
function read_json_request(): array
{
    if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
        header('Allow: POST, OPTIONS');
        json_response(405, ['success' => false, 'message' => 'Only POST requests are allowed.']);
    }

    $contentType = strtolower(trim((string)($_SERVER['CONTENT_TYPE'] ?? '')));
    if (!str_starts_with($contentType, 'application/json')) {
        json_response(415, ['success' => false, 'message' => 'Content-Type must be application/json.']);
    }

    $contentLength = (int)($_SERVER['CONTENT_LENGTH'] ?? 0);
    if ($contentLength > MAX_JSON_BODY_BYTES) {
        json_response(413, ['success' => false, 'message' => 'Request body is too large.']);
    }

    $rawBody = file_get_contents('php://input', false, null, 0, MAX_JSON_BODY_BYTES + 1);
    if ($rawBody === false || strlen($rawBody) > MAX_JSON_BODY_BYTES) {
        json_response(413, ['success' => false, 'message' => 'Request body is too large.']);
    }

    try {
        $input = json_decode($rawBody, true, 16, JSON_THROW_ON_ERROR);
    } catch (JsonException) {
        json_response(400, ['success' => false, 'message' => 'Invalid JSON request body.']);
    }

    if (!is_array($input)) {
        json_response(400, ['success' => false, 'message' => 'Invalid request body.']);
    }

    return $input;
}

function database(): PDO
{
    $host = (string)(getenv('MANGROVE_DB_HOST') ?: '127.0.0.1');
    $port = (string)(getenv('MANGROVE_DB_PORT') ?: '3306');
    $name = (string)(getenv('MANGROVE_DB_NAME') ?: 'project_mangrove_db');
    $user = (string)(getenv('MANGROVE_DB_USER') ?: 'root');
    $password = (string)(getenv('MANGROVE_DB_PASSWORD') ?: '');
    $environment = strtolower((string)(getenv('APP_ENV') ?: 'development'));

    if ($environment === 'production' && ($user === 'root' || $password === '')) {
        throw new RuntimeException('Secure production database credentials are required.');
    }

    return new PDO(
        "mysql:host={$host};port={$port};dbname={$name};charset=utf8mb4",
        $user,
        $password,
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
            PDO::ATTR_STRINGIFY_FETCHES => false,
        ],
    );
}
