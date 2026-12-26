# VESPER — Feature Matrix vs. Reference Telegram Clients

**SPDX-License-Identifier:** GPL-2.0-or-later  
**Policy:** Clean-room design grounded strictly in upstream `TelegramMessenger/Telegram-iOS` and open specifications. **Zero** closed-source code copied. **Zero** bypass of Telegram `protectedContent` (`noforwards`), paid/subscription access rights, view-once/disappearing media protections, or anti-ban/TOS limits.

Legend for **Статус реализации в Vesper**:
- **Реализовано (Swift/Rust/ObjC)** — source module exists and compiles on Linux (Rust/C/ObjC) or is ready for macOS/Xcode/Bazel compilation (Swift).
- **Частично / Адаптер** — typed interface, policy, and/or RustCore backing exist; upstream `Telegram-iOS` UI wiring completes on macOS/Xcode.
- **Заблокировано / Не включено** — explicitly excluded for legal, security, or platform-policy reasons.

---

| Функция | Откуда известна | Тип | Нужна ли? | Риск безопасности | Влияние на производительность | Зависимость от WebKit | Зависимость от API Telegram | Статус реализации в Vesper |
|---|---|---|---|---|---|---|---|---|
| Локальные темы (Light / Dark / AMOLED `#000000` / Nocturne Blue / Graphite) + JSON import/export | Swiftgram, exteraGram, 64Gram, Unigram | UI / Кастомизация | Да | Низкий (валидация `#RRGGBB`, лимит `64 KiB`, без секретов) | Низкое / Положительное (OLED `#000000` снижает энергопотребление A13) | Нет | Нет | **Реализовано** (`Extensions/Themes/VesperThemeManager.swift`, `vesper_themes.json`; 40/40 WCAG AA+ проверено в C11) |
| Скрытие историй, спонсируемых UI-подсказок, компактный режим, масштаб шрифта | Swiftgram, Nicegram, exteraGram | UI / Кастомизация | Да | Низкий | Положительное (меньше слоёв и автопроигрывания) | Нет | Нет (UI-слой) | **Реализовано (адаптер/токены)** (`Extensions/DesignSystem/`, `Extensions/Localization/` — 152/152 RU/EN ключа) |
| Мульти-папки, умные фильтры («Непрочитанные», «Медиа», «Файлы»), теги, заметки, локальные коллекции | Swiftgram, Nekogram, NekoX, Unigram | Организация / Чаты | Да | Низкий (локальная БД, без облачной утечки) | Низкое (ограниченные индексы в RustCore) | Нет | Частично (чтение локального Postbox) | **Реализовано (Swift + RustCore интерфейс)** (`Extensions/MessageTools/VesperMessageTools.swift`) |
| Пакетный выбор и массовая загрузка разрешённых медиа с фильтрами (дата/тип/качество), пауза/возобновление, приоритеты, ETA/скорость, SHA-256 дедупликация | Swiftgram, Unigram, 64Gram, exteraGram | Загрузки | Да | Средний (контроль квоты диска, санитизация имён, без автооткрытия) | Среднее (ограниченная параллельность, троттлинг при перегреве) | Нет | Да (MTProto file chunks) | **Реализовано (модуль + FFI)** (`Extensions/DownloadManager/VesperDownloadManager.swift`, `vesper_downloads_*`, `vesper_storage_hash_bytes`) |
| Строгий запрет скачивания защищённого контента (`noforwards` / `protectedContent`) | Telegram X, официальный Telegram | Безопасность / Compliance | Да (обязательно) | Критический (защита от злоупотреблений) | Нулевое | Нет | Да (`Message.isProtected`) | **Реализовано** (жёсткий отказ в `VesperDownloadManager` и `VesperMessageTools`) |
| Обход `protectedContent` / сохранение исчезающих и платных материалов | AyuGram, Nicegram (неофиц. форки) | Запрещено | **Нет** | Критический (нарушение прав/ToS, риск бана) | — | Нет | Да | **Заблокировано намеренно** (строго отсутствует в Vesper) |
| Поиск: regex, диапазон дат, отправитель, тип вложения, мульти-чат | 64Gram, Unigram, Swiftgram, Nekogram | Поиск | Да | Низкий (ограничение длины/шагов regex от ReDoS) | Среднее (ускорено в `vesper-search`) | Нет | Нет (по локальному индексу) | **Реализовано (Swift + FFI)** (`Extensions/SearchEngine/VesperSearchEngine.swift`, `vesper_search_*`) |
| Локальные закладки сообщений, переход к первому сообщению / по ID, копирование части текста, точные таймстемпы, отображение ID | Swiftgram, Nekogram, NekoX, 64Gram, exteraGram | Сообщения | Да | Низкий | Минимальное | Нет | Частично (чтение ID/ts из Postbox) | **Реализовано** (`Extensions/MessageTools/VesperMessageTools.swift`) |
| Локальный архив собственных правок (own-message edit history), просмотр разрешённого API admin log | 64Gram, AyuGram (легальный поднабор) | Сообщения / Аудит | Да (только собственные сообщения / API admin log) | Низкий (не сохраняет чужие удалённые/исчезающие данные) | Низкое | Нет | Да (`channels.getAdminLog` только с правами админа) | **Частично / Адаптер** (`VesperMessageTools.swift`; чужие удалённые/TTL сообщения НЕ перехватываются) |
| Экспорт чата (HTML без скриптов, JSON, TXT, PDF) + статистика/счётчики | 64Gram, Unigram | Экспорт / Хранилище | Да | Средний (XSS-экранирование HTML, исключение секретов) | Среднее (стриминг/пакеты через `vesper-export`) | Нет | Частично (источник сообщений) | **Реализовано (Swift + FFI)** (`VesperMessageTools.swift`, `vesper_export_messages_json`) |
| Нативный видеоплеер (AVFoundation + VideoToolbox), PiP, скорость, возобновление позиции, жесты, очередь музыки, улучшенное воспроизведение голоса | Telegram X, Swiftgram, Unigram | Медиа | Да | Низкий (без WebKit/внешних кодеков) | Положительное (аппаратный H.264/HEVC на A13 Bionic) | Нет | Нет | **Реализовано (политики + адаптер)** (`Extensions/Media/VesperMediaPolicies.swift`, `Extensions/MediaTools/VesperMediaPlayerAdapter.swift`) |
| Адаптивные профили производительности (`PERFORMANCE`..`THERMAL_PROTECTION`), `NSProcessInfoThermalState`, очистка кеша | Telegram X, Unigram | Производительность | Да | Низкий | Высокое положительное (критично для A13 4 GB RAM) | Нет | Нет | **Реализовано** (`Extensions/Performance/` + `vesper_perf_*`) |
| Перевод сообщений и локальная транскрипция голоса (on-device адаптер) | iMe, Swiftgram, Nekogram, NekoX | AI / Инструменты | Да (только opt-in, on-device приоритет) | Средний (не отправлять сообщения третьим лицам по умолчанию) | Среднее (ленивая загрузка) | Нет | Нет (по умолчанию локальный адаптер) | **Частично / Адаптер** (`VesperMessageTools.swift`: протоколы адаптеров без привязки к сторонним облакам) |
| Встроенный WebKit / Mini Apps / InstantView / `SFSafariViewController` | Официальный Telegram, iMe, Nicegram | Web-платформа | Нет (выкл. в `NO-WEBKIT`) | Высокий (поверхность атак WebKit/JS) | Отрицательное (высокий RAM) | **Да (исключено в `VESPER_NO_WEBKIT=1`)** | Да | **Отключено в `Vesper-NoWebKit`** (ссылки идут через `WebKitShield` → подтверждение → `FirefoxD` или `Copy Link`) |
| Безопасный хэндофф ссылок в `FirefoxD` (`firefoxd://` / `firefox://`) + локальная фильтрация 17 доменов риска | Собственное требование Vesper | Безопасность | Да | Снижает риск (без автооткрытия, без Safari fallback, без передачи cookie) | Нулевое | Нет | Нет | **Реализовано (ObjC + `arm64-apple-ios15.0`)** (`FirefoxD/`, `WebKitShield/`, `vesper_security_*`) |
| Локальные напоминания о сообщениях, просмотр метаданных вложений | Swiftgram, Telegram X, 64Gram | Утилиты | Да | Низкий | Минимальное | Нет | Нет | **Реализовано** (`Extensions/MessageTools/VesperMessageTools.swift`) |
| Внешние сторонние крипто-кошельки / непроверенные DEX/Web3 Mini Apps | iMe, Nicegram (коммерческие дополнения) | Финансы / Web3 | **Нет** | Критический (фишинг, утечки ключей, WebKit-риск) | Отрицательное | Да | Нет | **Заблокировано намеренно** (отсутствует в Vesper) |

