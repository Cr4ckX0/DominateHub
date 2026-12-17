<div align="center">

# 🏴 Dominate Family Helper

**Помощник заместителей и лидера семьи Dominate для Arizona RP**
PC · Arizona Mobile · MoonLoader / MonetLoader

![version](https://img.shields.io/badge/версия-6.6-ed2b54?style=for-the-badge)
![lua](https://img.shields.io/badge/Lua-LuaJIT%202.1-2C2D72?style=for-the-badge&logo=lua&logoColor=white)
![platform](https://img.shields.io/badge/PC%20%7C%20Android-3ddc84?style=for-the-badge&logo=android&logoColor=white)
![ui](https://img.shields.io/badge/UI-mimgui%20AMOLED-000000?style=for-the-badge)
![discord](https://img.shields.io/badge/Discord-журнал%20событий-5865F2?style=for-the-badge&logo=discord&logoColor=white)

</div>

---

## ✨ Возможности

| | Раздел | Что внутри |
|---|---|---|
| 📨 | **Набор** | инвайт по ключевым словам, быстрый и РП-инвайт, радар «Рядом», массовое приглашение, трекер статусов (ждём / вступил / отказ / нет ответа) |
| 👥 | **Семья** | онлайн и оффлайн-списки, чистка неактива, ранги, чёрный список, информация о семье (уровень, склад, монеты, совет) |
| 🛠 | **Инструменты** | мут, выговор, кик, ранг, тег, заместитель, похвала, спавн транспорта с отсчётом |
| 🤖 | **Автоматика** | приветствие новичков, поздравление с уровнем, благодарность за задание, авто `/time`, автоформат чата |
| 💬 | **Шаблоны** | пиар-шаблоны (ручной запуск), биндер своих команд-отыгровок с переменными |
| 📜 | **Журнал** | вход, выход, кик, муты, ранги, уровни, склад, квесты; фильтры и поиск |
| 🎨 | **Интерфейс** | AMOLED-тема (чистый #000), 9 цветов акцента, верхняя панель с автоскрытием, прокрутка пальцем |
| 🔔 | **Discord** | журнал событий семьи через вебхук (в фоновом потоке, игра не зависает) |

---

## 📦 Установка

1. Скачай последний файл скрипта из раздела [**Releases**](../../releases).
2. Положи его в папку `moonloader` (на Android с MonetLoader: папка скриптов лаунчера).
3. Убедись, что установлены библиотеки из раздела «Что использовалось».
4. Зайди в игру и введи **`/fh`** (или `/dom`).

Настройки и журнал лежат в `config/FamilyHelper/` (`Settings.json`, `Journal.json`). При обновлении настройки подхватываются и мигрируются автоматически.

---

## ⌨️ Команды

| Команда | Действие |
|---|---|
| `/fh`, `/dom` | главное меню |
| `/fn` | игроки рядом |
| `/fi ID`, `/fm ID` | меню действий с игроком |
| `/stop` | остановить отыгровку |
| `/fp N` | запустить пиар-шаблон |
| `/fspawn [сек]` | спавн семейного транспорта |
| `/fhstats` | статистика приглашений |
| `/fhdbg`, `/fhdump` | отладка и сохранение дампа |

Отыгровки биндера по умолчанию: `/fzd` `/fsob` `/fkik` `/frank` `/fwarn` `/fobj` `/fon`.

---

## 🧰 Что использовалось

| Компонент | Для чего | Где взять |
|---|---|---|
| 🌙 **MoonLoader** / **MonetLoader** | запуск Lua-скриптов (PC / Android) | форум BlastHack |
| 🖼 **mimgui** (на базе Dear ImGui) | интерфейс | [THE-FYP/mimgui](https://github.com/THE-FYP/mimgui) |
| 🔌 **SAMP.Lua** (`samp.events`) | события SA-MP: сообщения, диалоги, синхронизация | [THE-FYP/SAMP.Lua](https://github.com/THE-FYP/SAMP.Lua) |
| 🧵 **effil** | фоновый поток для HTTP-запросов (Discord) | [effil/effil](https://github.com/effil/effil) |
| 🌐 **requests** | HTTP POST в Discord-вебхук | библиотека `requests` для MoonLoader |
| 🔤 **encoding** | перекодировка CP1251 ↔ UTF-8 | входит в MoonLoader |
| 🅰️ **trebucbd.ttf** | кириллица в интерфейсе | системный шрифт (на Android: `lib/mimgui/`) |
| 💻 **Lua / LuaJIT 2.1** | язык и среда выполнения | встроено в загрузчик |

---

## 📄 Лицензии

| Что | Лицензия |
|---|---|
| **Family Helper** (этот скрипт) | © Roman_Kovalenok & Linder_Kaden. Все права защищены. Использование и распространение только с согласия авторов |
| mimgui / Dear ImGui | MIT |
| SAMP.Lua | MIT |
| effil | MIT |
| MoonLoader / MonetLoader | собственная лицензия авторов загрузчика; в репозиторий не входят |
| requests, trebucbd.ttf | по лицензиям их правообладателей; в репозиторий не входят |

Сторонние библиотеки в репозитории не распространяются: ставятся отдельно и используются по их собственным лицензиям.

---

## 👤 Авторы

| | Автор | Роль | Связь |
|---|---|---|---|
| 🧑‍💻 | **Roman_Kovalenok** | разработка, интерфейс, механика | [![Discord](https://img.shields.io/badge/Discord-написать-5865F2?logo=discord&logoColor=white)](https://discord.com/users/ВСТАВЬ_DISCORD_ID_РОМАНА) |
| 🧑‍💻 | **Linder_Kaden** | разработка, идеи, тестирование | [![Discord](https://img.shields.io/badge/Discord-написать-5865F2?logo=discord&logoColor=white)](https://discord.com/users/ВСТАВЬ_DISCORD_ID_LINDER_KADEN) |

💬 Сервер семьи: [**Dominate в Discord**](https://discord.gg/ВСТАВЬ_ИНВАЙТ)

---

## 🐞 Нашёл ошибку или есть идея?

Открой [**Issue**](../../issues) или напиши авторам в Discord. Для багов приложи:
- версию скрипта (`v6.6` в заголовке окна);
- что делал и что произошло;
- файл `config/FamilyHelper/debug_dump.txt` (включи `/fhdbg`, повтори проблему, затем `/fhdump`).

---

<div align="center">

Сделано для семьи **Dominate** 🖤

</div>