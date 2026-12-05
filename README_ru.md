<div align="center">

<img src="assets/images/icon.png" alt="RainClash" width="88">

# RainClash

**mihomo для всех. Совместимость с Xray. Конвертация подписок внутри приложения.**

RainClash — бесплатный **прокси-клиент на mihomo (Clash Meta)** с открытым кодом для Android, Windows, macOS и Linux.
Для новичков, которым достаточно вставить подписку и подключиться, и опытных пользователей, которым нужен контроль
маршрутизации. Ядро **rain-core** добавляет клиентскую совместимость с Xray, включая VLESS REALITY, Vision и XHTTP.
Встроенный конвертер принимает поддерживаемые Xray JSON, sing-box JSON и ссылки на серверы без отдельного
сервиса-конвертера. Без рекламы, аккаунта и регистрации. Сервер или подписку вы выбираете сами.

Раньше проект выходил в предварительных версиях под названием ReClash.

[English](README.md) · **Русский** · [简体中文](README_zh_CN.md)

[![Release](https://img.shields.io/github/v/release/Hoxiee/RainClash?include_prereleases&style=flat-square&label=release)](https://github.com/Hoxiee/RainClash/releases)
[![Downloads](https://img.shields.io/github/downloads/Hoxiee/RainClash/total?style=flat-square&logo=github)](https://github.com/Hoxiee/RainClash/releases)
[![License](https://img.shields.io/github/license/Hoxiee/RainClash?style=flat-square)](LICENSE)

[Сайт](https://rainclash.app) · [Скачать](#скачать) · [Документация](#документация) · [Совместимость](docs/ru/compatibility/README.md) · [Список изменений](CHANGELOG.md) ·
[Сборка из исходников](#сборка-из-исходников)

<a href="https://t.me/RainClashApp"><img alt="Telegram-канал" src="https://img.shields.io/badge/%D0%9A%D0%B0%D0%BD%D0%B0%D0%BB-%D1%80%D0%B5%D0%BB%D0%B8%D0%B7%D1%8B_%D0%B8_%D0%BD%D0%BE%D0%B2%D0%BE%D1%81%D1%82%D0%B8-26A5E4?style=for-the-badge&logo=telegram&logoColor=white"></a>
<a href="https://t.me/+YcBp-q29GIU5ODcy"><img alt="Telegram-чат" src="https://img.shields.io/badge/%D0%A7%D0%B0%D1%82-%D0%B2%D0%BE%D0%BF%D1%80%D0%BE%D1%81%D1%8B_%D0%B8_%D0%B8%D0%B4%D0%B5%D0%B8-26A5E4?style=for-the-badge&logo=telegram&logoColor=white"></a>

Новые версии сначала появляются в канале. Вопросы, настройки и идеи — в чате.

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="Главный экран RainClash в окне на компьютере и на телефоне" src="snapshots/preview.png" width="92%">
  </picture>
</p>

> [!NOTE]
> RainClash 0.1.0 — первый релиз с новой identity приложения. ReClash не обновляется автоматически: установите RainClash вручную и восстановите backup.

## Что RainClash делает за вас

- **Выбирайте серверы для важных сайтов.** [Привязка сайтов](docs/ru/site-lock/README.md) направляет подходящий под неё трафик
  через выбранные серверы внутри ядра, раньше режима и правил. Она не контролирует смену выходного IP у провайдера
  и не гарантирует постоянную страну. У системной защиты есть [ограничения платформы и настроек](docs/ru/site-lock/README.md#ограничения).
- **Не грузит — сразу видно почему.** Проверки сервисов показывают, открываются ли Google, YouTube, ChatGPT, Netflix и
  другие сервисы через текущий маршрут и с какой задержкой, так что понятно, виноват сервер или сайт.
- **Хватит ли трафика — знаешь заранее.** Остаток и срок видны сразу, а прогноз подскажет, хватит ли трафика до конца периода.
  Профили лежат стопкой, как карты в кошельке.
- **Одна кнопка или все цифры.** На простом главном экране — кнопка подключения, текущая страна и остаток подписки.
  Подробный собирается из виджетов: трафик, IP выхода и его качество, прогноз трафика, тест скорости, диагностика,
  соединения и проверки сервисов.
- **Дома напрямую, в дороге — через прокси.** В доверенных сетях прокси встаёт на паузу, в остальных включается снова.
- **Ни рекламы, ни платных функций.** Бесплатно и с открытым кодом, без аккаунта и регистрации.

## Подписка из привычного приложения

Уже используете **Happ, v2rayNG, v2rayN, Hiddify, INCY, Clash Verge Rev или FlClash**? Начните с прежнего URL подписки
от провайдера. RainClash распознаёт поддерживаемые Clash YAML, Xray JSON, sing-box JSON и списки ссылок, в том числе
Base64, и конвертирует их на устройстве. Отправлять подписку стороннему конвертеру не нужно;
для загрузки самой подписки приложение обращается к её источнику.

1. Установите RainClash и добавьте ссылку или файл конфигурации в **«Профилях»**.
2. Если провайдер выдаёт разные форматы разным приложениям, выберите подходящий профиль совместимости.
3. Проверьте пропущенные узлы и потери при конвертации, отключите прежний клиент, выберите сервер и подключитесь.

Совместимость зависит от параметров сервера и ограничений провайдера. Резервные копии других клиентов,
настройки приложений и произвольные правила не переносятся автоматически. [Инструкции перехода](https://rainclash.app/ru/migrate/):
[Happ](https://rainclash.app/ru/from-happ/) · [v2rayNG](https://rainclash.app/ru/from-v2rayng/) ·
[v2rayN](https://rainclash.app/ru/from-v2rayn/) · [Hiddify](https://rainclash.app/ru/from-hiddify/) ·
[Clash / FlClash](https://rainclash.app/ru/from-clash/) · [INCY](https://rainclash.app/ru/from-incy/).

Для первого подключения есть [быстрый старт](https://rainclash.app/ru/start/),
а для знакомства — [mihomo для всех](https://rainclash.app/ru/mihomo/) и
[совместимость с Xray](https://rainclash.app/ru/xray/).

## Совместимость с Xray подтверждается проверками

RainClash использует [rain-core](https://github.com/Hoxiee/rain-core) — обозримую серию патчей к mihomo.
Ядро добавляет клиентские возможности Xray: REALITY с проверкой ML-DSA-65, XHTTP,
VLESS Mux.Cool и XUDP, ECH, finalmask и фрагментацию. Конфигурации Xray и sing-box при импорте
преобразуются в формат rain-core; совместимость ограничена сохраняемыми полями и транспортами.
Кроме того, rain-core поставляет актуальные шаблоны TLS ClientHello браузеров — среди них Chrome 155,
Firefox 160 и Safari 26.3 — выбираемые через `client-fingerprint` и доступные под именами-алиасами Xray;
[полная таблица и оговорки](docs/ru/compatibility/README.md#tls-отпечатки-и-версии) — в справочнике совместимости.

Мы проверяем заявления о совместимости с обычными серверами Xray и sing-box и публикуем сценарии, результаты и ограничения.
[Лаборатория rain-core](tool/rain_lab/README.md) проходит путь **импорт → разбор и применение в Core → TCP и UDP**.
Каждый выбранный узел должен вернуть точное тело HTTP и UDP-эхо. Затем адрес только этого узла заменяется
на закрытый loopback-порт: оба транспорта должны перестать работать. Обход прокси приводит к провалу проверки.

Аудит самих тестов обнаружил ошибку приложения: AnyTLS из sing-box JSON мог отправлять UDP напрямую,
хотя TCP шёл через прокси. Мы исправили импортёр и четыре строки отчёта, в которых вместо названного узла
проверялся первый в группе. В [прогоне от 5 декабря 2026 года](tool/rain_lab/RESULTS.md) прошли 26 рабочих
сценариев и 26 отрицательных контролей. Это короткие проверки через loopback с определёнными границами;
в отчёте исторические
внешние аудиты отделены от воспроизводимого покрытия.

- [Совместимость и ограничения](docs/ru/compatibility/README.md): протоколы, импорт и границы проверок.
- [Как повторить лабораторию](tool/rain_lab/README.md) и [результаты](tool/rain_lab/RESULTS.md).
- Это клиент на mihomo с совместимостью с Xray. Полное ядро Xray не встроено; поддерживаются не все его настройки.

## Для провайдеров

Ваш логотип, ваши объявления, ваши пользователи — на связи, а не в тикетах. Один заголовок `rainclash-config` в ответе
подписки указывает на манифест, и клиент показывает ваш логотип, цвета, фон и кнопку подключения, объявления и
уведомления о работах, ссылки на поддержку и продление, а также настройки, которые одобрит пользователь. Ни SDK, ни
своего приложения. Манифест собирается на [сайте](https://rainclash.app), подробности — в
[руководстве для провайдеров](docs/ru/providers/README.md).

## Ещё

- Ядро mihomo (Clash Meta): маршрутизация по правилам, группы прокси, тесты задержки, системный прокси и режим TUN.
- Ссылки Clash, INCY и Happ, обычные URI прокси и несколько форматов конфигов импортируются напрямую.
- Избранные серверы наверху каждой группы и цепочки, которые выводят на зарубежный выход через домашний вход.
- Профили по ссылке или из файла, со встроенным редактором, скриптами переопределения и своими правилами, прокси и
  группами.
- [Автомаршрутизация](docs/ru/auto-routing/README.md), пока в развитии: умные группы, которые переключают серверы по
  настроенной вами политике, и сценарии, которые меняют режим для каждой сети и отправляют выбранные сайты в свою группу.
- Соединения, запросы, DNS-запросы и логи в реальном времени; известные пути утечки DNS закрыты.
- Обновления внутри приложения с проверкой SHA-256; провайдер может раздавать подписанное зеркало релизов.
- Резервная копия и восстановление через WebDAV или локальный файл.
- Material You с поведением в духе Apple: динамические цвета, светлая и тёмная темы, плавные скругления, шторки с
  несколькими высотами и раскладка, которая подстраивается от телефона до компьютера.
- Android: плитка в быстрых настройках, прокси для отдельных приложений, системный kill switch, варианты значка и
  Android TV. Компьютер: меню в трее и глобальные горячие клавиши.

## Короткий обзор

<p align="center">
  <img alt="Обзор RainClash на компьютере" src="snapshots/tour-desktop.gif" width="100%">
  <br><sub>Компьютер: обычная подписка, затем Ember Line и Halo в оформлении своих провайдеров</sub>
</p>

<p align="center">
  <img alt="Обзор RainClash на телефоне" src="snapshots/tour-mobile.gif" width="300">
  <br><sub>То же на телефоне</sub>
</p>

Подписки, серверы и адреса на скриншотах выдуманы.

<details>
<summary><b>Больше скриншотов</b></summary>
<br>

<table>
  <tr>
    <td width="20%" align="center" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="snapshots/screens/mobile-dashboard-dark.webp"><img alt="Простой главный экран на телефоне" src="snapshots/screens/mobile-dashboard-light.webp"></picture><br><sub>Одна кнопка</sub></td>
    <td width="20%" align="center" valign="top"><img alt="Вкладка виджетов с объявлениями провайдера на телефоне" src="snapshots/screens/mobile-widgets-dark.webp"><br><sub>Объявления провайдера</sub></td>
    <td width="20%" align="center" valign="top"><img alt="Главный экран в оформлении провайдера на телефоне" src="snapshots/screens/mobile-branded-dark.webp"><br><sub>Клиент в цветах провайдера</sub></td>
    <td width="20%" align="center" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="snapshots/screens/mobile-profiles-dark.webp"><img alt="Подписки с трафиком и сроком на телефоне" src="snapshots/screens/mobile-profiles-light.webp"></picture><br><sub>Подписки как карты</sub></td>
    <td width="20%" align="center" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="snapshots/screens/mobile-proxies-dark.webp"><img alt="Избранное, цепочки и серверы с задержкой на телефоне" src="snapshots/screens/mobile-proxies-light.webp"></picture><br><sub>Избранное и цепочки</sub></td>
  </tr>
</table>

<table>
  <tr>
    <td width="50%" align="center" valign="top"><img alt="Главный экран в оформлении провайдера на компьютере" src="snapshots/screens/desktop-branded-dark.webp"><br><sub>Оформление провайдера на компьютере</sub></td>
    <td width="50%" align="center" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="snapshots/screens/desktop-profiles-dark.webp"><img alt="Подписки с трафиком и сроком на компьютере" src="snapshots/screens/desktop-profiles-light.webp"></picture><br><sub>Все подписки в одном месте</sub></td>
  </tr>
</table>

</details>

## Скачать

Последняя сборка — на [GitHub Releases](https://github.com/Hoxiee/RainClash/releases) и на
[сайте](https://rainclash.app). В каждом релизе есть файл `SHA256SUMS` для проверки загрузки.

| Платформа | Пакеты | Примечания |
| --- | --- | --- |
| Android 7 и новее | APK для `arm64-v8a`, `armeabi-v7a` и `x86_64` | Большинству телефонов нужен `arm64-v8a`. |
| Windows 10 и новее | Установщик (`-setup.exe`) или портативный `.zip`, для x64 и ARM64 | На Snapdragon и других ARM-ноутбуках берите ARM64. Сборки не подписаны, поэтому SmartScreen или Smart App Control могут предупредить или заблокировать запуск: в SmartScreen нажмите «Подробнее» → «Выполнить в любом случае». |
| macOS 12 и новее | DMG для Apple Silicon (`arm64`) и Intel (`amd64`) | Сборка не из App Store. Перед включением TUN переместите RainClash в `/Applications`: установщик отказывается от App Translocation. DMG может быть подписан Developer ID; без этого сертификата сборка подписывается self-signed или ad-hoc. При первом включении TUN — а также после обновления, меняющего встроенные Helper или Core (или исполняемый файл ad-hoc-сборки), — macOS один раз запросит пароль администратора для установки или обновления локального launchd Helper, поэтому нотаризация для TUN не нужна. Скачанная сборка всё равно блокируется Gatekeeper до «Всё равно открыть». На macOS 15 и новее «Открыть» в контекстном меню больше не обходит Gatekeeper: попробуйте открыть приложение один раз, затем зайдите в Системные настройки → Конфиденциальность и безопасность → «Всё равно открыть». |
| Linux | `.deb`, `.rpm` и `.pkg.tar.xz` для Arch, для x64 и ARM64; AppImage для x64 | См. примечание про трей ниже. |

<p>
  <a href="https://github.com/Hoxiee/RainClash/releases"><img alt="Get it on GitHub" src="snapshots/get-it-on-github.svg" height="56"></a>
</p>

У RainClash своё имя пакета и своя папка данных, поэтому он ставится рядом с FlClash и не трогает его.

**Значок в трее на Linux.** Пакет `.deb` сам ставит зависимости. С AppImage или `.rpm` установите библиотеку
AyatanaAppIndicator, чтобы значок в трее появился:

```bash
sudo apt-get install libayatana-appindicator3-1   # Debian и Ubuntu
sudo dnf install libayatana-appindicator-gtk3     # Fedora
```

**Компьютер без пользователя.** RainClash запускает ядро только после принятия дисклеймера. Где нажать некому, например в
контейнере, задайте в окружении приложения `FLCLASH_ACCEPT_DISCLAIMER=1`, чтобы принять его при первом запуске.

## Использование

**Импорт подписки по ссылке.** Ссылка такого вида импортирует подписку. Так же работают схемы `clash://` и
`clashmeta://`, ссылки импорта INCY и Happ и обычные URI прокси вроде `vless://` или `hysteria2://`.
[Сайт](https://rainclash.app) собирает такую ссылку из адреса подписки.

```text
rainclash://install-config?url=<URL-encoded ссылка на подписку>
```

**Управление ссылками.** `rainclash://connect`, `rainclash://disconnect` и `rainclash://toggle` переключают прокси;
остальные, включая ссылки для обмена профилем автомаршрутизации, перечислены в Инструменты › URL-схема.

**Автоматизация на Android.** Tasker, MacroDroid и похожие приложения могут включать, выключать и переключать прокси,
запуская activity с одним из этих действий:

```text
com.rainclash.action.START
com.rainclash.action.STOP
com.rainclash.action.TOGGLE
```

С компьютера то же самое работает через adb:

```bash
adb shell am start -a com.rainclash.action.TOGGLE
```

## Документация

[Сайт](https://rainclash.app) публикует документацию на русском и английском; её исходники лежат в
[`docs/`](docs/ru/README.md).

- [Автомаршрутизация](docs/ru/auto-routing/README.md): модель, профили, сценарии, условия и сборник рецептов.
- [Привязка сайтов](docs/ru/site-lock/README.md): как сайты закрепляются за серверами выхода и что может обеспечить
  каждая платформа.
- [Интеграция провайдера](docs/ru/providers/README.md) и [заголовки ответа](docs/ru/providers/headers.md): что провайдер
  подписки может сообщить приложению и как он оформляет клиент.

## Сборка из исходников

Нужны [Flutter](https://docs.flutter.dev/get-started/install) 3.47 (релизы собираются на 3.47.6),
[Go](https://go.dev/dl/) 1.27 и [Rust](https://rustup.rs/), установленный через rustup. Каждая платформа собирается на
своей системе, кроме Android, который собирается где угодно.

```bash
git clone --recursive https://github.com/Hoxiee/RainClash.git
cd RainClash
dart setup.dart android   # или windows, macos, linux
```

Скрипт подтягивает зависимости, генерирует код и в рамках сборки Flutter компилирует ядро на Go и библиотеки на Rust.
Пакеты появляются в `dist/`.

| Платформа | Что ещё нужно |
| --- | --- |
| Android | Android SDK с NDK. Добавьте `--arch arm64`, чтобы собрать один ABI. |
| Windows | GCC (MinGW-w64) для ядра и [Inno Setup](https://jrsoftware.org/isinfo.php) 6 для установщика. |
| macOS | Xcode и Node.js. Скрипт ставит `appdmg` через npm. TUN использует встроенный Helper; без Developer ID и Team ID приложение подписывается self-signed или ad-hoc и ставит Helper с одним запросом пароля администратора. |
| Linux | Debian или Ubuntu. Скрипт ставит пакеты для сборки через apt и скачивает `appimagetool`. |

Остальные параметры, например `--targets` для сборки только части форматов, — в `dart setup.dart --help`.
Скриншоты отрисованы из тестовых данных скриптом `tool/snapshots/render.sh`.

## Поддержка

Проще всего поддержать проект звездой репозитория. Релизы и новости — в [Telegram-канале](https://t.me/RainClashApp), вопросы и помощь
с настройкой — в [Telegram-чате](https://t.me/+YcBp-q29GIU5ODcy); ошибки и пожелания — в
[GitHub Issues](https://github.com/Hoxiee/RainClash/issues).

## Благодарности

RainClash существует благодаря работе этих проектов и их мейнтейнеров.

**Приложение**

- [FlClash](https://github.com/chen08209/FlClash) от [chen08209](https://github.com/chen08209) — приложение, на котором основан RainClash.
- [FlClashX](https://github.com/pluralplay/FlClashX) от [pluralplay](https://github.com/pluralplay) — клиент, с которого начался RainClash.
- [mihomo](https://github.com/MetaCubeX/mihomo) от [MetaCubeX](https://github.com/MetaCubeX) — прокси-ядро, на котором построено приложение. RainClash поставляется с [rain-core](https://github.com/Hoxiee/rain-core) — своим официальным ядром mihomo с патчами.
- [Koala Clash](https://github.com/coolcoala/koala-clash) от [coolcoala](https://github.com/coolcoala) — клиент, который познакомил меня с mihomo.

**Ядро**

- [ClashFest](https://github.com/Nemu-x/ClashFest) от [Nemu-x](https://github.com/Nemu-x) — из его патчей в ядро перенесены Xray-совместимость и диагностика; номера патчей сохранены.
- [Prizrak-Core](https://github.com/legiz-ru/Prizrak-Core) от [legiz-ru](https://github.com/legiz-ru) — оттуда пришли finalmask, отпечатки Firefox, XDRIVE, REALITY и конвертер Xray-ссылок.
- [veles](https://github.com/Rerowros/veles), [Citrus](https://github.com/getmikan/Citrus), [SlothClash](https://github.com/Nemu-x/SlothClash) и [Xray-core](https://github.com/XTLS/Xray-core) — источники отдельных патчей; разбор — в [CREDITS.md](https://github.com/Hoxiee/rain-core/blob/main/CREDITS.md).

**Remnawave** — лучшая панель для подписок, и мы её рекомендуем. RainClash плотно с ней интегрирован: понимает её заголовки подписки, HWID с `x-hwid` и страницу подписки, а для её правил ответа есть [готовое правило](docs/ru/providers/rollout.md#remnawave). При этом кода Remnawave в нём нет, тело подписки остаётся обычным mihomo, и с другими панелями всё работает так же.

Чужие заголовки RainClash читает как синонимы, а не переносит код: заголовки Happ, INCY, v2RayTun и [Karing](https://github.com/KaringX/karing), страницы подписки [3x-ui](https://github.com/MHSanaei/3x-ui) и [Marzban](https://github.com/Gozargah/Marzban).

RainClash поддерживается независимо. Названия других проектов используются только для описания происхождения, совместимости и зависимостей и не означают одобрения RainClash их авторами.

Полный список зависимостей и соответствующих лицензий находится в приложении и репозитории.

## Лицензия

RainClash распространяется под [лицензией GPL-3.0](LICENSE).
