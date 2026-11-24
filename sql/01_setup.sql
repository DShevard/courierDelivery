-- Объекты прикладной логики. Выполняется после 00_schema.sql.
-- Вся бизнес-логика проектируется заново для расчётного задания; старые лабораторные не нужны.
BEGIN;

-- Индексы: внешний ключ сам по себе не создаёт индекс на дочернем поле.
CREATE INDEX IF NOT EXISTS idx_dsh_07_orders_client_rz
  ON dsh_07_orders_rz(client_phone);
CREATE INDEX IF NOT EXISTS idx_dsh_07_orders_courier_rz
  ON dsh_07_orders_rz(courier_phone);
CREATE INDEX IF NOT EXISTS idx_dsh_07_orders_status_date_rz
  ON dsh_07_orders_rz(order_status, order_date DESC);

-- Триггеры. На каждую рабочую таблицу есть хотя бы один.
-- Проверяем новые и изменённые строки во всех пяти таблицах.
CREATE OR REPLACE FUNCTION dsh_07_check_client_rz()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.client_phone IS NULL OR NEW.client_phone !~ '^\+?[0-9]{10,15}$' THEN
    RAISE EXCEPTION 'Телефон клиента: 10–15 цифр, необязательный плюс';
  END IF;
  IF NULLIF(BTRIM(NEW.client_name), '') IS NULL
     OR NULLIF(BTRIM(NEW.client_surname), '') IS NULL THEN
    RAISE EXCEPTION 'Имя и фамилия клиента обязательны';
  END IF;
  IF NULLIF(BTRIM(NEW.client_email), '') IS NOT NULL
     AND POSITION('@' IN NEW.client_email) = 0 THEN
    RAISE EXCEPTION 'Некорректный email';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS dsh_07_check_client_rz_tr ON dsh_07_clients_rz;
CREATE TRIGGER dsh_07_check_client_rz_tr
BEFORE INSERT OR UPDATE ON dsh_07_clients_rz
FOR EACH ROW EXECUTE FUNCTION dsh_07_check_client_rz();

CREATE OR REPLACE FUNCTION dsh_07_check_order_rz()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.delivery_cost IS NULL OR NEW.delivery_cost < 0 THEN
    RAISE EXCEPTION 'Стоимость доставки не может быть отрицательной';
  END IF;
  IF NEW.client_phone IS NULL OR NEW.order_date IS NULL THEN
    RAISE EXCEPTION 'Клиент и дата заказа обязательны';
  END IF;
  IF NEW.order_status IS NULL OR NEW.order_status NOT IN
     ('Новый', 'В работе', 'В пути', 'Доставлен', 'Отменён') THEN
    RAISE EXCEPTION 'Недопустимый статус заказа';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS dsh_07_check_order_rz_tr ON dsh_07_orders_rz;
CREATE TRIGGER dsh_07_check_order_rz_tr
BEFORE INSERT OR UPDATE ON dsh_07_orders_rz
FOR EACH ROW EXECUTE FUNCTION dsh_07_check_order_rz();

-- Проверяем вес и адреса отправления при INSERT и UPDATE.
CREATE OR REPLACE FUNCTION dsh_07_check_package_rz()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.package_weight IS NULL OR NEW.package_weight <= 0 THEN
    RAISE EXCEPTION 'Вес отправления должен быть больше нуля';
  END IF;
  IF NULLIF(BTRIM(NEW.sender_address), '') IS NULL OR
     NULLIF(BTRIM(NEW.recipient_address), '') IS NULL THEN
    RAISE EXCEPTION 'Адреса отправителя и получателя обязательны';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS dsh_07_check_package_rz_tr ON dsh_07_packages_rz;
CREATE TRIGGER dsh_07_check_package_rz_tr
BEFORE INSERT OR UPDATE ON dsh_07_packages_rz
FOR EACH ROW EXECUTE FUNCTION dsh_07_check_package_rz();

