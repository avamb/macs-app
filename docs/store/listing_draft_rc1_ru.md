# Карточка магазина и анкеты приватности — черновик к RC1 (2026-12-06)

Дополняет `store_declarations_2026-11-28_ru.md` (источники, правила магазинов,
review notes, страница удаления). Здесь: тексты карточки, анкеты по тому, что
код RC1 реально хранит и отправляет, и список снимков экрана.

Решения владельца (06.12): название **Arena MACS**, продавец **ABH TEAM OÜ**
(App Store и Google Play; в App Store прежний листинг под Astrokvantit Oy —
перенос приложения на новое юрлицо владелец делает в App Store Connect).
Адрес поддержки `support@arenasoldout.com` подтверждён владельцем 06.12.
Осталась пометка **[ПОЛИТИКА]** — ссылка на раздел политики об этом приложении.

---

## 1. Что приложение RC1 реально хранит и отправляет (сверено с кодом)

| Данные | Где | Уходит с телефона? | Код |
|---|---|---|---|
| Код привязки / ссылка | только в запросе | да, один раз: `POST /v1/scanner-app/pair` | `lib/data/api_repositories.dart` |
| Платформа (`android`/`ios`) и метка устройства (постоянная строка «Android phone» / «iPhone», не имя телефона) | сервер | да, при привязке | `lib/data/providers.dart` |
| Имя контролёра (необязательное, вводит человек) | сервер, сканы | да, при привязке по пропуску | `api_repositories.dart` |
| Токены устройства | защищённое хранилище ОС | да, в заголовке каждого запроса | `lib/api/token_store.dart` |
| Скан: код билета, время, вход, вид (камера/ручная), признак синхронных часов | очередь (зашифрована), сервер | да | `lib/offline/store.dart`, `api_repositories.dart` |
| Офлайн-копия билетов сеанса, при разрешении — имена гостей | телефон, зашифровано; на iOS вне резервных копий; имена стираются через 2 ч после сеанса | нет (приходит с сервера) | `lib/offline/` |
| PIN организатора | телефон (хеш), только локально | нет | `lib/security/organizer_pin.dart` |
| Журнал диагностики: события без кодов, имён и токенов; модель устройства и версия ОС | только память телефона | только если человек сам нажал «Отправить журнал» / «Написать в поддержку» | `lib/diagnostics/` |
| Камера | кадры обрабатываются на телефоне | нет | `mobile_scanner` |

Нет: рекламы, рекламного id, сторонней аналитики, отчётов о падениях
(инструмент не подключён), геолокации, контактов, фото.

---

## 2. Google Play — Data safety

| Категория | Тип | Collected | Shared | Обязательно | Цель |
|---|---|---|---|---|---|
| Personal info | Name (имя контролёра) | Yes | No | Optional (поле можно не заполнять) | App functionality |
| Device or other IDs | Device or other IDs (токен и id устройства в нашей системе) | Yes | No | Required | App functionality, Fraud prevention & security |
| App activity | Other actions (сканы билетов: код, время, вход, результат) | Yes | No | Required | App functionality |
| App info and performance | Diagnostics (журнал, только когда человек сам отправил) | Yes | No | Optional | App functionality |

- Data encrypted in transit: Yes (только HTTPS/WSS, адрес API `https://`).
- Users can request deletion: Yes — в приложении «Удалить данные и отвязать
  телефон» и страница [ПОЛИТИКА]/entry-app/delete-data.
- Data sold: No. Ads: No. Target audience: 18+, рабочее приложение.
- Имена гостей не отмечаются: приходят на телефон и не отправляются обратно
  (обоснование — `store_declarations_2026-11-28_ru.md`, раздел 2).

## 3. Apple — App Privacy

| Тип | Linked | Tracking | Цель |
|---|---|---|---|
| Contact Info → Name (имя контролёра) | Yes | No | App Functionality |
| Identifiers → Device ID (наш id устройства) | Yes | No | App Functionality |
| Usage Data → Other Usage Data (сканы) | Yes | No | App Functionality |
| Diagnostics → Other Diagnostic Data (журнал по кнопке) | No | No | App Functionality |

