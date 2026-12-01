#!/bin/bash
set -e

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y postgresql postgresql-contrib postgresql-16-pglogical php php-pgsql apache2

# Configure PostgreSQL for DMS logical replication
PG_CONF="/etc/postgresql/16/main/postgresql.conf"
PG_HBA="/etc/postgresql/16/main/pg_hba.conf"

sed -i "s/#listen_addresses = 'localhost'/listen_addresses = '*'/" $PG_CONF
cat <<EOF >> $PG_CONF
wal_level = 'logical'
max_replication_slots = 10
max_wal_senders = 10
shared_preload_libraries = 'pglogical'
EOF

cat <<EOF >> $PG_HBA
host    all             all             0.0.0.0/0               scram-sha-256
host    replication     all             0.0.0.0/0               scram-sha-256
EOF

systemctl restart postgresql

# Create DB, DMS user, pglogical extension, and 10,000 random rows
sudo -u postgres psql <<EOF
CREATE DATABASE app_db;
CREATE USER dms_user WITH REPLICATION SUPERUSER PASSWORD '${db_password}';

\c app_db
CREATE EXTENSION IF NOT EXISTS pglogical;

CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    username VARCHAR(50) NOT NULL,
    email VARCHAR(100) NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO users (username, email)
SELECT 
    'user_' || i,
    'user_' || i || '_' || substr(md5(random()::text), 1, 6) || '@example.com'
FROM generate_series(1, 10000) AS i;
EOF

# Deploy PHP application
rm -f /var/www/html/index.html
cat <<'EOF' > /var/www/html/index.php
<?php
$host = getenv('DB_HOST') ?: '127.0.0.1';
$db   = 'app_db';
$user = 'dms_user';
$pass = '${db_password}';
$port = '5432';

$dsn = "pgsql:host=$host;port=$port;dbname=$db;";

try {
    $pdo = new PDO($dsn, $user, $pass, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);

    if (isset($_GET['write'])) {
        $rand = bin2hex(random_bytes(3));
        $stmt = $pdo->prepare("INSERT INTO users (username, email) VALUES (:u, :e)");
        $stmt->execute([
            ':u' => "live_user_$rand",
            ':e' => "live_$rand@example.com"
        ]);
        echo "<p style='color:green;'>Inserted new user: live_user_$rand</p>";
    }

    $count = $pdo->query("SELECT COUNT(*) FROM users")->fetchColumn();
    $latest = $pdo->query("SELECT * FROM users ORDER BY id DESC LIMIT 5")->fetchAll(PDO::FETCH_ASSOC);

    echo "<h2>Connected to Host: $host</h2>";
    echo "<p><strong>Total Users:</strong> $count</p>";
    echo "<a href='?write=1'><button>Insert New Test Record</button></a><br><br>";

    echo "<table border='1' cellpadding='6'><tr><th>ID</th><th>Username</th><th>Email</th><th>Created At</th></tr>";
    foreach ($latest as $row) {
        echo "<tr><td>{$row['id']}</td><td>{$row['username']}</td><td>{$row['email']}</td><td>{$row['created_at']}</td></tr>";
    }
    echo "</table>";

} catch (PDOException $e) {
    echo "Connection failed: " . $e->getMessage();
}
?>
EOF

systemctl restart apache2