<?php
declare(strict_types=1);

require_once __DIR__ . '/bootstrap.php';

$input = read_json_request();

if (!is_string($input['email'] ?? null) || !is_string($input['password'] ?? null)) {
    json_response(422, ['success' => false, 'message' => 'Email and password are required.']);
}

$email = strtolower(trim($input['email']));
$password = $input['password'];

if (
    $email === ''
    || $password === ''
    || strlen($email) > 254
    || strlen($password) > 128
    || filter_var($email, FILTER_VALIDATE_EMAIL) === false
) {
    json_response(422, ['success' => false, 'message' => 'Enter valid login details.']);
}

try {
    $pdo = database();
    $statement = $pdo->prepare(
        'SELECT id, role_id, first_name, last_name, email, password_hash, account_status
         FROM users
         WHERE email = :email
         LIMIT 1'
    );
    $statement->execute(['email' => $email]);
    $user = $statement->fetch();

    // Running a hash check for unknown accounts reduces email-enumeration timing clues.
    $passwordHash = $user
        ? (string)$user['password_hash']
        : '$2y$10$92IXUNpkjO0rOQ5byMi.Ye4oKoEa3Ro9llC/.og/at2uheWG/igi.';
    $passwordIsValid = password_verify($password, $passwordHash);

    if (!$user || !$passwordIsValid) {
        json_response(401, [
            'success' => false,
            'message' => 'Unable to sign in with these credentials.',
        ]);
    }

    if (!hash_equals('active', strtolower((string)$user['account_status']))) {
        json_response(403, [
            'success' => false,
            'message' => 'This account is not available. Contact an administrator.',
        ]);
    }

    $newPasswordHash = null;
    if (password_needs_rehash($passwordHash, PASSWORD_DEFAULT)) {
        $newPasswordHash = password_hash($password, PASSWORD_DEFAULT);
    }

    if ($newPasswordHash !== null) {
        $update = $pdo->prepare(
            'UPDATE users
             SET last_login_at = NOW(), password_hash = :password_hash
             WHERE id = :id'
        );
        $update->execute(['id' => $user['id'], 'password_hash' => $newPasswordHash]);
    } else {
        $update = $pdo->prepare('UPDATE users SET last_login_at = NOW() WHERE id = :id');
        $update->execute(['id' => $user['id']]);
    }

    json_response(200, [
        'success' => true,
        'message' => 'Login successful.',
        'user' => [
            'id' => (int)$user['id'],
            'role_id' => (int)$user['role_id'],
            'first_name' => (string)$user['first_name'],
            'last_name' => (string)$user['last_name'],
            'email' => (string)$user['email'],
            'account_status' => (string)$user['account_status'],
        ],
    ]);
} catch (Throwable $error) {
    error_log('Project M.A.N.G.R.O.V.E login error: ' . $error->getMessage());
    json_response(500, [
        'success' => false,
        'message' => 'The login service is temporarily unavailable.',
    ]);
}