Tracking: No. ATT не нужен. `PrivacyInfo.xcprivacy`: собранные типы данных
пусты — при подаче привести в соответствие с этой таблицей (на Mac, см.
отчёт RC1).

---

## 4. Тексты карточки

Продавец (Seller / Developer name): ABH TEAM OÜ.

### RU

**Название:** Arena MACS
**Краткое описание (Google, до 80 знаков):**
Проверка билетов Arena Sold Out на входе: камера, без связи, несколько телефонов

**Подзаголовок (Apple, до 30 знаков):** Контроль входа на мероприятия

**Полное описание:**
Arena MACS — приложение для контроля входа на мероприятия, билеты на которые
продаются через платформу Arena Sold Out. Для организаторов и персонала на
входе; покупателям билетов оно не нужно.

• Привязка без логина и пароля: ссылка или 8-значный код из Telegram-бота
организатора.
• Сканирование камерой: результат крупно, цветом, значком и словом —
читается с вытянутой руки.
• Работа без связи: телефон заранее скачивает зашифрованный список билетов
сеанса и решает по нему; проходы выгружаются, как только связь вернётся.
• Несколько телефонов на одном входе видят проходы друг друга.
• Список гостей с поиском и ручной отметкой прохода, сводка сеанса по
категориям и входам, конфликты.
• Пять языков: русский, английский, чешский, испанский, иврит. Светлая и
тёмная тема, планшеты и альбомная ориентация.

Приложение бесплатное, покупок внутри нет. Чтобы начать, нужен аккаунт
организатора на Arena Sold Out или пропуск от организатора.

Поддержка: support@arenasoldout.com. Политика конфиденциальности: [ПОЛИТИКА].

### EN

**Name:** Arena MACS
**Short description (Google, ≤80):**
Check Arena Sold Out tickets at the door: camera, offline, several phones

**Subtitle (Apple, ≤30):** Event entry control

**Full description:**
Arena MACS checks tickets at the entrance of events sold on the Arena Sold Out
ticketing platform. It is for organizers and door staff; ticket buyers do not
need it.

• No login or password: pair with a link or an 8-character code from the
organizer's Telegram bot.
• Camera scanning with a large result in colour, icon and word, readable at
arm's length.
• Works offline: the phone keeps an encrypted ticket list of the session and
decides by it; passes upload as soon as the connection is back.
• Several phones at one gate see each other's passes.
• Guest list with search and manual check-in, session summary by category and
gate, conflicts.
• Five languages: English, Russian, Czech, Spanish, Hebrew. Light and dark
theme, tablets and landscape.

Free, no in-app purchases. You need an organizer account on Arena Sold Out or
a pass from your organizer.

Support: support@arenasoldout.com. Privacy policy: [ПОЛИТИКА].

Ключевые слова Apple (до 100 знаков, EN): `tickets,scanner,check-in,door,entry,event,barcode,QR,offline,guest list`

Категория: Business (основная), Productivity (дополнительная).
Возраст: 4+ / Everyone (нет пользовательского контента для публики).

---

## 5. Снимки экрана

Нужны: телефон (Google ≥2, Apple 6,9" и 6,5"), планшет 7" и 10" (Google),
iPad 13" (Apple, приложение поддерживает iPad). Демо-сеанс на стенде, имена —
вымышленные.

1. Привязка: экран входа со ссылкой и кодом.
2. Сеансы: сегодня / предстоящие, переключатель организации.
3. Скан — зелёный «Проходите» поверх камеры, счётчик «вошло / всего».
4. Скан — красный «Уже проходил» со временем и входом.
5. Скан без связи: жёлтая плашка состояния и очередь.
6. Список гостей с фильтром «не вошли» и ручной отметкой.
7. Сводка сеанса по категориям и входам.
8. Тёмная тема — скан (тот же кадр, что 3).
9. Планшет в альбомной ориентации — скан и список рядом.
10. Настройки: язык, тема, «Удалить данные и отвязать телефон».

Для каждого языка карточки (ru, en минимум) — свой набор с интерфейсом на
этом языке.
