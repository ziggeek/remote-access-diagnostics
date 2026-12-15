# -*- coding: utf-8 -*-
"""Windows: check only the opening of a specific signed-distribution EXE.
SHA-256 source: https://www.python.org/downloads/release/python-31411/
No install arguments, no runas, no change to Windows settings.
"""
import ctypes
import hashlib
import os
from pathlib import Path

NAME = 'python-3.14.11-amd64.exe'
SHA256 = '6151191bc5710e215e92edd214056313415330105e563c8028b78054539dabae'


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def valid(path):
    return path.name.lower() == NAME and not path.is_symlink() and digest(path) == SHA256


def classify(answer):
    return {'1': 'window-opened-and-closed-by-user',
            '2': 'cancelled-or-blocked', '3': 'no-window'}.get(answer.strip(), 'unconfirmed')


def main():
    if os.name != 'nt':
        return 'windows-required'
    if ctypes.windll.shell32.IsUserAnAdmin():
        return 'use-normal-terminal'
    path = Path(__file__).resolve().parent / NAME
    if not path.is_file():
        print('Положи рядом со скриптом файл:', NAME)
        print('https://www.python.org/ftp/python/3.14.11/' + NAME)
        return 'missing-file'
    print('Только проверка открытия. Установку не начинай.')
    print('При запросе прав администратора или блокировке выбери Отмена.')
    print('В первом окне установщика нажми Cancel или X и подтверди отмену.')
    if input('Нажми Enter для проверки и открытия, другой ввод — выход: ').strip():
        return 'skipped'
    try:
        if not valid(path):
            return 'file-rejected'
        os.startfile(str(path), 'open')
    except OSError as e:
        return 'windows-error-{}'.format(getattr(e, 'winerror', None))
    print('1 — окно открылось, закрыл без установки')
    print('2 — запрос администратора или блокировка, отменил')
    print('3 — окно не появилось')
    return classify(input('Что произошло? '))


if __name__ == '__main__':
    try:
        print('result:', main())
    except (KeyboardInterrupt, EOFError):
        print('result: unconfirmed')
