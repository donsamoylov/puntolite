<p align="center">
  <img src="Resources/icon.svg" width="128" alt="PuntoLite — offline grammar check, translation, rewrites and keyboard layout fixer for Mac">
</p>

<h1 align="center">PuntoLite</h1>

<p align="center">
  <b>Write it right, in the right language — free and offline.</b><br>
  Grammar check, translation and rewrites from a local AI model, a wrong-layout fixer <code>ghbdtn → привет</code> and an instant language switch for Mac.
</p>

<p align="center">
  <a href="../../releases/latest"><b>⬇️ Download PuntoLite.dmg</b></a>
  &nbsp;·&nbsp; <a href="https://donsamoylov.github.io/puntolite/">Website</a>
  &nbsp;·&nbsp; <a href="#русский">Русский</a>
</p>

<p align="center">
  🌐 <a href="https://donsamoylov.github.io/puntolite/">English</a> ·
  <a href="https://donsamoylov.github.io/puntolite/ru/">Русский</a> ·
  <a href="https://donsamoylov.github.io/puntolite/uk/">Українська</a> ·
  <a href="https://donsamoylov.github.io/puntolite/es/">Español</a> ·
  <a href="https://donsamoylov.github.io/puntolite/pt/">Português</a> ·
  <a href="https://donsamoylov.github.io/puntolite/de/">Deutsch</a> ·
  <a href="https://donsamoylov.github.io/puntolite/fr/">Français</a> ·
  <a href="https://donsamoylov.github.io/puntolite/it/">Italiano</a> ·
  <a href="https://donsamoylov.github.io/puntolite/pl/">Polski</a> ·
  <a href="https://donsamoylov.github.io/puntolite/tr/">Türkçe</a> ·
  <a href="https://donsamoylov.github.io/puntolite/ja/">日本語</a> ·
  <a href="https://donsamoylov.github.io/puntolite/ko/">한국어</a> ·
  <a href="https://donsamoylov.github.io/puntolite/zh/">简体中文</a>
</p>

---

## Offline Grammarly alternative + keyboard layout fixer for Mac

PuntoLite is a tiny free menu bar app for macOS:

1. **AI Check / Rephrase — ⌃⌥.** Select text in any app and tap **Control + Option**: mistakes are underlined, a fix is ready (click any change to undo it), plus three rewrites — **natural, formal, casual** — or a **Translate** tab (← →) with translations into every language of your keyboards except the text's own (add or remove languages in PuntoLite menu → Translation languages). The chosen tab is remembered and only it is computed. English and Russian. Runs on a **local Qwen3.5 9B model** — nothing leaves your Mac. Off by default; the 5.7 GB model downloads only when you turn it on and is removed when you turn it off or delete the app.
2. **Wrong layout fixer — ⌥.** Typed in the wrong keyboard layout? `ghbdtn` → `привет`, `руддщ` → `hello`. **⌥ Space** converts only the last word.
3. **Instant language switch — Fn (🌐).** macOS deliberately delays the input source switch key, so the first letters come out in the old language. PuntoLite removes the delay for **any language pair**, and it keeps working even when the app is closed.

<p align="center">
  <img src="docs/ai-check-en.jpg" width="760" alt="Offline grammar checker for Mac: spelling fix and natural, formal, casual rewrites with a local LLM">
</p>
<p align="center">
  <img src="docs/features-en.jpg" width="760" alt="Mac keyboard layout fixer and instant input source switch with the Globe key">
</p>

- ✅ Grammar, spelling and punctuation check + rephrasing, fully offline
- ✅ Wrong-layout fixer for Russian ⇄ English
- ✅ Instant input source switching with the Globe / Fn key
- ✅ Free, open source, no account, no subscription
- ✅ Apple Silicon & Intel, macOS 13 Ventura and later

### Install

