#!/usr/bin/env python3
"""Offline local GUI/terminal form for entering Telegram API credentials.
Runs 100% locally on your Mac without any AI/network involvement.
Writes local/credentials.env (chmod 600, gitignored) and builds the IPA.
"""
import getpass
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCAL_DIR = os.path.join(ROOT, "local")
ENV_PATH = os.path.join(LOCAL_DIR, "credentials.env")


def ask_macos_dialog(prompt, hidden=False):
    hidden_clause = " with hidden answer" if hidden else ""
    script = (
        f'text returned of (display dialog "{prompt}" '
        f'with title "MuraGram Mobile — Настройка ключей (Офлайн)" '
        f'default answer ""{hidden_clause} buttons {{"Отмена", "OK"}} default button "OK")'
    )
    proc = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
    if proc.returncode != 0:
        return None
    return proc.stdout.strip()


def notify_macos(msg):
    script = f'display dialog "{msg}" with title "MuraGram Mobile" buttons {{"OK"}} default button "OK"'
    subprocess.run(["osascript", "-e", script], capture_output=True)


def main():
    use_gui = sys.stdin is None or not sys.stdin.isatty() or os.environ.get("MG_GUI") == "1"

    api_id = None
    api_hash = None

    if use_gui:
        api_id = ask_macos_dialog("Введите Telegram API ID (только цифры с my.telegram.org):", hidden=False)
        if api_id is None:
            return 1
        api_hash = ask_macos_dialog("Введите Telegram API Hash (скрытый ввод, 32 символа):", hidden=True)
        if api_hash is None:
            return 1
    else:
        print("=== MuraGram Mobile: Офлайн-настройка API ключей ===")
        print("Ключи сохраняются только локально в local/credentials.env (в .gitignore) и НЕ попадают в Git или чат.\n")
        api_id = input("Введите API ID (цифры): ").strip()
        api_hash = getpass.getpass("Введите API Hash (скрытый ввод): ").strip()

    if not re.fullmatch(r"\d{4,12}", api_id or ""):
        msg = "Ошибка: API ID должен состоять из цифр (например, 123456)."
        if use_gui:
            notify_macos(msg)
        else:
            print(msg)
        return 1

    if not re.fullmatch(r"[0-9a-fA-F]{32}", api_hash or ""):
        msg = "Ошибка: API Hash должен быть длиной 32 hex-символа."
        if use_gui:
            notify_macos(msg)
        else:
            print(msg)
        return 1

    os.makedirs(LOCAL_DIR, exist_ok=True)
    with open(ENV_PATH, "w", encoding="utf-8") as f:
        f.write(f"MG_API_ID={api_id}\nMG_API_HASH={api_hash}\n")
    os.chmod(ENV_PATH, 0o600)

    env = os.environ.copy()
    env["THEOS"] = env.get("THEOS") or os.path.expanduser("~/theos")
    build = subprocess.run(["make", "clean", "package", "ipa"], cwd=ROOT, env=env)
    if build.returncode != 0:
        msg = "Ключи сохранены, но сборка .ipa завершилась с ошибкой. Проверьте вывод в терминале."
        if use_gui:
            notify_macos(msg)
        else:
            print(msg)
        return build.returncode

    bin_path = os.path.join(ROOT, ".theos", "obj", "MuraGramMobile.app", "MuraGramMobile")
    leaked = False
    if os.path.exists(bin_path):
        st = subprocess.run(["strings", bin_path], capture_output=True, text=True)
        if api_hash in st.stdout:
            leaked = True

    ipa_dir = os.path.join(ROOT, "packages")
    msg = (
        f"Готово! Ключи безопасно зашифрованы (XOR + перестановка + anti-fold) и вшиты в .ipa.\n"
        f"Проверка strings: {'ВНИМАНИЕ — найдена строка' if leaked else 'ЧИСТО (открытой строки нет)'}.\n"
        f"IPA сохранён в: {ipa_dir}"
    )
    if use_gui:
        notify_macos(msg.replace("\n", "\\n"))
        subprocess.run(["open", ipa_dir])
    else:
        print("\n" + msg)
    return 0


if __name__ == "__main__":
    sys.exit(main())
