-- Запуск через psql от владельца БД после 00_schema, 01_setup и 02_plperl.
\set ON_ERROR_STOP on
BEGIN;

-- При первом запуске создаём техническую роль и задаём пароль из .env
-- вручную по запросу psql. Существующий пароль не изменяем.
SELECT EXISTS (
    SELECT 1 FROM pg_roles WHERE rolname = 'courier_app'
) AS role_exists \gset

\if :role_exists
\else
    CREATE ROLE courier_app LOGIN;
    \password courier_app
\endif

-- Приложение может вызывать функции и процедуры.
REVOKE ALL ON ALL ROUTINES IN SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO courier_app;
GRANT EXECUTE ON ALL ROUTINES IN SCHEMA public TO courier_app;

-- ORM читает таблицу авторизации.
GRANT SELECT ON dsh_07_users_rz TO courier_app;

-- DB-API читает представления.
GRANT SELECT ON
    dsh_07_admin_dashboard_rz,
    dsh_07_admin_users_rz,
    dsh_07_manager_clients_rz,
    dsh_07_manager_couriers_rz,
    dsh_07_manager_orders_rz,
    dsh_07_manager_packages_rz
TO courier_app;

-- Запрещаем прямые изменения рабочих таблиц технической ролью.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON
    dsh_07_clients_rz,
    dsh_07_orders_rz,
    dsh_07_packages_rz,
    dsh_07_couriers_rz,
    dsh_07_users_rz
FROM courier_app;

COMMIT;
