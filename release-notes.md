## Caps Pulse Limit 1.2.0

Переделка [Caps Pulse](https://github.com/ilyamiskov/caps-pulse) под пятичасовой лимит Codex.

### Что показывает индикатор Caps Lock

- **не горит** — с лимитом всё нормально;
- **мигает** — пятичасовой лимит закончился;
- **горит ровно** — то же самое, спокойный режим.

### Как работает

- читает `account/rateLimits/read` у локального `codex app-server` из ChatGPT.app
  раз в 30–60 секунд;
- учитывает только окно 5 часов (`windowDurationMins == 300`);
- «закончился» — `usedPercent >= 100` и `resetsAt` ещё не наступило;
- не отслеживает агентов и не читает окна, Caps Lock не включает.

### Меню

Пункт **Codex limit** с процентом и временем сброса, кнопка Refresh, тест лампы
(8 секунд), настройки входа при логине, значка в Dock и в строке меню, горячая
клавиша. Обновления — из релизов этого форка: **Check for Updates** сравнивает
версию с последним релизом `sonnic93/caps-pulse`.

### Установка

Скачайте `Caps-Pulse-Limit.zip`, распакуйте, перенесите **Caps Pulse Limit.app**
в «Программы» и откройте. macOS может попросить подтвердить запуск:
«Системные настройки → Конфиденциальность и безопасность → Всё равно открыть».

Требования: Mac на Apple silicon, macOS 26+, ChatGPT.app с Codex (или `codex` в PATH).

### Сборка

```bash
./build.sh   # build/Caps Pulse Limit.app
```

Нужны только Command Line Tools (`swiftc`, `iconutil`).
