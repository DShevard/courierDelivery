#!/usr/bin/env python3
"""Создать локальную конфигурацию с криптографически стойкими случайными секретами."""
from pathlib import Path
import secrets
p = Path(__file__).resolve().parents[1] / '.env'
if p.exists():
    raise SystemExit('.env уже существует; настройки сохранены, ничего не перезаписано.')
p.write_text(
    'POSTGRES_PASSWORD=' + secrets.token_urlsafe(32) + '\n' +
    'DB_PASSWORD=' + secrets.token_urlsafe(32) + '\n' +
    'FLASK_SECRET_KEY=' + secrets.token_hex(32) + '\n',
    encoding='utf-8',
)
p.chmod(0o600)
print('Создан .env (секреты не публикуйте в Git).')
