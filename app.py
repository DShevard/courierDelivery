"""Учебная информационная система курьерской службы (РЗ, PostgreSQL).

DB-API (psycopg2): чтение через VIEW/функции, запись ТОЛЬКО через CALL.
ORM (SQLAlchemy): загрузка пользователей для авторизации.
"""
from __future__ import annotations

import os
import secrets
from contextlib import contextmanager
from datetime import date
from functools import wraps
from getpass import getpass
from hmac import compare_digest

import click
import psycopg2
from psycopg2.extras import RealDictCursor
from dotenv import load_dotenv
from flask import (
    Flask, abort, flash, g, redirect, render_template, request, session, url_for,
)
from sqlalchemy import BigInteger, Boolean, DateTime, String, Text, create_engine, select
from sqlalchemy.engine import URL
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, sessionmaker
from werkzeug.security import check_password_hash, generate_password_hash

load_dotenv()

app = Flask(__name__)
secret = os.getenv('FLASK_SECRET_KEY', '')
if not secret or secret == 'REPLACE_WITH_RANDOM_SECRET':
    raise RuntimeError('Укажите надёжный FLASK_SECRET_KEY в .env (создаётся scripts/init_env.py).')
app.config.update(
    SECRET_KEY=secret,
    SESSION_COOKIE_HTTPONLY=True,
    SESSION_COOKIE_SAMESITE='Lax',
    SESSION_COOKIE_SECURE=os.getenv('COOKIE_SECURE', '0') == '1',
    MAX_CONTENT_LENGTH=100_000,
)

DB = {
    'host': os.getenv('DB_HOST', '127.0.0.1'),
    'port': int(os.getenv('DB_PORT', '5432')),
    'dbname': os.getenv('DB_NAME', 'dsh_07_courier'),
    'user': os.getenv('DB_USER', 'postgres'),
    'password': os.getenv('DB_PASSWORD', ''),
    'sslmode': os.getenv('DB_SSLMODE', 'prefer'),
    'connect_timeout': 5,
}

engine = create_engine(
    URL.create(
        'postgresql+psycopg2',
        username=DB['user'], password=DB['password'],
        host=DB['host'], port=DB['port'], database=DB['dbname'],
        query={'sslmode': DB['sslmode']},
    ),
    pool_pre_ping=True,
)
OrmSession = sessionmaker(bind=engine)


class Base(DeclarativeBase):
    pass


class User(Base):
    """ORM-чтение существующей таблицы авторизации; схема создаётся SQL-скриптом."""
    __tablename__ = 'dsh_07_users_rz'
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True)
    username: Mapped[str] = mapped_column(String(50))
    password_hash: Mapped[str] = mapped_column(Text)
    role: Mapped[str] = mapped_column(String(20))
    active: Mapped[bool] = mapped_column(Boolean)
    created_at = mapped_column(DateTime(timezone=True))


STATUSES = ('Новый', 'В работе', 'В пути', 'Доставлен', 'Отменён')
COURIER_STATUSES = ('Свободен', 'На линии', 'Недоступен')


@contextmanager
def dbapi():
    """Каждый запрос — параметризованный; при ошибке автоматический rollback."""
    conn = psycopg2.connect(**DB)
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                yield cur
    finally:
        conn.close()


def fetch_all(sql: str, params: tuple = ()) -> list[dict]:
    with dbapi() as cur:
        cur.execute(sql, params)
        return [dict(row) for row in cur.fetchall()]


def fetch_one(sql: str, params: tuple = ()) -> dict | None:
    with dbapi() as cur:
        cur.execute(sql, params)
        result = cur.fetchone()
        return dict(result) if result is not None else None


def mutate(sql: str, params: tuple, success: str, redirect_to: str):
    """Только CALL, никогда прямых INSERT/UPDATE/DELETE из приложения."""
    if not sql.lstrip().startswith('CALL '):
        raise ValueError('Операции изменения должны вызывать хранимые процедуры.')
    try:
        with dbapi() as cur:
            cur.execute(sql, params)
        flash(success, 'success')
    except psycopg2.Error as exc:
        detail = getattr(getattr(exc, 'diag', None), 'message_primary', None)
        app.logger.warning('Ошибка операции с БД: %s', detail or type(exc).__name__)
        flash('Не удалось выполнить операцию: ' + (detail or 'ошибка базы данных'), 'error')
    return redirect(redirect_to)


def login_required(view):
    @wraps(view)
    def wrapped(*args, **kwargs):
        if g.user is None:
            return redirect(url_for('login'))
        return view(*args, **kwargs)
    return wrapped