---

## Принципы отбора функций (по 10 клиентам-референсам)

1. **Swiftgram** — фокус на аккуратных настройках интерфейса, компактности, локальных папках, управлении кешем и скорости.
2. **Nicegram** — идеи организации чатов и быстрых фильтров (без обхода ограничений и без Web3/Mini App расширений).
3. **AyuGram** — только легальные локальные функции архивации *собственных* сообщений/правок; **перехват удалённых чужих сообщений, обход `noforwards` и ghost-mode-обходы исключены**.
4. **NekoX / Nekogram** — удобные переводы (через opt-in on-device адаптер), отображение ID/таймстемпов, настройка пузырей и меню.
5. **exteraGram** — дизайн-токены, кастомизация иконок/шрифтов, плавность прокрутки и очистка EXIF перед отправкой.
6. **iMe** — только абстрактные интерфейсы локального перевода/транскрипции; крипто-кошельки и облачные AI-провайдеры по умолчанию исключены.
7. **Telegram X** — минимальная задержка UI, быстрый медиапросмотрщик, строгая бережливость к памяти и CPU.
8. **64Gram** — расширенный поиск, экспорт чатов, админ-лог (в рамках API-прав), счётчики и детализация вложений.
9. **Unigram** — пакетный менеджер загрузок с контролем параллельности, фильтры, экспорт (HTML/JSON/TXT/PDF) и строгая доступность (keyboard/VoiceOver).

> **Юридическое примечание:** Ни одна строка исходного кода из перечисленных закрытых/сторонних клиентов (Nicegram, iMe, AyuGram, Telegram X и др.) не копировалась. Все модули Vesper написаны с нуля с привязкой к открытому ABI `vesper_ffi.h`.
