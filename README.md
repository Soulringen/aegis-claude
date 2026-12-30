# Aegis Claude

> **RU** — Консольная утилита (TUI и CLI) для **Windows и macOS**: диагностика маршрута к Anthropic и утечек VPN (IPv6, UDP WebRTC, DNS, репутация IP), процессная изоляция часового пояса, локали и прокси для Claude Desktop и Claude Code, аудит конфигурации и сброс локальных идентификаторов с сохранением чатов и `MEMORY.md`.
>
> **EN** — Cross-platform (**Windows & macOS**) console TUI & CLI suite for Claude Desktop and Claude Code: Anthropic route & leak diagnostics (IPv6, UDP WebRTC, DNS, ASN), process-scoped timezone/locale/proxy isolation, config hygiene, and local device ID reset (chats & `MEMORY.md` stay).

[Русский](#русский) · [English](#english) · [🌐 Сайт и интерактивная инструкция (aigis.help)](https://aigis.help)

<div align="center">

[![Download ZIP](https://img.shields.io/badge/Download-ZIP-2ea44f?style=for-the-badge&logo=github&logoColor=white)](https://github.com/Soulringen/aegis-claude/archive/refs/heads/main.zip)
[![Interactive Guide](https://img.shields.io/badge/Сайт_/_Инструкция-aigis.help-d97757?style=for-the-badge)](https://aigis.help)

**🪟 Windows:** распакуйте и запустите `Aegis-Claude.bat` · **🍎 macOS:** `bash macos/aegis-claude.command`

[![Telegram chat](https://img.shields.io/badge/Чат_—_обсуждаем_тут-Telegram-26A5E4?style=for-the-badge&logo=telegram&logoColor=white)](https://t.me/+7s28qgf7IWliMDdi)
[![Telegram channel](https://img.shields.io/badge/Обновления_лимитов_Claude_и_Codex-Telegram-26A5E4?style=for-the-badge&logo=telegram&logoColor=white)](https://t.me/my_ai_mayak)

</div>

---

## Русский

Одного сброса `machineID` и `ant-did` недостаточно, если VPN пропускает реальный IP-адрес через **IPv6** или **UDP/WebRTC**, Node.js/Electron считывает системный часовой пояс (`Europe/Moscow`), а выходной IP принадлежит подсети дата-центра с низкой репутацией.

**Aegis Claude v2.0** объединяет сброс идентификаторов и защиту среды для **Windows 10/11** и **macOS (Apple Silicon & Intel)** без внешних зависимостей, без `.exe`-установщиков и без изменения региональных настроек самой ОС.

### Быстрый старт

#### 🪟 Windows
1. Скачайте **[Download ZIP](https://github.com/Soulringen/aegis-claude/archive/refs/heads/main.zip)** и **распакуйте** папку (не запускайте прямо изнутри архива).
2. Дважды щёлкните **`Aegis-Claude.bat`** — откроется интерактивное меню (стрелки `↑/↓`, клавиши `1`–`6`, смена языка `RU/EN` — клавиша `L`).
   - *Если появилось окно SmartScreen («Система Windows защитила ваш компьютер»): нажмите **«Подробнее» → «Выполнить в любом случае»**.*
   - Для быстрого классического сброса только локальных ID без меню в папке оставлен **`Reset-ClaudeIdentity.bat`**.
   - **Важно для Claude Desktop на Windows:** версия из **Microsoft Store (`MSIX`)** не изолирует часовой пояс ОС и блокируется утилитой. Если она уже установлена, пункты **`[2]`** и **`[3]`** автоматически предложат в одно нажатие перенести настройки MCP/сессии, удалить пакет Store, скачать официальную версию с цифровой подписью Anthropic и установить её сразу с защитой Aegis (без автозапуска с Windows и без незащищённого ярлыка).

#### 🍎 macOS (Apple Silicon M1–M4 и Intel)
Работает на штатных утилитах любой macOS (Bash 3.2 + встроенные JXA и Perl) — **устанавливать Xcode Command Line Tools или Python не требуется**.
1. Скачайте **[Download ZIP](https://github.com/Soulringen/aegis-claude/archive/refs/heads/main.zip)** и распакуйте папку.
2. Откройте **Терминал (Terminal)** в распакованной папке и запустите главное меню:
   ```bash
   bash macos/aegis-claude.command
   ```
   *(Либо снимите карантин с распакованной папки `xattr -dr com.apple.quarantine .` и открывайте `macos/aegis-claude.command` двойным кликом в Finder).*
   - Для быстрого классического сброса только локальных ID и связки ключей Keychain:
     ```bash
     bash macos/reset-claude-identity.command
     ```

---

### Что умеет Aegis Claude v2.0 (Windows & macOS)

| Раздел меню | Что делает |
| --- | --- |
| **`[1]` Диагностика сети и утечек** | Бесключевая проверка доступности `api.anthropic.com` (0 токенов), сравнение системного и прямого маршрутов прокси, двухфакторная сверка региона (выявляет ошибки раздельной маршрутизации split-routing в Clash / Hiddify / v2rayN), тесты утечек **IPv6**, **UDP/WebRTC (STUN)** и **DNS**, детектор стандартных локальных TCP-портов прокси (`7890` / `7897` / `10808` / `2080`), репутация IP/ASN (`ISP` vs `Datacenter`) и `HMAC-SHA256` контроль смены маршрута без записи реального IP-адреса на диск. |
| **`[2]` Защита среды и ярлыки** | Включает предпусковой **Kill-Switch** и создаёт обёртку `claude` в пользовательском `PATH` (`HKCU\Environment` на Windows; `~/.zshrc` / `~/.bash_profile` / `fish` на macOS) и ярлыки для **Claude Desktop** и **`Claude Web (Aegis Browser)`**: блокирует запуск до отправки токенов, если VPN выключен, сменилась страна, есть утечка IPv6 или IP получил `HTTP 403`; согласует `TZ` и `LANG` со страной прокси, закрепляет флаги отключения телеметрии CLI прямо в `~/.claude/settings.json`, закрывает WebRTC UDP, **блокирует скрытую автоподмену классического Claude Desktop на версию Microsoft Store (`MSIX`) и позволяет безопасно обновлять классический `.exe` из `.nupkg` с сохранением входа**, а также исправляет TLS/MCP-настройки. |
| **`[3]` Запуск Claude Desktop под защитой** | Проверяет прокси и отсутствие утечек перед стартом и открывает классический `Claude.exe` (`%LOCALAPPDATA%\AnthropicClaude`; если Claude Desktop не установлен, Aegis сам скачает и поставит эту версию — новый установщик с `claude.ai/download` ставит версию Microsoft Store) / `Claude.app` с изолированным часовым поясом, локалью и политикой Chromium `--force-webrtc-ip-handling-policy=disable_non_proxied_udp` (версия из Microsoft Store на Windows блокируется). |
| **`[4]` Изолированный браузер для Claude (`claude.ai`)** | Проверяет прокси перед стартом и открывает отдельное изолированное окно Chrome / Brave / Edge с чистым профилем (без cookies и `ajs_anonymous_id` основного браузера), нативной изоляцией часового пояса (`Intl` / `Date` на уровне движка Blink/ICU), языка страны прокси (`Accept-Language` и `navigator.languages` без `ru-RU`) и защитой WebRTC. Предназначено для авторизации OAuth и работы на `claude.ai`. При запуске сначала открывается веб-чекер [check.aigis.help](https://check.aigis.help/); cookies профиля сохраняются между запусками и обновлениями и очищаются только пунктом `[5]`. |
| **`[5]` Сброс локальных ID Claude** | Удаляет `machineID`, `userID`, `ant-did`, реестр `pk1:*`, соли телеметрии, Electron-хранилища аккаунтов, неотправленную телеметрию, cookies приложения **и профиль браузера Aegis** (не затрагивая ваш основной браузер). Сессии прошлых аккаунтов (`claude-code-sessions`, `local-agent-mode-sessions` и `.jsonl`-транскрипты с `credential_org` / `OrgUUID`) переносятся в архив вне папок Claude, а в `MEMORY.md` очищаются метки `originSessionId` — **вы можете безопасно открывать те же папки проектов на новом аккаунте с сохранением памяти проекта и MCP-серверов.** |
| **`[6]` Восстановление (Restore)** | Восстанавливает исходный `PATH` / `.zshrc` и файлы конфигураций из транзакционной резервной копии с проверкой `SHA-256`. |

### Запуск из командной строки (CLI / Автоматизация)

**Windows (PowerShell):**
```powershell
# Полная проверка среды и сети (добавьте -Json для JSON-отчёта без сырого IP)
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Check -Network

# Включить Runtime Guard, гигиену конфигов и ярлык Claude Desktop на Рабочем столе
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Repair -Network -DesktopShortcut -Apply

# Откатить последние изменения / Сбросить только локальные ID без пауз
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Restore latest -Apply
powershell -NoProfile -ExecutionPolicy Bypass -File .\Reset-ClaudeIdentity.ps1 -Apply -Force
```

**macOS (Terminal / Bash):**
```bash
# Полная проверка среды, утечек и MCP/конфигов (добавьте --json для JSON-отчёта)
bash macos/aegis-claude.command --check --network

# Включить Runtime Guard (~/.zshrc / bash / fish + лаунчер Claude.app) и гигиену конфигов
bash macos/aegis-claude.command --repair --network --apply

# Откатить последние изменения / Сбросить только локальные ID и Keychain без вопросов
bash macos/aegis-claude.command --restore latest --apply
bash macos/reset-claude-identity.command --apply
```

---

## English

Resetting local `machineID` and `ant-did` is not enough if your VPN leaks your home IP over **IPv6** or **UDP/WebRTC**, Node.js/Electron reads a mismatched OS timezone, or your exit IP belongs to a noisy datacenter subnet.

**Aegis Claude v2.0** provides network leak diagnostics, process-scoped runtime isolation, config/MCP auditing, and surgical device ID reset for both **Windows 10/11** and **macOS (Apple Silicon & Intel)** — with zero external dependencies and without changing your OS clock, language, or global `.gitconfig`/`.npmrc`.

### Quick start

#### 🪟 Windows
1. Click **[Download ZIP](https://github.com/Soulringen/aegis-claude/archive/refs/heads/main.zip)** and **extract** the folder.
2. Double-click **`Aegis-Claude.bat`** to open the interactive TUI (`↑/↓` arrows, `1`–`6` hotkeys, press `L` to switch `RU/EN`).
   - **`Reset-ClaudeIdentity.bat`** is also included for standalone one-step ID resets.
   - **Important for Claude Desktop on Windows:** the **Microsoft Store (`MSIX`)** version bypasses process timezone isolation and is blocked by Aegis. If already installed, options **`[2]`** and **`[3]`** offer 1-key automatic migration: preserving MCP settings & sessions, removing the Store package, downloading the official Anthropic-signed installer, and installing it pre-hardened (Windows startup auto-launch disabled and plain shortcut replaced by `Claude (Aegis Protected)`).

#### 🍎 macOS (Apple Silicon & Intel)
Runs out-of-the-box on stock macOS (Bash 3.2 + built-in JXA & Perl) — **never triggers the Xcode Command Line Tools install popup**.
1. Click **[Download ZIP](https://github.com/Soulringen/aegis-claude/archive/refs/heads/main.zip)** and unzip the folder.
2. Open **Terminal** in the extracted folder and launch the interactive TUI:
   ```bash
   bash macos/aegis-claude.command
   ```
   *(Or clear Gatekeeper quarantine once via `xattr -dr com.apple.quarantine .` to double-click `macos/aegis-claude.command` directly in Finder).*
   - For standalone local ID & Keychain reset only:
     ```bash
     bash macos/reset-claude-identity.command
     ```

### Key capabilities (Windows & macOS)

| Menu Option | Details |
| --- | --- |
| **`[1]` Network & Leak Diagnostic** | Keyless `api.anthropic.com` route check (0 tokens spent), `System` vs `Direct` proxy comparison, split-routing detection, **IPv6**, raw **RFC 5389 UDP STUN (WebRTC)**, and **DNS** leak probes, fingerprinted local TCP proxy port detection (`7890` / `7897` / `10808` / `2080`), IP/ASN reputation (`ISP` vs `Datacenter`), and `HMAC-SHA256` egress stability (raw IP is never stored on disk). |
| **`[2]` Runtime Guard & Shortcuts** | Enables a pre-flight **Kill-Switch** and installs a process-scoped `claude` wrapper (`HKCU\Environment` on Windows; `~/.zshrc` / `~/.bash_profile` / `fish` on macOS) plus Desktop shortcuts for **Claude Desktop** and **`Claude Web (Aegis Browser)`** — blocking launch before any token leaves your machine if the VPN is off, exit country changed, IPv6 leaks, or the IP returns `HTTP 403`, while matching `TZ`/`LANG`, persisting CLI anti-telemetry flags in `~/.claude/settings.json`, blocking WebRTC UDP, **blocking silent `[modern-installer]` Microsoft Store (`MSIX`) auto-migration on Windows while supporting in-place classic `.nupkg` updates with sign-in preserved**, and healing TLS/MCP configs. |
| **`[3]` Protected Claude Desktop Launch** | Verifies proxy & leak safety before launch and starts classic `Claude.exe` (`%LOCALAPPDATA%\AnthropicClaude`; if Claude Desktop is missing, Aegis downloads and installs this build — the new `claude.ai/download` installer puts the Microsoft Store version) / `Claude.app` with isolated `TZ`/`LANG` and `--force-webrtc-ip-handling-policy=disable_non_proxied_udp` (Microsoft Store MSIX installs on Windows are blocked). |
| **`[4]` Clean Browser for Claude (`claude.ai`)** | Verifies proxy safety before launch and opens an isolated Chrome / Brave / Edge window with its own sterile profile (zero cookie or `ajs_anonymous_id` crossover from your personal browser), native Blink/ICU timezone override (`Intl` / `Date`), proxy-country language alignment (`Accept-Language` & `navigator.languages`), and WebRTC UDP guard. The window opens the [check.aigis.help](https://check.aigis.help/) web checker first; profile cookies persist across launches and updates and are wiped only by `[5]`. |
| **`[5]` Reset Local Claude IDs** | Wipes `machineID`, `userID`, `ant-did`, `pk1:*` registry, telemetry salts, account Electron stores, queued telemetry, app cookies, **and the isolated Aegis browser profile** (leaving your personal browser untouched). Previous-account sessions (`claude-code-sessions`, `local-agent-mode-sessions`, and `.jsonl` transcripts containing `credential_org` / `OrgUUID`) are archived outside Claude and `originSessionId` metadata is stripped from `MEMORY.md` — **so reopening the exact same project folders on a new account keeps project memory & MCP servers without linking accounts.** |
| **`[6]` Transactional Restore** | Rolls back user `PATH` / shell profile and config files verified by a `SHA-256` backup manifest. |

### Non-interactive CLI usage

**Windows (PowerShell):**
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Check -Network
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Repair -Network -DesktopShortcut -Apply
powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Restore latest -Apply
powershell -NoProfile -ExecutionPolicy Bypass -File .\Reset-ClaudeIdentity.ps1 -Apply -Force
```

**macOS (Bash):**
```bash
bash macos/aegis-claude.command --check --network
bash macos/aegis-claude.command --repair --network --apply
bash macos/aegis-claude.command --restore latest --apply
bash macos/reset-claude-identity.command --apply
```

---

## Сообщество и сайт / Community & Website

- **[🌐 Сайт и интерактивное руководство — aigis.help](https://aigis.help)** — интерактивный обзор TUI и пошаговая инструкция. / Live TUI simulator & guide.
- **[💬 Чат сообщества](https://t.me/+7s28qgf7IWliMDdi)** — вопросы, помощь и обсуждение. / Questions, help, discussion.
- **[📡 Канал «AI Маяк»](https://t.me/my_ai_mayak)** — уведомления об обновлениях лимитов Claude и Codex и их прогнозирование. / We post and predict Claude and Codex limit resets.