def role_required(*roles):
    def decorator(view):
        @wraps(view)
        @login_required
        def wrapped(*args, **kwargs):
            if g.user['role'] not in roles:
                abort(403)
            return view(*args, **kwargs)
        return wrapped
    return decorator


@app.before_request
def load_user_and_csrf():
    if 'csrf' not in session:
        session['csrf'] = secrets.token_urlsafe(32)
    if request.method == 'POST':
        supplied = request.form.get('csrf', '')
        if not compare_digest(session['csrf'], supplied):
            abort(400, description='Недействительный CSRF-токен')
    g.user = None
    user_id = session.get('user_id')
    if user_id is not None:
        with OrmSession() as orm:
            user = orm.get(User, int(user_id))
            if user is not None and user.active:
                # Атрибуты считаны до закрытия ORM-сессии.
                g.user = {
                    'id': user.id, 'username': user.username, 'role': user.role,
                }
            else:
                session.pop('user_id', None)


@app.after_request
def security_headers(response):
    response.headers['X-Content-Type-Options'] = 'nosniff'
    response.headers['Referrer-Policy'] = 'strict-origin-when-cross-origin'
    response.headers['X-Frame-Options'] = 'DENY'
    response.headers['Cache-Control'] = 'no-store'
    return response


@app.context_processor
def inject_globals():
    return {'csrf_token': lambda: session['csrf'], 'statuses': STATUSES,
            'courier_statuses': COURIER_STATUSES}


@app.template_filter('money')
def money(value):
    return f'{value:,.2f}'.replace(',', ' ') if value is not None else '—'


@app.route('/login', methods=['GET', 'POST'])
def login():
    if g.user:
        return redirect(url_for('dashboard'))
    if request.method == 'POST':
        username = request.form.get('username', '').strip().lower()
        password = request.form.get('password', '')
        with OrmSession() as orm:
            user = orm.scalar(select(User).where(User.username == username))
            valid = (user is not None and user.active
                     and check_password_hash(user.password_hash, password))
            if valid:
                session.clear()
                session['user_id'] = user.id
                session['csrf'] = secrets.token_urlsafe(32)
                return redirect(url_for('dashboard'))
        flash('Неверный логин или пароль', 'error')
    return render_template('login.html', title='Вход')


@app.post('/logout')
@login_required
def logout():
    session.clear()
    return redirect(url_for('login'))


@app.get('/')
@login_required
def dashboard():
    count = fetch_one('SELECT dsh_07_total_orders_rz() AS total')['total']
    orders = fetch_all('''SELECT * FROM dsh_07_list_orders_rz()
                         ORDER BY order_date DESC NULLS LAST, order_number DESC LIMIT 6''')
    return render_template('dashboard.html', title='Главная', count=count, orders=orders)


@app.get('/orders')
@login_required
def orders():
    status = request.args.get('status', '')
    if status and status not in STATUSES:
        abort(400)
    view = (
        'dsh_07_admin_orders_rz'
        if g.user['role'] == 'admin'
        else 'dsh_07_manager_orders_rz'
    )
    rows = fetch_all(f'''SELECT * FROM {view}
                        WHERE (%s = '' OR order_status = %s)
                        ORDER BY order_date DESC NULLS LAST, order_number DESC''',
                     (status, status))
    couriers = fetch_all('SELECT * FROM dsh_07_manager_couriers_rz ORDER BY courier_surname')
    return render_template('orders.html', title='Заказы', rows=rows,
                           selected_status=status, couriers=couriers)


@app.route('/orders/new', methods=['GET', 'POST'])
@role_required('admin', 'manager')
def new_order():
    if request.method == 'POST':
        f = request.form
        return mutate(
            'CALL dsh_07_create_order_rz(%s, %s, %s, %s, %s, %s)',
            (f.get('number'), f.get('client'), f.get('order_date'),
             f.get('type'), f.get('cost'), f.get('courier') or None),
            'Заказ создан', url_for('orders'),
        )
    clients = fetch_all('SELECT * FROM dsh_07_manager_clients_rz ORDER BY client_surname')
    couriers = fetch_all('SELECT * FROM dsh_07_manager_couriers_rz ORDER BY courier_surname')
    return render_template('order_form.html', title='Новый заказ', clients=clients,
                           couriers=couriers, today=date.today().isoformat())