CREATE OR REPLACE FUNCTION dsh_07_check_courier_rz()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.courier_phone IS NULL OR NEW.courier_phone !~ '^\+?[0-9]{10,15}$' THEN
    RAISE EXCEPTION 'Некорректный номер телефона курьера';
  END IF;

  IF NULLIF(BTRIM(NEW.courier_name), '') IS NULL OR
     NULLIF(BTRIM(NEW.courier_surname), '') IS NULL THEN
    RAISE EXCEPTION 'Имя и фамилия курьера обязательны';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.courier_status := 'Недоступен';
  END IF;

  IF NEW.courier_status IS NULL OR
     NEW.courier_status NOT IN ('Свободен', 'На линии', 'Недоступен') THEN
    RAISE EXCEPTION 'Недопустимый статус курьера';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF EXISTS (
      SELECT 1 FROM dsh_07_orders_rz
      WHERE courier_phone = NEW.courier_phone
        AND order_status IN ('Новый', 'В работе', 'В пути')
    ) THEN
      IF NEW.courier_status <> 'На линии' THEN
        RAISE EXCEPTION 'У курьера есть активные заказы';
      END IF;
    ELSIF NEW.courier_status = 'На линии' THEN
      RAISE EXCEPTION 'У курьера нет активных заказов';
    END IF;
  END IF;

  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS dsh_07_check_courier_rz_tr ON dsh_07_couriers_rz;
CREATE TRIGGER dsh_07_check_courier_rz_tr
BEFORE INSERT OR UPDATE ON dsh_07_couriers_rz
FOR EACH ROW EXECUTE FUNCTION dsh_07_check_courier_rz();

CREATE OR REPLACE FUNCTION dsh_07_check_user_rz()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  NEW.username := LOWER(BTRIM(NEW.username));
  IF LENGTH(NEW.username) < 3 THEN
    RAISE EXCEPTION 'Логин должен содержать минимум 3 символа';
  END IF;
  IF LENGTH(NEW.password_hash) < 20 THEN
    RAISE EXCEPTION 'Требуется хеш пароля, а не открытый пароль';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS dsh_07_check_user_rz_tr ON dsh_07_users_rz;
CREATE TRIGGER dsh_07_check_user_rz_tr
BEFORE INSERT OR UPDATE ON dsh_07_users_rz
FOR EACH ROW EXECUTE FUNCTION dsh_07_check_user_rz();

-- Представления разграничены по назначению; доступ к ним проверяет веб-сервер.
CREATE OR REPLACE VIEW dsh_07_manager_orders_rz AS
SELECT o.order_number, o.order_date, o.delivery_type,
       o.delivery_cost, o.order_status, o.client_phone,
       c.client_surname, c.client_name,
       o.courier_phone, r.courier_surname, r.courier_name,
       COUNT(p.package_no)::INTEGER AS package_count
FROM dsh_07_orders_rz o
JOIN dsh_07_clients_rz c ON c.client_phone = o.client_phone
LEFT JOIN dsh_07_couriers_rz r ON r.courier_phone = o.courier_phone
LEFT JOIN dsh_07_packages_rz p ON p.order_number = o.order_number
GROUP BY o.order_number, o.order_date, o.delivery_type, o.delivery_cost,
         o.order_status, o.client_phone, c.client_surname, c.client_name,
         o.courier_phone, r.courier_surname, r.courier_name;

CREATE OR REPLACE VIEW dsh_07_admin_orders_rz AS
SELECT o.*, c.client_surname, c.client_name,
       r.courier_surname, r.courier_name
FROM dsh_07_orders_rz o
JOIN dsh_07_clients_rz c ON c.client_phone = o.client_phone
LEFT JOIN dsh_07_couriers_rz r ON r.courier_phone = o.courier_phone;

CREATE OR REPLACE VIEW dsh_07_manager_clients_rz AS
SELECT c.client_phone, c.client_surname, c.client_name,
       c.client_email, c.client_address,
       COUNT(o.order_number)::INTEGER AS order_count
FROM dsh_07_clients_rz c
LEFT JOIN dsh_07_orders_rz o ON o.client_phone = c.client_phone
GROUP BY c.client_phone, c.client_surname, c.client_name,
         c.client_email, c.client_address;

CREATE OR REPLACE VIEW dsh_07_manager_packages_rz AS
SELECT p.*, o.order_status, c.client_surname, c.client_name
FROM dsh_07_packages_rz p
JOIN dsh_07_orders_rz o ON o.order_number = p.order_number
JOIN dsh_07_clients_rz c ON c.client_phone = o.client_phone;

