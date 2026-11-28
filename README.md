# Aegis Claude

> **EN** — Console TUI & CLI suite for Claude Desktop and Claude Code: network/leak diagnostics (Anthropic route, IPv6, UDP WebRTC, DNS, ASN), process-scoped timezone/locale/proxy isolation, config hygiene, and local device ID reset (chats stay).
>
> **RU** — Консольный TUI-комбайн для Claude Desktop и Claude Code: диагностика маршрута и утечек (IPv6, UDP WebRTC, DNS, репутация IP), процессная изоляция часового пояса/локали/прокси, гигиена конфигов и сброс локальных идентификаторов (чаты остаются).

[Русский](#русский) · [English](#english) · [macOS](#macos)

<div align="center">

[![Download ZIP](https://img.shields.io/badge/Download-ZIP-2ea44f?style=for-the-badge&logo=github&logoColor=white)](https://github.com/Soulringen/aegis-claude/archive/refs/heads/main.zip)

**[⬇ Скачать / Download ZIP](https://github.com/Soulringen/aegis-claude/archive/refs/heads/main.zip)** — распакуйте и запустите `Aegis-Claude.bat` / unzip and run `Aegis-Claude.bat`

[![Telegram chat](https://img.shields.io/badge/Чат_—_обсуждаем_тут-Telegram-26A5E4?style=for-the-badge&logo=telegram&logoColor=white)](https://t.me/+7s28qgf7IWliMDdi)
[![Telegram channel](https://img.shields.io/badge/Ресеты_Claude_и_Codex-Telegram-26A5E4?style=for-the-badge&logo=telegram&logoColor=white)](https://t.me/my_ai_mayak)

</div>

---

## Русский

Одного сброса `machineID` и `ant-did` бывает недостаточно, если VPN пропускает реальный IP через **IPv6** или **UDP/WebRTC**, Node.js/Electron видит системный часовой пояс `Europe/Moscow`, а выходной IP принадлежит «грязному» дата-центру.

**Aegis Claude v2.0** объединяет сброс идентификаторов и защиту среды в одном лёгком консольном меню без внешних зависимостей и без изменения региональных настроек самой Windows/macOS.

### Быстрый старт

1. Нажмите **Download ZIP** выше и распакуйте архив.
2. Дважды щёлкните **`Aegis-Claude.bat`** (главное интерактивное меню со стрелками `↑/↓`, цифрами `1`–`6` и переключением `RU/EN` по клавише `L`).
   - Для быстрого классического сброса только локальных ID по-прежнему доступен **`Reset-ClaudeIdentity.bat`**.

### Что умеет Aegis Claude v2.0

| Раздел меню | Что делает |
| --- | --- |
| **`[1]` Диагностика сети и утечек** | Бесключевая проверка доступности `api.anthropic.com` (без траты квоты), сверка `System` vs `Direct` прокси, двухфакторная проверка региона (ловит кривой split-routing), тесты утечек **IPv6**, **UDP/WebRTC (STUN)** и **DNS**, проверка репутации IP/ASN (`ISP` vs `Datacenter`) и стабильности IP (`HMAC-SHA256`, сырой IP никогда не пишется на диск). |
| **`[2]` Защита среды (Runtime Guard)** | Создаёт лёгкую обёртку `claude` в пользовательском `PATH` и защищённый лаунчер для **Claude Desktop**: подменяет `TZ` и `LANG` под страну вашего VPN, отключает фоновую телеметрию CLI, блокирует утечку WebRTC UDP в Desktop и чинит проверку TLS / HTTPS MCP в `settings.json`. |
| **`[3]` Запуск Claude Desktop под защитой** | Открывает Claude Desktop с изолированным часовым поясом/локалью и флагом Chromium `--force-webrtc-ip-handling-policy=disable_non_proxied_udp`. |
| **`[4]` Сброс локальных ID Claude** | Стирает `machineID`, `userID`, `ant-did`, реестр устройства, соли телеметрии, cookies и сохранённый вход (обычная и MSIX/Microsoft Store версии). **Тексты чатов, сессии, `settings.json` и `MEMORY.md` остаются на месте.** |
| **`[5]` Откат из бэкапа (Restore)** | Полностью возвращает исходный `PATH` и файлы конфигураций по транзакционному манифесту с проверкой `SHA-256`. |

### Запуск из командной строки (CLI)

```powershell
# Полная проверка среды и сети (или добавьте -Json для JSON-отчёта без сырого IP)
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Check -Network

# Включить Runtime Profile, гигиену конфигов и ярлык защищённого Claude Desktop
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Repair -Network -DesktopShortcut -Apply

# Откатить последние изменения
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Restore latest -Apply

# Только сброс локальных идентификаторов
powershell -NoProfile -ExecutionPolicy Bypass -File .\Reset-ClaudeIdentity.ps1
```

---

## English

Resetting local `machineID` and `ant-did` is only half the story if your VPN leaks your home region over **IPv6** or **UDP/WebRTC**, Node.js/Electron reads a mismatched OS timezone, or your exit IP is flagged as a noisy datacenter subnet.

**Aegis Claude v2.0** pairs local identity reset with network leak diagnostics and process-scoped runtime isolation in a zero-dependency console TUI — without changing your OS timezone, locale, or global `.gitconfig`/`.npmrc`.

### Quick start

1. Click **Download ZIP** above and unzip the folder.
2. Double-click **`Aegis-Claude.bat`** (interactive TUI with `↑/↓` arrows, `1`–`6` hotkeys, and `[L]` to switch `EN/RU`).
   - **`Reset-ClaudeIdentity.bat`** remains available if you only want the classic one-step ID reset.

### Key capabilities

| Feature | Details |
| --- | --- |
| **`[1]` Network & Leak Diagnostic** | Keyless `api.anthropic.com` route check (consumes zero tokens), `System` vs `Direct` proxy comparison, split-routing detection, **IPv6**, raw **RFC 5389 UDP STUN (WebRTC)**, and **DNS** leak checks, IP/ASN reputation (`ISP` vs `Datacenter`), and `HMAC-SHA256` egress stability (raw IP is never written to disk). |
| **`[2]` Runtime Guard (CLI & Desktop)** | Installs a process-scoped `claude` CLI wrapper and a protected **Claude Desktop** launcher matching your VPN's IANA `TZ` and `LANG`, disables non-essential CLI telemetry, blocks non-proxied WebRTC UDP, and heals disabled TLS / insecure HTTP MCP URLs in `settings.json`. |
| **`[3]` Protected Claude Desktop Launch** | Launches Claude Desktop with isolated `TZ`/`LANG` and `--force-webrtc-ip-handling-policy=disable_non_proxied_udp`. |
| **`[4]` Reset Local Claude IDs** | Removes `machineID`, `userID`, `ant-did`, device registry, telemetry salts, Chromium cookies/storage, and saved login (Squirrel & Microsoft Store MSIX). **Local chat transcripts, sessions, `settings.json`, and `MEMORY.md` stay untouched.** |
| **`[5]` Transactional Restore** | Rolls back user `PATH` and config edits using `SHA-256` verified backups. |

### Non-interactive CLI usage

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Check -Network
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Repair -Network -DesktopShortcut -Apply
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Restore latest -Apply
```

---

## macOS

На macOS доступны оба скрипта: интерактивный комбайн `macos/aegis-claude.command` и классический сброс `macos/reset-claude-identity.command` (работают на штатном macOS Bash + JXA из коробки, не требуя установки Xcode Command Line Tools).

On macOS, run `macos/aegis-claude.command` for the full interactive TUI or `macos/reset-claude-identity.command` for standalone ID reset (uses built-in macOS tools with zero Xcode CLT dependency):

```bash
bash macos/aegis-claude.command                 # интерактивный TUI / interactive TUI
bash macos/aegis-claude.command --check --network
bash macos/reset-claude-identity.command        # только сброс ID / standalone ID reset
```

## Сообщество / Community

- **[Чат — обсуждаем тут](https://t.me/+7s28qgf7IWliMDdi)** — вопросы, помощь, обсуждение. / Questions, help, discussion.
- **[Канал «AI Маяк»](https://t.me/my_ai_mayak)** — уведомляем о ресетах лимитов Claude и Codex и прогнозируем их. / We post and predict Claude and Codex resets.
