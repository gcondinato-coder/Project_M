<?php
declare(strict_types=1);

namespace ProjectM\Postgresql;

use Throwable;

require_once __DIR__ . '/bootstrap.php';

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}
try {
    $email = (string)($argv[1] ?? '');
    $firstName = (string)($argv[2] ?? '');
    $lastName = (string)($argv[3] ?? '');
    if (count($argv) !== 4 || strlen($firstName) > 100 || strlen($lastName) > 100) {
        throw new ApiException(422, 'Usage: php provision_user.php email first_name last_name; supply password on stdin.');
    }
    // No password in source, command arguments, output or database plaintext.
    $password = rtrim((string)fgets(STDIN, 131), "\r\n");
    $credentials = validate_login((object)['email' => $email, 'password' => $password]);
    $pdo = database();
    $statement = $pdo->prepare(
        'INSERT INTO users (email, first_name, last_name, password_hash)
         VALUES (:email, :first_name, :last_name, :password_hash) RETURNING id'
    );
    $statement->execute([
        'email' => $credentials['email'],
        'first_name' => $firstName,
        'last_name' => $lastName,
        'password_hash' => password_hash($credentials['password'], PASSWORD_DEFAULT),
    ]);
    fwrite(STDOUT, 'Created user ID ' . $statement->fetchColumn() . ".\n");
} catch (Throwable $error) {
    fwrite(STDERR, $error instanceof ApiException ? $error->getMessage() . "\n" : "Could not provision the user. Check the database configuration and email uniqueness.\n");
    exit(1);
}