1. [Download **PuntoLite.dmg**](../../releases/latest), open it and drag PuntoLite to **Applications**.
2. Remove the macOS quarantine flag (the app is free and not notarized by Apple). Open **Terminal** and run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/PuntoLite.app
   ```
   Or, without Terminal: launch PuntoLite, then **System Settings → Privacy & Security → Open Anyway**.
3. Launch PuntoLite. You'll see **"Language switch key fixed"**.
4. For ⌥ and ⌃⌥, allow **Privacy & Security → Accessibility → PuntoLite**.
5. Want AI Check? PuntoLite menu → check **AI Check / Rephrase**.

**"PuntoLite is damaged and can't be opened"?** Run the `xattr` command from step 2 and launch it again.

**Privacy.** Your text never leaves your Mac. Once a day PuntoLite sends anonymous usage stats (version, macOS, languages, which features are on; no text, no identifiers) — turn off in the menu: **Anonymous usage stats**.

**Want the Fn key back?** PuntoLite menu → uncheck **Instant language switch**.

<sub>offline grammarly alternative mac, local grammar checker, ai rephrase tool mac, offline translator mac, russian english translation offline, paraphrasing tool offline, rewrite text formal casual, spell check mac offline, local llm mac app, qwen grammar, mac keyboard language switch delay, macos input source switch lag, globe key language switch slow, fn key change language mac, keyboard layout switcher macos, punto switcher mac alternative</sub>

---

<a id="русский"></a>

# Русский

## Что умеет

| # | Функция | Клавиши | Что делает |
|---|---|---|---|
| 1 | **AI Check / Rephrase** — проверка и перефразирование | **⌃⌥** (Control + Option) | Выделили текст в любом приложении — ошибки подчёркнуты, рядом готовое исправление и три перефраза: **«Нативно», «Формально», «Неформально»** — или вкладка **«Перевод»** сразу на все ваши языки. Русский и английский. Нейросеть работает прямо на Mac, текст никуда не уходит |
| 2 | **Исправление раскладки** | **⌥** (Option) | `ghbdtn` → `привет`, `руддщ` → `hello`. Без выделения находит и чинит только слова, набранные не в той раскладке |
| 3 | **Только последнее слово** | **⌥ Пробел** | Конвертирует одно слово перед курсором |
| 4 | **Смена языка без задержки** | **Fn (🌐)** | Убирает системную задержку macOS: язык меняется с первого нажатия, первые буквы не теряются. Любые языки |

### 1. AI Check / Rephrase — как Grammarly, только офлайн и с русским

Выделите текст в Telegram, Slack, почте, браузере, Notes — где угодно — и нажмите и отпустите **Control + Option**. Ничего не выделено — PuntoLite возьмёт текст перед курсором (до 1500 символов, с начала предложения) и заменит именно его:

- **ошибки подчёркнуты красным** — орфография, пунктуация, грамматика;
- **исправление** ниже: правки зелёным, клик по правке — отменить её или вернуть;
- **три перефраза**: «Нативно» — как сказал бы носитель, «Формально» — для начальника и клиентов, «Неформально» — расслабленно, как в чате с друзьями;
- регистр и точку в конце не навязывает: написали с маленькой — с маленькой и останется;
- **вкладки «Исправление», «Перевод» и «Перефраз»** (**← →**): перевод — списком, на все языки ваших раскладок, кроме языка самого текста. В меню PuntoLite → «Языки перевода» можно добавить ещё (немецкий, французский, испанский, китайский…) или убрать лишние. Выбранная вкладка запоминается, и модель считает только её — так быстрее;
- **↩** — заменить выделенное (если текст не в поле ввода — скопировать), **1–3** — вставить перефраз, **Tab / ↑↓** — выбрать, значок справа — скопировать, **Esc** — закрыть.

Работает на локальной модели **Qwen3.5 9B** (llama.cpp). Функция выключена по умолчанию: поставьте галочку в меню PuntoLite → «AI Check / Rephrase», и PuntoLite один раз скачает модель (5,7 ГБ). Снимете галочку или удалите приложение — модель удалится. Лучше всего на Apple Silicon (M1 и новее).

<p align="center">
  <img src="docs/ai-check-en.jpg" width="760" alt="PuntoLite AI Check in English: grammar and spelling fix plus natural, formal and casual rewrites">
</p>

### 2–4. Раскладка и смена языка

<p align="center">
  <img src="docs/features-ru.jpg" width="760" alt="Исправление раскладки на Mac: ghbdtn → привет по Option, последнее слово по Option + Пробел, мгновенная смена языка по Fn">
</p>

**Исправление раскладки по Option** (по всем вашим раскладкам: русская, английская, украинская…):
- **выделили текст** → он конвертируется в другую раскладку;
- **ничего не выделено** → PuntoLite находит в тексте до курсора слова, набранные не в той раскладке, и исправляет только их;
- **нажали ⌥ ещё раз** → те же слова уходят в следующую раскладку по кругу, а после последней возвращаются как было;
- нажали ещё раз → всё вернулось как было;
- **Option + Пробел** → только последнее слово перед курсором (до пробела, точки, скобки и т.п.).

**Смена языка без задержки.** Нажимаете 🌐 / Fn, начинаете печатать — а первые буквы уходят на старом языке? Это не поломка: macOS специально притормаживает кнопку смены языка. PuntoLite убирает задержку — язык меняется сразу, с первого нажатия, для любых языков, и продолжает работать, даже когда приложение закрыто. Это переключатель «Мгновенная смена языка» в меню: выключите — вернётся стандартное поведение macOS.

Бесплатная альтернатива **Punto Switcher** (больше не поддерживается на Mac) и **Grammarly** с русским языком. Открытый код, без аккаунтов и подписок.

### Установка

1. [Скачайте **PuntoLite.dmg**](../../releases/latest), откройте и перетащите PuntoLite в «Программы».
2. Снимите блокировку macOS. Приложение бесплатное и не подписано в Apple, поэтому система помечает его как «загруженное из интернета». Откройте **Терминал** и выполните:
   ```bash
   xattr -dr com.apple.quarantine /Applications/PuntoLite.app
   ```
   Альтернатива без Терминала: запустите PuntoLite, затем **Системные настройки → Конфиденциальность и безопасность → внизу «Всё равно открыть»**.
3. Запустите PuntoLite. Появится сообщение «Кнопка смены языка перенастроена».
4. Для ⌥ и ⌃⌥ разрешите доступ: **Конфиденциальность и безопасность → Универсальный доступ → PuntoLite** (в меню будет подсказка). Если нужна только быстрая смена языка, этот шаг не нужен.
5. Хотите AI Check — меню PuntoLite → галочка «AI Check / Rephrase».

PuntoLite живёт в строке меню (значок с двумя облачками), не занимает место в Dock, запускается вместе с Mac и обновляется сам.

### Вопросы

**Это правда офлайн? Мой текст куда-то отправляется?** Нет. Модель скачивается один раз и работает на вашем Mac. В интернет PuntoLite ходит только за обновлениями и за самой моделью. Ещё раз в день отправляется анонимная статистика (версия, macOS, языки и какие функции включены, без текста и идентификаторов) — отключается в меню «Анонимная статистика».

**Сколько места и памяти нужно для AI Check?** Модель — 5,7 ГБ на диске; комфортно на Mac с 16 ГБ памяти. Модель лежит в `~/Library/Application Support/LocalLLM` — её могут использовать и другие приложения.

**macOS пишет «PuntoLite повреждён» или «не удаётся проверить разработчика».** Выполните команду из шага 2 и запустите снова.

**Apple Silicon (M1–M4) и Intel?** Да, одна сборка. Нужна macOS 13 Ventura или новее. AI Check быстрее всего на Apple Silicon.

**Fn+стрелки, Fn+F1–F12 работают?** Пока включена «Мгновенная смена языка» — нет, кнопка Fn отдана под смену языка. Снимите галочку в меню — всё вернётся как было.

**Платно?** Нет, бесплатно и с открытым кодом.

<sub>punto switcher для mac, аналог punto switcher, caramba switcher альтернатива, исправить раскладку, ghbdtn привет, grammarly для русского языка, проверка орфографии mac, проверка пунктуации онлайн без интернета, перефразировать текст, переводчик офлайн mac, перевод с русского на английский без интернета, рерайт текста нейросеть, переписать текст формально, исправить ошибки в тексте, локальная нейросеть mac, qwen mac, переключение раскладки mac, не переключается язык на макбуке, задержка смены языка macos, язык переключается не с первого раза, кнопка глобус fn смена языка</sub>

---

<sub>PuntoLite — независимый проект, не связан с ООО «Яндекс» и Grammarly Inc. Punto Switcher и Grammarly — товарные знаки их правообладателей, упоминаются только для сравнения. / PuntoLite is an independent project, not affiliated with Yandex or Grammarly Inc.; Punto Switcher and Grammarly are trademarks of their respective owners.</sub>

## Для разработчиков / For developers

- Landing: https://donsamoylov.github.io/puntolite/ — generated: edit `site/template.html` and `site/i18n/<lang>.json`, then run `python3 site/build.py` (writes `docs/`, GitHub Pages from main /docs).
- Release: **Actions → Release → Run workflow** → version number. Build, DMG and GitHub release are automatic.
- Local build: `bash scripts/build.sh --package` (Xcode Command Line Tools).
- Stable signing so Accessibility access survives updates: `bash scripts/make-cert.sh`, then add the two secrets it prints in Settings → Secrets → Actions.
- How it works: the Fn key is remapped to F18 via `hidutil` (kept by a LaunchAgent), and F18 is the system shortcut for "Select the previous input source". Layout fixing uses CGEventTap + Accessibility API + NSSpellChecker.
