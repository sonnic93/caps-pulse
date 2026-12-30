# Caps Pulse Limit

Форк [ilyamiskov/caps-pulse](https://github.com/ilyamiskov/caps-pulse) → [sonnic93/caps-pulse](https://github.com/sonnic93/caps-pulse).
Переделка под одну задачу: индикатор Caps Lock показывает состояние **пятичасового лимита Codex**.

| Индикатор | Что это значит |
|---|---|
| не горит | всё нормально, в лимите есть место |
| мигает (две короткие вспышки, пауза, повтор) | пятичасовой лимит закончился |
| горит ровно | то же самое, спокойный режим |

Это намеренно не как в оригинале: у оригинала лампа пульсирует, пока агент думает,
и мигает, когда агент закончил. Здесь агенты не отслеживаются вообще — только лимит.

## Форк и обновления

Проект живёт в форке **[sonnic93/caps-pulse](https://github.com/sonnic93/caps-pulse)**,
ветка по умолчанию — `limit`. Обновления идут из его релизов, а не из upstream:

- `Updates.repository = "sonnic93/caps-pulse"` (см. `Sources/Updates.swift`): на GitHub
  смотрятся `releases/latest`, страница релизов и changelog этого форка;
- «Check for Updates» сравнивает `CFBundleShortVersionString` с последним тегом
  релиза (`v1.2.0` → `1.2.0`): версия выше — предложит скачать, равная — «You’re
  up to date», нет релиза или сети — «Couldn’t check»;
- автообновление — при запуске и раз в сутки (переключатель «Automatically check
  for updates» в меню, по умолчанию включён);
- upstream-релизы больше не упоминаются: установленный upstream заменил бы лампу
  обратно на пульс агентов.

### Как выпустить новую версию

```bash
# 1. поднять версию в build.sh (CFBundleShortVersionString, CFBundleVersion)
# 2. собрать и упаковать
./build.sh
ditto -c -k --keepParent "build/Caps Pulse Limit.app" build/Caps-Pulse-Limit.zip
# 3. закоммитить, залить и создать релиз
git push origin limit
gh release create v1.2.1 build/Caps-Pulse-Limit.zip --title "Caps Pulse Limit 1.2.1" \
  --notes "…" --target limit
```

После выхода тега `v1.2.1` приложение на этом Mac само предложит обновиться:
алерт «A new version is available!» с кнопкой Download (открывает страницу релиза).

## Как это работает

- Раз в 30 секунд (пока лимит исчерпан) или раз в 60 секунд (пока есть место) приложение
  запускает локальный `codex app-server` из ChatGPT.app, спрашивает
  `account/rateLimits/read` и сразу закрывает его. Никаких постоянных демонов.
- Смотрится только `rateLimits.primary`, окно **5 часов** (`windowDurationMins == 300`).
  Недельное окно (`secondary`) не трогаем.
- «Лимит закончился» = `usedPercent >= 100` и время сброса ещё не наступило
  (`resetsAt` в будущем). Как только оно прошло — индикатор гаснет.
- Если прочитать не удалось (нет Codex, нет сети, поменялся протокол) — лампа
  остаётся в последнем известном состоянии, а меню показывает «Couldn’t read…».
- Caps Lock при этом не включается: используется тот же пассивный IOHID-клиент и
  свойство `HIDCapsLockLED`, что и в оригинале.

## Меню

- **Codex limit**: `100% used`, время сброса, кнопка **Refresh**, легенда лампы.
- **General**: вход при логине, значок в Dock, значок в строке меню, горячая клавиша
  (по умолчанию `⌃⌥L` — при скрытом значке она его возвращает, а не выключает лампу).
- **Light → Test**: 8 секунд показывает «Blinking» или «On» вручную.
- **Updates**: версия и «Check for Updates» (сравнение с релизами форка),
  переключатель автоматической проверки.

## Сборка и проверка

```bash
./build.sh                      # build/Caps Pulse Limit.app
./build-test.sh /путь/к/скрипту # QA-копия, читающая лимит из скрипта
"build/Caps Pulse Limit.app/Contents/MacOS/CapsPulse" --self-test
```

`--self-test` печатает: какой `codex` найден, результат чтения лимита и последний
релиз форка (`latest release: 1.2.0, newer than 1.2.0: false`).

Нужны только Command Line Tools: `swiftc` + `iconutil`, без Xcode.
Из-за этого в коде нет `@State` (макрос SwiftUI), а `@MainActor` снят — вместо них
обычные объекты и основной поток.

## Отличия от оригинала

Файлы `AgentWatcher.swift`, `AgentTracker.swift`, `TerminalAgents.swift`,
`SetupView.swift` удалены. Добавлены `CodexLimit.swift` (чтение лимита через
`codex app-server`) и `LimitMonitor.swift` (опрос и состояние). `Light.swift`
упрощён до двух режимов без пульса. `AppDelegate.swift` и `PanelView.swift`
переписаны под лимит.

## Предупреждения

- Протокол `codex app-server` — экспериментальный (`[experimental]` в справке).
  Если Codex его поменяет, приложение просто перестанет видеть лимит.
- Исходный код Caps Pulse лицензирован «all rights reserved»: его можно читать и
  запускать, но не распространять и не переиспользовать. Форк на GitHub нужен для
  личных обновлений и не делает код открытым.
- Контроль светодиода — недокументированный API IOKit; обновление macOS может его сломать.

## Проверено на этом Mac (30.12.2026)

- `--self-test`: лимит читается из ChatGPT.app (`100% used`, сброс 15:25),
  последний релиз форка `1.2.0` распознан, «newer» = false.
- С реальным лимитом индикатор мигает (паттерн снят опросом `HIDCapsLockLED`).
- С подменённым лимитом 40% индикатор не горит (QA-сборка, `build-test.sh`).
- Меню открывается: «Five-hour limit — 100% used, resets at 15:25».
- Значок в строке меню и в Dock — из переделанной сборки; оригинальный `.icon`
  требует `actool` из Xcode, которого здесь нет, поэтому нарисована простая
  иконка: тёмный квадрат с зелёной точкой.