@app.post('/orders/<int:number>/status')
@role_required('admin', 'manager')
def set_order_status(number):
    status = request.form.get('status', '')
    if status not in STATUSES:
        abort(400)
    return mutate('CALL dsh_07_set_order_status_rz(%s, %s)', (number, status),
                  'Статус обновлён', url_for('orders'))


@app.post('/orders/<int:number>/courier')
@role_required('admin', 'manager')
def assign_courier(number):
    return mutate('CALL dsh_07_assign_courier_rz(%s, %s)',
                  (number, request.form.get('courier', '')),
                  'Курьер назначен', url_for('orders'))


@app.post('/orders/<int:number>/delete')
@role_required('admin')
def delete_order(number):
    return mutate('CALL dsh_07_remove_order_rz(%s)', (number,),
                  'Заказ удалён', url_for('orders'))


@app.get('/clients')
@login_required
def clients():
    rows = fetch_all('SELECT * FROM dsh_07_manager_clients_rz ORDER BY client_surname, client_name')
    return render_template('clients.html', title='Клиенты', rows=rows)


@app.route('/clients/new', methods=['GET', 'POST'])
@role_required('admin', 'manager')
def new_client():
    if request.method == 'POST':
        f = request.form
        return mutate('CALL dsh_07_create_client_rz(%s, %s, %s, %s, %s)',
                      (f.get('phone'), f.get('surname'), f.get('name'),
                       f.get('email'), f.get('address')),
                      'Клиент создан', url_for('clients'))
    return render_template('client_form.html', title='Новый клиент', client=None)


@app.route('/clients/<path:phone>/edit', methods=['GET', 'POST'])
@role_required('admin', 'manager')
def edit_client(phone):
    if request.method == 'POST':
        f = request.form
        return mutate('CALL dsh_07_update_client_rz(%s, %s, %s, %s, %s)',
                      (phone, f.get('surname'), f.get('name'), f.get('email'), f.get('address')),
                      'Клиент обновлён', url_for('clients'))
    client = fetch_one('SELECT * FROM dsh_07_manager_clients_rz WHERE client_phone = %s', (phone,))
    if client is None:
        abort(404)
    return render_template('client_form.html', title='Редактирование клиента', client=client)


@app.post('/clients/<path:phone>/delete')
@role_required('admin')
def delete_client(phone):
    return mutate('CALL dsh_07_delete_client_rz(%s)', (phone,),
                  'Клиент удалён', url_for('clients'))


@app.get('/packages')
@login_required
def packages():
    rows = fetch_all('SELECT * FROM dsh_07_manager_packages_rz ORDER BY order_number, package_no')
    return render_template('packages.html', title='Отправления', rows=rows)

@app.route('/packages/new', methods=['GET', 'POST'])
@role_required('admin', 'manager')
def new_package():
    if request.method == 'POST':
        f = request.form
        return mutate('CALL dsh_07_create_package_rz(%s, %s, %s, %s, %s, %s)',
                      (f.get('order'), f.get('type'), f.get('description'),
                       f.get('weight'), f.get('sender'), f.get('recipient')),
                      'Отправление добавлено', url_for('packages'))
    orders_list = fetch_all('SELECT order_number FROM dsh_07_list_orders_rz() ORDER BY order_number')
    return render_template('package_form.html', title='Новое отправление', package=None,
                           orders_list=orders_list)

@app.route('/packages/<int:number>/<int:package_no>/edit', methods=['GET', 'POST'])
@role_required('admin', 'manager')
def edit_package(number, package_no):
    if request.method == 'POST':
        f = request.form
        return mutate('CALL dsh_07_update_package_rz(%s, %s, %s, %s, %s, %s, %s)',
                      (number, package_no, f.get('type'), f.get('description'),
                       f.get('weight'), f.get('sender'), f.get('recipient')),
                      'Отправление обновлено', url_for('packages'))
    package = fetch_one('''SELECT * FROM dsh_07_manager_packages_rz
                           WHERE order_number = %s AND package_no = %s''', (number, package_no))
    if package is None:
        abort(404)
    return render_template('package_form.html', title='Редактирование отправления',
                           package=package, orders_list=[])


@app.post('/packages/<int:number>/<int:package_no>/delete')
@role_required('admin')
def delete_package(number, package_no):
    return mutate('CALL dsh_07_delete_package_rz(%s, %s)', (number, package_no),
                  'Отправление удалено', url_for('packages'))


@app.get('/couriers')
@login_required
def couriers():
    rows = fetch_all('SELECT * FROM dsh_07_manager_couriers_rz ORDER BY courier_surname, courier_name')
    return render_template('couriers.html', title='Курьеры', rows=rows)