CREATE OR REPLACE VIEW dsh_07_manager_couriers_rz AS
SELECT courier_phone, courier_surname, courier_name,
       courier_transport, courier_status
FROM dsh_07_couriers_rz;

CREATE OR REPLACE VIEW dsh_07_admin_users_rz AS
SELECT id, username, role, active, created_at FROM dsh_07_users_rz;

CREATE OR REPLACE VIEW dsh_07_admin_dashboard_rz AS
SELECT COUNT(*)::BIGINT AS orders_total,
       COUNT(*) FILTER (WHERE order_status = 'Доставлен')::BIGINT AS orders_delivered,
       COALESCE(SUM(delivery_cost), 0)::NUMERIC AS cost_total
FROM dsh_07_orders_rz;

-- Скалярная функция (одно значение).
CREATE OR REPLACE FUNCTION dsh_07_total_orders_rz()
RETURNS BIGINT LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT COUNT(*) FROM dsh_07_orders_rz;
$$;

-- Табличная функция (набор строк с явно определёнными колонками).
CREATE OR REPLACE FUNCTION dsh_07_orders_by_status_rz(p_status VARCHAR DEFAULT NULL)
RETURNS TABLE (
  order_number INTEGER, delivery_cost NUMERIC, order_status VARCHAR
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT o.order_number, o.delivery_cost, o.order_status
  FROM dsh_07_orders_rz o
  WHERE p_status IS NULL OR o.order_status = p_status
  ORDER BY o.order_date DESC, o.order_number DESC;
$$;

-- Табличная функция: 10 самых дорогих заказов.
CREATE OR REPLACE FUNCTION dsh_07_top10_orders_rz()
RETURNS TABLE(order_number INTEGER, delivery_cost NUMERIC, order_status VARCHAR)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT o.order_number, o.delivery_cost, o.order_status
  FROM dsh_07_orders_rz AS o
  ORDER BY o.delivery_cost DESC, o.order_number DESC
  LIMIT 10;
$$;

-- Чтение через хранимые функции, которые используют ролевые VIEW.
-- Приложение не составляет прямые SELECT к бизнес-таблицам.
CREATE OR REPLACE FUNCTION dsh_07_list_orders_rz()
RETURNS SETOF dsh_07_manager_orders_rz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT * FROM dsh_07_manager_orders_rz;
$$;
CREATE OR REPLACE FUNCTION dsh_07_list_clients_rz()
RETURNS SETOF dsh_07_manager_clients_rz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT * FROM dsh_07_manager_clients_rz;
$$;
CREATE OR REPLACE FUNCTION dsh_07_list_packages_rz()
RETURNS SETOF dsh_07_manager_packages_rz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT * FROM dsh_07_manager_packages_rz;
$$;
CREATE OR REPLACE FUNCTION dsh_07_list_couriers_rz()
RETURNS SETOF dsh_07_manager_couriers_rz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT * FROM dsh_07_manager_couriers_rz;
$$;
CREATE OR REPLACE FUNCTION dsh_07_list_users_rz()
RETURNS SETOF dsh_07_admin_users_rz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT * FROM dsh_07_admin_users_rz;
$$;
CREATE OR REPLACE FUNCTION dsh_07_dashboard_rz()
RETURNS SETOF dsh_07_admin_dashboard_rz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT * FROM dsh_07_admin_dashboard_rz;
$$;

-- CRUD. Все изменения из веб-приложения проходят через процедуры.
CREATE OR REPLACE PROCEDURE dsh_07_create_client_rz(
  p_phone VARCHAR, p_surname VARCHAR, p_name VARCHAR,
  p_email VARCHAR, p_address VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO dsh_07_clients_rz
    (client_phone, client_surname, client_name, client_email, client_address)
  VALUES (p_phone, p_surname, p_name, p_email, p_address);
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_update_client_rz(
  p_phone VARCHAR, p_surname VARCHAR, p_name VARCHAR,
  p_email VARCHAR, p_address VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE dsh_07_clients_rz SET
    client_surname = p_surname, client_name = p_name,
    client_email = p_email, client_address = p_address
  WHERE client_phone = p_phone;
  IF NOT FOUND THEN RAISE EXCEPTION 'Клиент не найден'; END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_delete_client_rz(p_phone VARCHAR)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  -- Защита от каскадного удаления заказов вместе с клиентом.
  IF EXISTS (SELECT 1 FROM dsh_07_orders_rz WHERE client_phone = p_phone) THEN
    RAISE EXCEPTION 'Нельзя удалить клиента с заказами';
  END IF;
  DELETE FROM dsh_07_clients_rz WHERE client_phone = p_phone;
  IF NOT FOUND THEN RAISE EXCEPTION 'Клиент не найден'; END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_create_order_rz(
  p_number INTEGER, p_client VARCHAR, p_date DATE,
  p_type VARCHAR, p_cost NUMERIC, p_courier VARCHAR DEFAULT NULL
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO dsh_07_orders_rz(order_number, client_phone, order_date, delivery_type, delivery_cost, order_status)
  VALUES (p_number, p_client, p_date, p_type, p_cost, 'Новый');
  IF p_courier IS NOT NULL AND p_courier <> '' THEN
    UPDATE dsh_07_orders_rz SET courier_phone = p_courier
    WHERE order_number = p_number;
  END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_set_order_status_rz(
  p_number INTEGER, p_status VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM dsh_07_orders_rz WHERE order_number = p_number) THEN
    RAISE EXCEPTION 'Заказ не найден';
  END IF;
  UPDATE dsh_07_orders_rz SET order_status = p_status WHERE order_number = p_number;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_assign_courier_rz(
  p_number INTEGER, p_phone VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE dsh_07_orders_rz
  SET courier_phone = NULLIF(p_phone, '')
  WHERE order_number = p_number;
  IF NOT FOUND THEN RAISE EXCEPTION 'Заказ не найден'; END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_remove_order_rz(p_number INTEGER)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM dsh_07_orders_rz WHERE order_number = p_number) THEN
    RAISE EXCEPTION 'Заказ не найден';
  END IF;
  DELETE FROM dsh_07_orders_rz WHERE order_number = p_number;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_create_package_rz(
  p_order INTEGER, p_type VARCHAR, p_description VARCHAR,
  p_weight NUMERIC, p_sender VARCHAR, p_recipient VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_no INTEGER;
BEGIN
  PERFORM 1
  FROM dsh_07_orders_rz
  WHERE order_number = p_order
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Заказ не найден';
  END IF;

  SELECT COALESCE(MAX(package_no), 0) + 1
  INTO v_no
  FROM dsh_07_packages_rz
  WHERE order_number = p_order;

  INSERT INTO dsh_07_packages_rz
    (order_number, package_no, package_type, package_description,
     package_weight, sender_address, recipient_address)
  VALUES (p_order, v_no, p_type, p_description,
          p_weight, p_sender, p_recipient);
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_update_package_rz(
  p_order INTEGER, p_no INTEGER, p_type VARCHAR, p_description VARCHAR,
  p_weight NUMERIC, p_sender VARCHAR, p_recipient VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE dsh_07_packages_rz SET
    package_type = p_type, package_description = p_description,
    package_weight = p_weight, sender_address = p_sender,
    recipient_address = p_recipient
  WHERE order_number = p_order AND package_no = p_no;
  IF NOT FOUND THEN RAISE EXCEPTION 'Отправление не найдено'; END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_delete_package_rz(
  p_order INTEGER, p_no INTEGER
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  DELETE FROM dsh_07_packages_rz
  WHERE order_number = p_order AND package_no = p_no;
  IF NOT FOUND THEN RAISE EXCEPTION 'Отправление не найдено'; END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_create_courier_rz(
  p_phone VARCHAR, p_surname VARCHAR, p_name VARCHAR,
  p_transport VARCHAR, p_status VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO dsh_07_couriers_rz
    (courier_phone, courier_surname, courier_name, courier_transport, courier_status)
  VALUES (p_phone, p_surname, p_name, p_transport, p_status);
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_update_courier_rz(
  p_phone VARCHAR, p_surname VARCHAR, p_name VARCHAR,
  p_transport VARCHAR, p_status VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE dsh_07_couriers_rz SET
    courier_surname = p_surname, courier_name = p_name,
    courier_transport = p_transport, courier_status = p_status
  WHERE courier_phone = p_phone;
  IF NOT FOUND THEN RAISE EXCEPTION 'Курьер не найден'; END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_delete_courier_rz(p_phone VARCHAR)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM dsh_07_orders_rz WHERE courier_phone = p_phone) THEN
    RAISE EXCEPTION 'Нельзя удалить назначенного на заказы курьера';
  END IF;
  DELETE FROM dsh_07_couriers_rz WHERE courier_phone = p_phone;
  IF NOT FOUND THEN RAISE EXCEPTION 'Курьер не найден'; END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_create_user_rz(
  p_username VARCHAR, p_hash TEXT, p_role VARCHAR
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO dsh_07_users_rz(username, password_hash, role)
  VALUES (p_username, p_hash, p_role);
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_set_user_active_rz(
  p_user_id BIGINT, p_active BOOLEAN
) LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE dsh_07_users_rz SET active = p_active WHERE id = p_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Пользователь не найден'; END IF;
END $$;

CREATE OR REPLACE PROCEDURE dsh_07_delete_user_rz(
  p_user_id BIGINT, p_admin_id BIGINT
)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM dsh_07_users_rz
    WHERE id = p_admin_id
      AND role = 'admin'
      AND active = TRUE
  ) THEN
    RAISE EXCEPTION 'Недостаточно прав';
  END IF;

  IF p_user_id = p_admin_id THEN
    RAISE EXCEPTION 'Нельзя удалить собственную учётную запись';
  END IF;

  DELETE FROM dsh_07_users_rz
  WHERE id = p_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Пользователь не найден';
  END IF;
END $$;

REVOKE ALL ON PROCEDURE
  dsh_07_delete_user_rz(BIGINT, BIGINT) FROM PUBLIC;

CREATE OR REPLACE FUNCTION dsh_07_sync_courier_status_rz()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp AS $$
DECLARE
  v_old VARCHAR;
  v_new VARCHAR;
  v_active BOOLEAN := FALSE;
BEGIN
  IF TG_OP <> 'INSERT' THEN
    v_old := OLD.courier_phone;
  END IF;

  IF TG_OP <> 'DELETE' THEN
    v_new := NEW.courier_phone;
    v_active := NEW.order_status IN ('Новый', 'В работе', 'В пути');
  END IF;

  PERFORM 1
  FROM dsh_07_couriers_rz
  WHERE courier_phone IN (v_old, v_new)
  ORDER BY courier_phone
  FOR NO KEY UPDATE;

  IF v_new IS NOT NULL
    AND (v_new IS DISTINCT FROM v_old OR v_active)
    AND EXISTS (
      SELECT 1 FROM dsh_07_couriers_rz
      WHERE courier_phone = v_new
        AND courier_status = 'Недоступен'
    )
  THEN
    RAISE EXCEPTION 'Курьер недоступен';
  END IF;

  UPDATE dsh_07_couriers_rz AS c
  SET courier_status =
    CASE
      WHEN EXISTS (
        SELECT 1 FROM dsh_07_orders_rz AS o
        WHERE o.courier_phone = c.courier_phone
          AND o.order_status IN ('Новый', 'В работе', 'В пути')
      ) THEN 'На линии'
      WHEN c.courier_status = 'На линии' THEN 'Свободен'
      ELSE c.courier_status
    END
  WHERE c.courier_phone IN (v_old, v_new);

  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS dsh_07_sync_courier_status_rz_tr
ON dsh_07_orders_rz;

CREATE TRIGGER dsh_07_sync_courier_status_rz_tr
AFTER INSERT OR UPDATE OR DELETE ON dsh_07_orders_rz
FOR EACH ROW
EXECUTE FUNCTION dsh_07_sync_courier_status_rz();


ALTER TABLE dsh_07_couriers_rz
ALTER COLUMN courier_status SET DEFAULT 'Недоступен';


UPDATE dsh_07_couriers_rz AS c
SET courier_status =
  CASE
    WHEN EXISTS (
      SELECT 1 FROM dsh_07_orders_rz AS o
      WHERE o.courier_phone = c.courier_phone
        AND o.order_status IN ('Новый', 'В работе', 'В пути')
    ) THEN 'На линии'
    WHEN c.courier_status = 'На линии' THEN 'Свободен'
    ELSE c.courier_status
  END;
COMMIT;
