BEGIN;

CREATE TABLE dsh_07_clients_rz (
    client_phone VARCHAR(20) PRIMARY KEY,
    client_surname VARCHAR(50) NOT NULL,
    client_name VARCHAR(50) NOT NULL,
    client_email VARCHAR(100),
    client_address VARCHAR(150) NOT NULL
);

CREATE TABLE dsh_07_couriers_rz (
    courier_phone VARCHAR(20) PRIMARY KEY,
    courier_surname VARCHAR(50) NOT NULL,
    courier_name VARCHAR(50) NOT NULL,
    courier_transport VARCHAR(30) NOT NULL,
    courier_status VARCHAR(30) NOT NULL DEFAULT 'Недоступен'
      CHECK(courier_status IN ('Свободен', 'На линии', 'Недоступен'))
);

CREATE TABLE dsh_07_orders_rz (
    order_number INTEGER PRIMARY KEY CHECK(order_number > 0),
    client_phone VARCHAR(20) NOT NULL REFERENCES dsh_07_clients_rz(client_phone)
       ON UPDATE CASCADE ON DELETE RESTRICT,
    courier_phone VARCHAR(20) REFERENCES dsh_07_couriers_rz(courier_phone)
       ON UPDATE CASCADE ON DELETE SET NULL,
    order_date DATE NOT NULL,
    delivery_type VARCHAR(30) NOT NULL,
    delivery_cost NUMERIC(10,2) NOT NULL CHECK(delivery_cost >= 0),
    order_status VARCHAR(30) NOT NULL DEFAULT 'Новый'
      CHECK(order_status IN ('Новый', 'В работе', 'В пути', 'Доставлен', 'Отменён'))
);

CREATE TABLE dsh_07_packages_rz (
    order_number INTEGER NOT NULL REFERENCES dsh_07_orders_rz(order_number)
       ON UPDATE CASCADE ON DELETE CASCADE,
    package_no INTEGER NOT NULL CHECK(package_no > 0),
    package_type VARCHAR(30) NOT NULL,
    package_description VARCHAR(100),
    package_weight NUMERIC(6,2) NOT NULL CHECK(package_weight > 0),
    sender_address VARCHAR(150) NOT NULL,
    recipient_address VARCHAR(150) NOT NULL,
    PRIMARY KEY (order_number, package_no)
);

CREATE TABLE dsh_07_users_rz (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username VARCHAR(50) NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    role VARCHAR(20) NOT NULL CHECK (role IN ('admin', 'manager')),
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Учебные данные из бизнес-процесса ЛР1. Вход в приложение создаётся отдельно.
INSERT INTO dsh_07_clients_rz(client_phone, client_surname, client_name, client_email, client_address) VALUES
('+79991234567','Иванов','Алексей','ivanov@mail.ru','Москва, ул. Лесная, 10'),
('+79993456789','Смирнова','Анна','smirnova@mail.ru','Москва, ул. Садовая, 15'),
('+79995678901','Кузнецов','Павел','kuznetsov@mail.ru','Москва, ул. Полевая, 8'),
('+79996789012','Орлова','Елена','orlova@mail.ru','Москва, ул. Озёрная, 22'),
('+79998901234','Волков','Михаил','volkov@mail.ru','Москва, ул. Центральная, 5');

INSERT INTO dsh_07_couriers_rz(courier_phone, courier_surname, courier_name, courier_transport, courier_status) VALUES
('+79992345678','Петров','Дмитрий','Автомобиль','На линии'),
('+79994567890','Сидоров','Иван','Мотоцикл','На линии'),
('+79997890123','Иванов','Максим','Велосипед','Свободен');

INSERT INTO dsh_07_orders_rz(order_number,client_phone,courier_phone,order_date,delivery_type,delivery_cost,order_status) VALUES
(1001,'+79991234567','+79992345678','2026-09-01','Экспресс',850.00,'В работе'),
(1002,'+79993456789','+79994567890','2026-09-01','Стандарт',500.00,'В пути'),
(1003,'+79995678901','+79992345678','2026-09-02','Экспресс',950.00,'В работе'),
(1004,'+79996789012','+79997890123','2026-09-02','Стандарт',450.00,'Доставлен'),
(1006,'+79991234567',NULL,'2026-09-04','Стандарт',620.00,'Новый');

INSERT INTO dsh_07_packages_rz(order_number,package_no,package_type,package_description,package_weight,sender_address,recipient_address) VALUES
(1001,1,'Конверт','Документы',0.30,'Москва, ул. Лесная, 10','Москва, ул. Тверская, 25'),
(1001,2,'Коробка','Книги',1.20,'Москва, ул. Лесная, 10','Москва, ул. Тверская, 25'),
(1002,1,'Коробка','Одежда',2.50,'Москва, ул. Садовая, 15','Москва, ул. Новая, 40'),
(1003,1,'Посылка','Электроника',1.80,'Москва, ул. Полевая, 8','Москва, ул. Центральная, 17'),
(1004,1,'Конверт','Договор',0.20,'Москва, ул. Озёрная, 22','Москва, ул. Профсоюзная, 30');
COMMIT;
