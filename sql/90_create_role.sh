#!/bin/bash
set -Eeuo pipefail
# Локальное создание технической роли PostgreSQL; переменные окружения задаются при запуске.
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v app_password="$APP_DB_PASSWORD" <<'SQL'
SELECT format('CREATE ROLE courier_app LOGIN PASSWORD %L', :'app_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'courier_app') \gexec
ALTER ROLE courier_app PASSWORD :'app_password';
REVOKE ALL ON ALL ROUTINES IN SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO courier_app;
GRANT EXECUTE ON ALL ROUTINES IN SCHEMA public TO courier_app;
GRANT SELECT ON dsh_07_users_rz TO courier_app;
-- Контроль: courier_app не получает INSERT/UPDATE/DELETE на таблицы.
SQL