@app.route('/couriers/new', methods=['GET', 'POST'])
@role_required('admin')
def new_courier():
    if request.method == 'POST':
        f = request.form
        return mutate(
            'CALL dsh_07_create_courier_rz(%s, %s, %s, %s, %s)',
            (f.get('phone'), f.get('surname'), f.get('name'),
             f.get('transport'), 'Недоступен'),
            'Курьер создан', url_for('couriers')
        )
    return render_template('courier_form.html',
                           title='Новый курьер', courier=None)

@app.route('/couriers/<path:phone>/edit', methods=['GET', 'POST'])
@role_required('admin')
def edit_courier(phone):
    if request.method == 'POST':
        f = request.form
        return mutate('CALL dsh_07_update_courier_rz(%s, %s, %s, %s, %s)',
                      (phone, f.get('surname'), f.get('name'),
                       f.get('transport'), f.get('status')),
                      'Курьер обновлён', url_for('couriers'))
    courier = fetch_one('SELECT * FROM dsh_07_manager_couriers_rz WHERE courier_phone = %s', (phone,))
    if courier is None:
        abort(404)
    return render_template('courier_form.html', title='Редактирование курьера', courier=courier)


@app.post('/couriers/<path:phone>/delete')
@role_required('admin')
def delete_courier(phone):
    return mutate('CALL dsh_07_delete_courier_rz(%s)', (phone,),
                  'Курьер удалён', url_for('couriers'))


@app.route('/users', methods=['GET', 'POST'])
@role_required('admin')
def users():
    if request.method == 'POST':
        username = request.form.get('username', '').strip().lower()
        password = request.form.get('password', '')
        role = request.form.get('role', '')
        if len(password) < 10 or len(username) < 3 or role not in ('admin', 'manager'):
            flash('Логин от 3 символов, пароль от 10, корректная роль', 'error')
        else:
            return mutate('CALL dsh_07_create_user_rz(%s, %s, %s)',
                          (username, generate_password_hash(password), role),
                          'Пользователь создан', url_for('users'))
    rows = fetch_all('SELECT * FROM dsh_07_admin_users_rz ORDER BY id')
    return render_template('users.html', title='Пользователи', rows=rows)


@app.post('/users/<int:user_id>/active')
@role_required('admin')
def set_user_active(user_id):
    if user_id == g.user['id']:
        flash('Нельзя отключить собственную учётную запись', 'error')
        return redirect(url_for('users'))
    new_state = request.form.get('active') == '1'
    return mutate('CALL dsh_07_set_user_active_rz(%s, %s)', (user_id, new_state),
                  'Статус учётной записи обновлён', url_for('users'))

@app.post('/users/<int:user_id>/delete')
@role_required('admin')
def delete_user(user_id):
    return mutate(
        'CALL dsh_07_delete_user_rz(%s, %s)',
        (user_id, g.user['id']),
        'Пользователь удалён',
        url_for('users')
    )

@app.get('/stats')
@role_required('admin')
def stats():
    totals = fetch_one('SELECT * FROM dsh_07_admin_dashboard_rz')
    top = fetch_all('SELECT * FROM dsh_07_top10_orders_rz() ORDER BY delivery_cost DESC')
    optional_py = fetch_one('''SELECT to_regprocedure('dsh_07_phone_digits_plperl_rz(text)')
                             IS NOT NULL AS installed''')['installed']
    py_demo = None
    if optional_py:
        py_demo = fetch_one('SELECT dsh_07_phone_digits_plperl_rz(%s) AS normalized',
                            ('+7 (999) 123-45-67',))['normalized']
    return render_template('stats.html', title='Статистика', totals=totals,
                           top=top, optional_py=optional_py, py_demo=py_demo)


@app.cli.command('init-admin')
@click.option('--username', default='admin', help='Логин первого администратора')
def init_admin(username: str):
    """Создаёт первого администратора через хранимую процедуру."""
    p1 = getpass('Пароль администратора (>= 10 символов): ')
    p2 = getpass('Повтор пароля: ')
    if p1 != p2 or len(p1) < 10:
        raise click.ClickException('Пароли не совпадают или слишком короткие')
    with dbapi() as cur:
        cur.execute('CALL dsh_07_create_user_rz(%s, %s, %s)',
                    (username.strip().lower(), generate_password_hash(p1), 'admin'))
    click.echo('Администратор создан. Запустите веб-приложение.')


if __name__ == '__main__':
    app.run(debug=False)
