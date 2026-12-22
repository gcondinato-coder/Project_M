<?php
declare(strict_types=1);

namespace ProjectM\Postgresql;

use Throwable;

require_once __DIR__ . '/bootstrap.php';

configure_http();
$pdo = null;
try {
    $credentials = validate_login(read_json_request(MAX_LOGIN_BODY_BYTES));
    $pdo = database();
    $statement = $pdo->prepare(
        'SELECT id, role_id, first_name, last_name, email, password_hash, account_status
         FROM users WHERE email = :email LIMIT 1'
    );
    $statement->execute(['email' => $credentials['email']]);
    $user = $statement->fetch();
    // This dummy hash is never a provisioned account. Unknown emails still pay
    // the password verification cost without issuing a token.
    $hash = $user ? (string)$user['password_hash']
        : '$2y$10$92IXUNpkjO0rOQ5byMi.Ye4oKoEa3Ro9llC/.og/at2uheWG/igi.';
    $validPassword = password_verify($credentials['password'], $hash);
    if (!$user || !$validPassword) {
        throw new ApiException(401, 'Unable to sign in with these credentials.');
    }
    if ($user['account_status'] !== 'active') {
        throw new ApiException(403, 'This account is not available. Contact an administrator.');
    }

    $token = bin2hex(random_bytes(32));
    $expiresAt = gmdate('Y-m-d\TH:i:s\Z', time() + session_lifetime_seconds());
    $pdo->beginTransaction();
    $insert = $pdo->prepare(
        'INSERT INTO api_sessions (user_id, token_hash, expires_at)
         VALUES (:user_id, :token_hash, :expires_at)'
    );
    $insert->execute(['user_id' => $user['id'], 'token_hash' => hash('sha256', $token), 'expires_at' => $expiresAt]);
    $newHash = password_needs_rehash($hash, PASSWORD_DEFAULT)
        ? password_hash($credentials['password'], PASSWORD_DEFAULT) : $hash;
    $update = $pdo->prepare('UPDATE users SET last_login_at = CURRENT_TIMESTAMP, password_hash = :password_hash WHERE id = :id');
    $update->execute(['id' => $user['id'], 'password_hash' => $newHash]);
    $pdo->commit();

    json_response(200, [
        'success' => true,
        'user' => [
            'id' => (int)$user['id'],
            'role_id' => (int)$user['role_id'],
            'first_name' => (string)$user['first_name'],
            'last_name' => (string)$user['last_name'],
            'email' => (string)$user['email'],
            'account_status' => (string)$user['account_status'],
        ],
        'access_token' => $token,
        'expires_at' => $expiresAt,
    ]);
} catch (Throwable $error) {
    roll_back_safely($pdo);
    fail_request($error, 'login');
}
