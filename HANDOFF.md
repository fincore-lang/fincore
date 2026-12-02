# FinCore — Handoff & Productivity Roadmap (`v0.15.1` → `v0.16+`)

> Работен документ за обсъждане в дълбочина (точка по точка) на всичко, което ще направи **FinCore** драстично по-продуктивен както за **хора**, така и за **AI агенти**, без компромис със седемте принципа от [`VISION.md`](VISION.md) (Layer-2 totality, zero-GC, zero ambient authority, bit-for-bit 3-stage self-hosting).

## Текуща отправна точка (завършено)
- `finc` v0.15.1: **24 ациклични пакета** (~69.4k LOC), **98.7% Layer-2 Total** (`1,442 / 1,461` функции, `2,692` статично доказани bounds проверки).
- **6 `pure` ядрови пакета** (`version`, `pool`, `syntax`, `types`, `analysis`, `mir`) + 4 пакета без `Globals` (`cli`, `cmd/init`, `cmd/fmt`, `cmd/parse`).
- **Единен типизиран MIR** (`compiler/mir`, `package mir pure` + `EvalVM`) интегриран във **всички 6 бекенда** (`x86_64`, `wasm32`, `thumb`, `avr`, `wgsl`, `spirv`) с cross-target диференциални тестове и верифициран `finc2 == finc3` (`stage2.s == stage3.s`).
- **20/20 `std/*` тестови пакета** + всички **11 екосистемни репота** с общ CI и тестове.

---

## Категория A — Самодостатъчен компилатор и дистрибуция (край на `FINCROOT`/`FINCORE_ROOT`)

### A1. Embed на `runtime/{linux,windows}_amd64/*.s` в `bin/finc`
- **Статус:** `[x] завършено` (`compiler/bundle/bundle.fc`, `scripts/pack_bundle.sh`, `compiler/cmd/build/build.fc`) | **Сложност:** `S`
- **Проблем:** В `compiler/cmd/build/build.fc` компилаторът чете 10 runtime асемблер файла (`176 KiB` Linux + `84 KiB` Windows = `260 KiB`) от диска през `FINCORE_ROOT`. Ако копираш само `bin/finc` на друго място (напр. `/usr/local/bin/finc` или Docker image), `finc build` гърми с `ErrNotFound`.
- **Предложение:** Използване на вградения `embedBytes(...)` за 10-те `.s` файла в `compiler/cmd/build` (или отделен `compiler/rtdata` `pure` пакет). При компилация се ползват embed-натите байтове по подразбиране; `FINCORE_ROOT` остава **само опционален dev-override** при разработка на самия runtime.
- **Отворени въпроси:**
  1. Трябва ли `embedBytes` да чете от `../../runtime/...` (проверка на относителни пътища и сигурност в `sema/embed.fc`)?
  2. Какво става с `bootstrap/seed/finc_seed.s.gz` — ще порасне с ~260 KiB некомпресирано (~50 KiB `.gz`)?
  3. Предпочитан приоритет: **embed default + `FINCORE_ROOT` override** или **`FINCORE_ROOT` first + embed fallback**?

### A2. Embed на стандартната библиотека `std/*` в `bin/finc`
- **Статус:** `[x] завършено` (`compiler/bundle/bundle.fc`, `compiler/sema/resolve.fc`, `Makefile`, `ci.yml`) | **Сложност:** `M`
- **Проблем:** `compiler/sema/resolve.fc` чете `std/*` (`776 KiB`, 44 пакета) от `FINCROOT` / `FINCORE_ROOT`. Дори след A1, всеки проект с `import "std/http"` или `import "std/testing"` пак ще иска директорията `std/` на диска.
- **Предложение:** Генериран или декларативен индекс на всички `std/*/*.fc` файлове (без `*_test.fc`), embed-нат в `bin/finc` (около `~600 KiB` суров текст или компресиран/raw `.rodata` архив). `sema/resolve.fc` зарежда `"std/..."` директно от паметта без `FS` четене.
- **Ефект върху `FINCROOT`/`FINCORE_ROOT`:** Стават **напълно излишни за всички крайни потребители и CI**! Единствен файл `finc` (или `finc.exe` за Windows) компилира произволен проект на всяка машина без инсталатор, без env променливи, без външни файлове. `FINCROOT` остава само за dev-override на локален `std/` при хакване по компилатора.
- **Отворени въпроси:**
  1. Дали `finc` да embed-ва `std/*` като прост статичен списък от `(path, embedBytes)` или един пакетиран виртуален архив (напр. прост `u32 len + path + u32 len + content`)?
  2. Как поддържаме синхронизацията при добавяне на нов файл в `std/` (CI проверка, че всеки не-тестов файл в `std/` присъства в embed таблицата)?
  3. Какво се случва с `go-to-definition` в `finc lsp` за `std/*` (виртуален URI или екстрактване в кеш)?

### A3. Унифициране на `FINCROOT` и `FINCORE_ROOT` (ако останат като dev-override)
- **Статус:** `[x] завършено` (пенсионирани изцяло; единен dev-override само чрез `FINC_DEV_ROOT`) | **Сложност:** `S`
- **Проблем:** В момента `sema/resolve.fc` проверява `FINCROOT` после `FINCORE_ROOT`, а `cmd/build/build.fc` проверява **само** `FINCORE_ROOT`! В `Makefile` навсякъде се задават и двете (`FINCROOT=... FINCORE_ROOT=...`).
- **Предложение:** Една обща функция (или една променлива `FINC_DEV_ROOT`, с fallback за `FINCROOT`/`FINCORE_ROOT`), която важи еднакво за `std/` и `runtime/`.

### A4. Pre-built release артефакти (`finc-linux-amd64`, `finc-windows-amd64.exe`) + `finc version --full`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** В 11-те екосистемни CI workflow-а всеки път клонираме `fincore` и билдваме компилатора от seed.
- **Предложение:** След A1+A2 `finc` е единичен ~2–3 MB файл без зависимости — може да се пуска директно в GitHub Releases и да се сваля за 1 секунда в CI на всички екосистемни репота. `finc version --full` показва версия, таргети, embed-нат stdlib/runtime хеш.

---

## Категория B — Диагностики, Stack Traces и Developer Experience (DX)

### B1. Богати компилаторни диагностики (сорс ред, `^~~~`, имена на символи, типове, `did you mean`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** Текущи грешки като:
  - `error[E2001]: undefined identifier` (не казва **кой** идентификатор!)
  - `error[E2001]: undefined symbol in imported package` (не казва нито пакета, нито символа!)
  - `error[E2002]: type mismatch` (не казва `got u32, want i64`!)
  - `error[E5004]: ...` (не казва **коя** променлива/функция нарушава `pure`!)
- **Предложение:**
  - `pool.Diag` да поддържа структурирани аргументи или форматиран текст (`AddDiagFmt`), плюс рендиране в `cli/diag_io.fc` на **реда от файла + `^~~~` caret** + **Levenshtein ≤ 2 `did you mean ...?`** при `E2001`.
  - В `--json` режим да включва `expected`, `found`, `symbol`, `suggestion`, `span_end`, `fix_hint` — директно машинно-четимо за AI агенти и LSP quick-fixes.
- **Полза:** Намалява с 50–70% итерациите и на хора, и на агенти.

### B2. Runtime `panic` с файл, ред, функция и граници (`index 5 out of range [0..4]`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** В момента bounds panic печата само `panic: index/slice out of range` без никаква локация. При голям тест (като `compiler/codegen`) намирането на реда изисква бинарно търсене или `gdb`.
- **Предложение:**
  - Подаване на `(fileID, line, index, len)` към `_fc_rt_panic_bounds` (или компактна PC → `file:line` таблица в `.rodata`, споделена с DWARF `-g`).
  - Разпечатване на кратък stack unwind (walking `%rbp` веригата — вече имаме `%rbp` frame pointers във всяка функция!).

### B3. Предупреждения (`Warning` ниво в `pool.Diag`) vs фатални грешки
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** Някои проверки (напр. неизползвана частна функция `E2016`, голям stack frame на host, deprecated API) или са твърда грешка, или въобще ги няма. При писане на тестове/прототипи `E2016` понякога пречи, а в CI трябва да е строго.
- **Предложение:** `DiagSeverity` (`Error` / `Warning` / `Note`) + флаг `--deny-warnings` за CI и прикрепяне на `Note:` редове към грешките (напр. `note: declared here at foo.fc:42`).

### B4. Compile-time Stack-Frame Guard на Host (x86-64 / Win64)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** В тази сесия видяхме как функция с 43 MiB stack frame се компилира тихо и гърми със segfault на Linux (8 MiB стек) и Windows (1 MiB стек).
- **Предложение:** `analysis/mem.fc` вече изчислява точния WCSE стек за всяка функция! Добавяне на диагностика (`E3015` или warning) когато единична функция или WCSE call-tree на host надвишава праг (напр. `512 KiB` default, конфигурируем с `--max-stack=...`), с подсказка да се премести в `.bss`/arena/pointer.

### B5. По-информативни грешки за `E4002` (Layer-2 Totality)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** Когато даден `for` цикъл не мине T1–T3, потребителят вижда само, че функцията изисква `with Div`, без обяснение **кой точно цикъл** и **защо** (напр. `loop variable 'i' is modified inside body`, или `no decreasing measure on cycle A -> B -> A`).
- **Предложение:** Точна причина и списък на функциите в SCC цикъла при рекурсия + примерна подсказка (`add decreases(N - i)` или `with Div`).

---

## Категория C — Ергономия на езика и типовата система

### C1. C-style / Discriminated `enum` с експлицитни стойности (`type WasmOp enum u8 { ... = 0x20 }`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** В целия компилатор и в драйверите (`avr`, `rp2040`, `vulkan`, `spirv`, `wasm`, `mir`) има хиляди редове `const ( OpX u8 = 1 ... )` без типобезопасност и без `match` exhaustiveness (`E2012`).
- **Предложение:** Разширяване на `enum` с опционален базов целочислен тип и числови стойности:
  ```go
  type SpvOp enum u32 {
      Nop  = 0
      IAdd = 128
      FAdd = 129
  }
  ```
  - Позволява `u32(op)` (explicit cast) и запазва `E2012` exhaustiveness при `match`.
  - Без промяна за алгебричните `enum` с payload (които си остават както досега).
- **Отворени въпроси:** Позволяваме ли `iota` вътре в `enum u8`? Позволяваме ли `<`/`<=` сравнения за подредени enum-и или само `==`/`!=` + `u8(x)`?

### C2. Миграция на MIR / вътрешните тагове на компилатора към `enum`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** `mir.Op*`, `mir.Bin*`, `mir.Un*`, `syntax.NK*`, `syntax.TK*`, `types.TKind*` са сурови `u8`, така че липсващ случай в някой бекенд не се хваща статично.
- **Предложение:** Започвайки от `compiler/mir` (`Opcode`, `BinOp`, `UnaryOp`), да преминем към истински `enum` + `match` във всички 6 бекенда и `EvalVM`.

### C3. Raw Multi-Line Strings (`` `...` ``)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** В тестове, SQL заявки, WGSL/HTML шаблони и JSON фикстури писането на 40 реда `"line\n" +` е бавно, грозно и податливо на грешки с кавички и `\n`.
- **Предложение:** Go-стил backtick raw string литерали `` `...` `` в `syntax/lexer.fc` (без escape sequences, запазват новите редове; компилират се идентично с обикновен `NKStrLit`).

### C4. `for i, v := range xs` / `for i := range n` (Layer-2 Total by construction!)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** Почти всеки цикъл във FinCore е `for i := usize(0); i < len(xs); i++` с `v := xs[i]`, което добавя визуален шум и излишни `usize`/`u32` кастове.
- **Предложение:**
  - `for i := range n { ... }` (0..n-1, автоматично Layer-2 Total T1!)
  - `for i, v := range sliceOrArr { ... }` и `for _, v := range sliceOrArr { ... }` (автоматично доказан bounds check `i < len(s)` -> 0 runtime bounds checks!)
  - `for i, b := range strBytes(s)` / `string`
- **Бонус:** Понижава се **директно в MIR** на едно място (`compiler/mir/lower.fc`) за всички 6 бекенда!

### C5. По-малко шум при целочислени индекси и малки типове
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** В кода постоянно пишем `arr[usize(id)]`, `for i := u32(0); i < n; i++`, `i64(a) + i64(b)` заради стриктното разделение `u16`/`u32`/`u64`/`usize`.
- **Предложение (за обсъждане):**
  - Без да нарушаваме липсата на тихо загубване на данни (no implicit narrowing):
    - Индексиране `a[i]` да приема всеки беззнаков целочислен тип (`u8`, `u16`, `u32`, `usize`) без нужда от `usize(i)` (или поне да се провери какво вече позволява `sema/check.fc` — в момента `a[u16]` работи на места, но не навсякъде, напр. в `slice[lo:hi]` и `len()` сравнения).
    - Разширяване на typed untyped-const inference (напр. `i < len(arr)` когато `i` е `u32` и `arr` е `[64]T` с константна дължина).

### C6. `const` методи (`func (s const *State) Foo()`) и read-only проекции
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** При премахването на `Globals` в `pool`/`syntax`/`types` и паралелизацията с `NewParScope` (`E3010`), `const *State` receiver-ите работят чудесно, но когато типът има вътрешен кеш (като `types.State.LayoutOf`) или искаме компилаторът да гарантира read-only достъп, трябва ясна ергономия.
- **Предложение:** Проверка на всички edge-cases при `const *T` методи, auto-borrow на `*T` -> `const *T` при извикване на read-only методи, и преглед на `const []T` съвместимостта в `std/bytes`/`std/strings`/`pool`.

### C7. Дефолтни/именувани полета и struct update syntax / tuple destructuring в `match`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** При големи структури или `match` върху два enum-а (напр. `(a, b)`) често се правят вложени `if`/`match`.
- **Предложение:** `match a, b { ... }` или tuple pattern matching, плюс преглед на `if let` / `if Opt.Some(v) := expr { ... }` ергономия за `Option[T]` / `Result[T, E]`.

### C8. Константни изрази с `comptime` функции в размери на масиви и `const` декларации
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** Понякога искаме `const N = nextPow2(MaxItems)` или `var buf [alignUp(Size, 16)]byte`.
- **Предложение:** По-ясна поддръжка и документация на `comptime` изчисления в `const` и типови позиции (`[comptimeExpr]T`), с добри грешки при надвишаване на fuel.

---

## Категория D — Модули, Workspaces и мулти-репо екосистема

### D1. `replace` директива в `finc.mod` и `finc.work` (Workspace режим)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** В 12-репо стека (`tetris` -> `vulkan`, `window`, `avr`; `streams` -> `kafka` -> `protobuf`) при локална разработка не можеш да тестваш не-тагнати промени в зависимост без ръчно да копираш в `FINC_MOD_CACHE`.
- **Предложение:**
  - В `finc.mod`: `replace github.com/fincore-lang/vulkan => ../vulkan`
  - Опционално `finc.work` в корена на workspace (`~/dev/fincore-lang/finc.work`): `use ( ./fincore ./avr ./vulkan ./window ./tetris ... )` — автоматично резолвва всички локални модули без да пипаш `finc.mod` / `finc.lock`!

### D2. `finc mod tidy` / `finc mod verify` / `finc get --offline`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** Ръчното поддържане на `finc.lock` и проверката на SHA-256 хешовете е досадно, а в sandbox/offline среди `finc get` няма ясен offline режим.
- **Предложение:**
  - `finc mod verify` — проверява всички SHA-256 суми в `finc.lock` спрямо кеша.
  - `finc mod tidy` — почиства неизползвани зависимости и обновява `finc.lock`.
  - Ясна грешка при липсващ модул в кеша (точният път и очакваната версия).

### D3. Инкрементално компилиране и кеш на обектни единици (`~/.cache/finc`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `L`
- **Проблем:** При големи проекти (`compiler/` ~69k LOC) всеки `finc test` или `finc build` прекомпилира всички 24 пакета от нулата (макар и да е бързо ~1.5s, с разрастването ще стане 5–10s).
- **Предложение:** Кеш по `(package source hash + dep hashes + target + defines)` на ниво MIR/обект, за да се прекомпилират само променените пакети.

### D4. Стандартизиране на `finc.mod` + `Makefile` шаблони през `finc init`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** Новите проекти нямат готов CI workflow и тестов скелет.
- **Предложение:** `finc init --template=lib|cli|avr|rp2040|web` генерира `finc.mod`, базов `.fc`, `*_test.fc` и `.github/workflows/ci.yml`.

---

## Категория E — Тестване, Fuzzing, Benchmarking и Симулация

### E1. `finc test ./...` и `finc test -run <substr>` и `finc test -json`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:**
  - Не можеш да пуснеш всички тестове в репо с една команда (`finc test ./...`).
  - Не можеш да пуснеш само 1 бавен или падащ тест (`finc test -run TestMIRCrossTarget ./compiler/codegen`).
  - AI агентите и IDE-тата парсват текстов stdout вместо структуриран JSON.
- **Предложение:** Добавяне на `./...` пакетно разгръщане (за `test`, `check`, `fmt`), `-run` филтър (генериран в тест runner-а), и `-json` (NDJSON events per test: start/pass/fail/duration/message).

### E2. По-богат `std/testing` (форматирани assert-и, subtests, `Skip`, `Log`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** `std/testing` има само 6 метода (`Assert`, `AssertEqInt`, `AssertEqUint`, `AssertEqStr`, `AssertNil`, `Error`). Липсват `AssertNotNil`, `AssertEqBool`, `AssertEqBytes`, `AssertContains`, `Errorf(fmt, ...)`, `Skip(msg)`, `Log(msg)`.
- **Предложение:** Разширяване на `std/testing/testing.fc` (остава 100% `pure` / Layer-2 Total, zero-GC) + показване на hex diff при `AssertEqBytes`.

### E3. Вграден `finc bench` (`func Bench*(b *testing.B)`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** Няма стандартен начин за измерване на ns/op и следене на регресии в производителността на компилатора (`lexer`, `mir`, `x64`) или на `std/crypto`, `std/json`, `std/ecs`.
- **Предложение:** `finc test -bench` или `finc bench ./...` с автоматично калибриране на итерациите, `ns/op`, `bytes/op` (0 GC allocs!) и JSON сравнение между версии.

### E4. Детерминиран Property-Based / Fuzz Runner (`finc test --fuzz`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** FinCore вече има `std/sim` и детерминиран `std/rand` + Layer-2 totality (гарантира, че fuzz target-ът **никога не забива в безкраен цикъл**!).
- **Предложение:** `func Fuzz*(f *testing.F)` — компилаторът може да пусне 10,000 детерминирани входа със seed, да минимизира (shrink) падащия вход и да го възпроизведе 1-към-1. Идеално за тестване на MIR, парсера, `std/json`, `std/crypto/tls`, `protobuf`, `pg`.

---

## Категория F — Инструменти за AI агенти и IDE (`finc doc`, LSP, Living Studio)

### F1. `finc doc [--json] <pkg> [Symbol]`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** Агентите (и хората) трябва да четат цели 2000-редови `.fc` файлове само за да видят сигнатурата на 3 функции или имената на полетата на даден `struct`.
- **Предложение:** Нова подкоманда `compiler/cmd/doc` (`FS, Env, Stdio`, 0 `Div`, 0 `Exec`), която вади експортираното API (doc comments, `package` ceiling, `const`, `type` с полета/варианти, `func`/методи с ефекти `with ...` и `decreases`). С `--json` връща компактен каталог за AI агенти.

### F2. `finc check --json` с пълни структурирани диагностики, fixes и зависими файлове
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** В момента `finc check --json` връща `summary`, но при грешки диагностиките нямат достатъчно контекст (`symbol`, `expected_type`, `actual_type`, `suggested_fix`).
- **Предложение:** Пълен JSON schema за всяка диагностика + optional `--unused` / `--ceilings` репорт (напр. кои пакети вече са готови да станат `pure`!).

### F3. Подобрения в `finc lsp` (hover с ефекти/WCSE/totality, go-to-def, rename, quick-fixes)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** Човешките разработчици в VS Code / Neovim / Antigravity разчитат силно на LSP за hover типове, автодовършване и бързи поправки.
- **Предложение:**
  - Hover показва: тип, Layer-2 Total vs `Div`, stack frame размер (WCSE), capability ефекти.
  - Code Actions (quick-fixes): „Add `with Div`“, „Remove unused capability from `package ... with`“, „Fill missing `match` arms (`E2012`)“.
  - Works seamlessly след премахването на `Globals` (без загуба на състояние между заявки).

### F4. `finc explain <E-code>` (вградена документация на кодовете за грешки)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** Кодовете `E2012`, `E3010`, `E3014`, `E4002`, `E5004`, `E5005`, `E6001` са мощни, но нови потребители и агенти не винаги знаят точните правила и как да ги оправят.
- **Предложение:** `finc explain E4002` печата кратко обяснение, минимален пример защо гърми и 2 начина за поправка (embed-нато в компилатора).

---

## Категория G — Паралелизация и производителност на компилатора

### G1. Премахване на `Globals` в `compiler/sema` и `compiler/codegen`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `L`
- **Проблем:** След Фаза 2 само `store`, `sema` и `codegen` (и няколко `cmd/*` обвивки) все още държат `Globals`.
- **Предложение:**
  - `sema`: `type Checker struct` (държащ `Vals`, `Embeds`, `ModCache`, текущ scope), позволяващ **паралелен typecheck на независими пакети** по топологичните слоеве на ацикличния DAG.
  - `codegen`: изнасяне на per-function state (`mirCurFunc`, `mInsts`, `FnGen`) в per-worker буфер.

### G2. Паралелен MIR Pipeline (`NewParScope` за `LowerFunc` → `OptimizeFunc` → `VerifyFunc`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** `compiler/mir` вече е 100% `pure`, но се извиква последователно за всяка функция.
- **Предложение:**
  1. Pre-warm на `types.State.LayoutOf` кеша в 1 бърз линеен цикъл (`for t := 1; t < TypeCount; t++ { LayoutOf(t) }`), след което `types.State` става 100% read-only (`const *types.State`).
  2. `NewParScope(8, ...)` понижава, оптимизира и верифицира всички негенерични функции паралелно в per-worker `mir.Func` буфери, и после подава директно към `x64_par.fc`!

### G3. Намаляване на `.bss` отпечатъка и по-бързо `PoolInit`/`TypesInit`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** `.bss` на `finc` е ~327 MiB (макар Linux demand-paging да помага, `TypesInit` нулира големи масиви при всеки тест, а на Windows / ограничени контейнери големият `.bss` има цена).
- **Предложение:** Използване на generational counters (както вече прави `layoutCacheGen`!) за `NodeType`, `NodeSym`, `NodeFlags`, за да не се нулират мегабайти при `finc test` или `finc lsp` ре-анализ.

### G4. Премахване на зависимостта от `store.P/S/T` в горните `cmd/*` пакети
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** `cmd/check`, `cmd/graph`, `cmd/mem`, `cmd/build` имат `with Globals` единствено защото пипат `store.P/S/T` и `sema`/`codegen`.
- **Предложение:** След G1 главният `main.fc` алокира контекста веднъж (или през `Arena`/`.bss` в `main`) и го подава надолу — така **23 от 24 пакета в `compiler/` остават без `Globals`!**

---

## Категория H — Завършване на Единния MIR и 100% паритет по таргети

### H1. Разширяване на MIR покритието до 100% от езика (генерици, затваряния, `slice`/`string`/`float` навсякъде, `handle`/`resume`)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `L`
- **Проблем:** В момента `mir_bridge.fc` все още връща към legacy AST codegen за генерични инстанциации (`TpCount > 0`), затваряния (`LitNode != 0`), `AutoDrop`, `string`/`slice`/`float` на x86-64, и `handle`/`resume`.
- **Предложение:** Поетапно разширяване на `mir/lower.fc` и 6-те MIR бекенда:
  1. `float` (`f32`/`f64`) + `slice` + `string` в `x64_from_mir.fc`, `wasm_mir.fc`, `thumb_mir.fc`
  2. Генерични мономерфизации (`tpSyms`/`targs` — параметрите вече са в сигнатурата на `mir.LowerFunc`!)
  3. `AutoDrop` (спускане на деструктори на едно място в MIR, аналогично на `defer`!)
  4. Затваряния и `handle`/`resume`
  5. Изтриване на хиляди редове дублиран legacy AST codegen!

### H2. Допълнителни MIR оптимизации (SSA/CSE, dead local elimination, inline на малки `pure` функции, bounds-check elision)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** `mir/opt.fc` прави const-folding и dead-branch elimination, но много функции имат излишни временни копия (`_m_9 = _m_7 + _m_8; _m_10 = _m_9; return _m_10` — видяхме го в WGSL изхода!).
- **Предложение:**
  - Copy propagation + dead-store elimination (сваля размера на кода и стека на всички 6 бекенда едновременно — особено ценно за AVR 28 KiB flash и RP2040!).
  - Inlining на малки листни `pure` функции (<= 12 MIR инструкции).
  - Пренасяне на доказаните `bounds_proven` флагове в MIR, за да се изпускат bounds checks на **всички** таргети (вкл. Wasm32, Thumb, AVR), не само на x86-64!

### H3. MIR Dump & Inspect CLI (`finc build --emit-mir` + Living Studio MIR Lens)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** При дебъгване на codegen трябва да четем x86-64/Wasm асемблер вместо четим MIR.
- **Предложение:** `finc build --emit-mir=out.mir` (човешки четим принтер на `mir.Func`: локали с типове, liveness интервали, frame offsets и инструкции) + 6-та леща в `finc studio`.

### H4. Cross-Target диференциален тест с автоматично изпълнение и на Wasm32 (`wasm-interp`) + Thumb-16 Emulator + Native x86-64
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** В `mir_diff_test.fc` вече сравняваме живо изпълнение на `EvalVM == AVR VM` и компилация на останалите 5 бекенда, а `wasm-interp` пуснахме ръчно (и веднага хвана 2 реални бъга!).
- **Предложение:** Добавяне на `Thumb-16` живо изпълнение и `wasm-interp` (ако е инсталиран, или в CI) в `make ci`, плюс `mir_test.fc` директно в `compiler/mir/` (без `codegen` зависимости).

---

## Категория I — Стандартна библиотека и Zero-GC градивни блокове

### I1. Unit тестове за всички останали `std/*` пакети (от 20/44 към 44/44)
- **Статус:** `[ ] за обсъждане` | **Сложност:** `M`
- **Проблем:** Имаме 44 `std/*` пакета, но само 20 имат `*_test.fc`. Ключови пакети като `std/vec`, `std/maps`, `std/bytes`, `std/strings`, `std/strconv`, `std/sort`, `std/path`, `std/encoding/hex`, `std/encoding/base64`, `std/time`, `std/iter`, `std/rand`, `std/retry` нямат собствени unit тестове.
- **Предложение:** Добавяне на тестове за всички 24 непокрити `std/*` пакета — `make test-std` автоматично ще ги хваща.

### I2. Липсващи zero-GC структури: `RingBuf[N, T]`, `BitSet[N]`, `SmallStr[N]` / `StrBuf[N]`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:**
  - В `std/bytes`/`std/strings` и компилатора постоянно се повтаря `var buf [256]byte; n := 0; n = appendStr(buf[:], n, ...)`.
  - В драйвери (`avr`, `rp2040`, `audio`, `window`, `net`) `RingBuf[N, T]` се пише наново във всяко репо.
  - В `ecs`, `mir` liveness и `sema` често трябват `BitSet[N]`.
- **Предложение:** Добавяне на `RingBuf[N, T]` и `BitSet[N]` (в `std/vec` или `std/ds`) и `StrBuf[N]` (в `std/strings` / `std/bytes`) — 100% `pure`, Layer-2 Total, zero-GC.

### I3. Консистентно `const []byte` API в `std/bytes`, `std/strings`, `std/encoding/*`, `std/json`
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** На места функции, които само четат байтов слайс (напр. `HashBytes(b []byte)` в `std/maps`), приемат мутабилен `[]byte` вместо `const []byte`. Това блокира извикването им с `strView(...)` или от `NewParScope` (`E3010`)!
- **Предложение:** Одит на всички read-only функции в `std/*` и смяна на входните параметри от `[]byte` на `const []byte`.

### I4. `std/fmt` / ергономичен `Writer` буфер за форматиране без ръчно управление на индекси
- **Статус:** `[ ] за обсъждане` | **Сложност:** `S`
- **Проблем:** В `wgsl_mir.fc`, `cli/diag_io.fc`, `cmd/*` навсякъде се повтарят `putStr`, `putU64`, `putHex`, `putB` с ръчни bounds проверки.
- **Предложение:** Един лек `BufWriter` (`scoped type` върху `[]byte`) в `std/bytes` или `std/fmt` с chainable/чисти методи `WriteStr`, `WriteByte`, `WriteInt`, `WriteUint`, `WriteHex`, `Printf`, `Bytes() []byte`, `Overflowed() bool`.

---

## Резюме на матрицата (35 предложения)

| Кат. | Брой | Фокус | Ключови "game changers" |
| :--- | :---: | :--- | :--- |
| **A** | 4 | Самодостатъчен `finc` | **A1+A2**: край на `FINCROOT`/`FINCORE_ROOT`, 1 binary навсякъде |
| **B** | 5 | Диагностики & DX | **B1+B2**: богати грешки с имена/типове + `panic` файл/ред/stacktrace |
| **C** | 8 | Език & типове | **C1**: C-style `enum u8/u32`, **C3**: `` `raw strings` ``, **C4**: `for range` |
| **D** | 4 | Модули & екосистема | **D1**: `replace` / `finc.work` за 12-репо разработка |
| **E** | 4 | Тестване & fuzzing | **E1**: `finc test ./... -run -json`, **E4**: детерминиран `finc fuzz` |
| **F** | 4 | AI агенти & IDE | **F1**: `finc doc --json`, **F3**: LSP quick-fixes, **F4**: `finc explain` |
| **G** | 4 | Паралелен компилатор | **G1+G2**: паралелен MIR + премахване на `Globals` в `sema`/`codegen` |
| **H** | 4 | Единен MIR | **H1+H2**: 100% покритие + copy-prop/inline + bounds-check elision навсякъде |
| **I** | 4 | Стандартна библиотека | **I1**: 44/44 тестове, **I2**: `RingBuf`/`BitSet`/`StrBuf`, **I3**: `const []byte` одит |

---

## Предложен ред за обсъждане (една по една)
1. **Категория A (`A1` → `A2` → `A3`)** — самодостатъчност и премахване на `FINCROOT`/`FINCORE_ROOT`
2. **Категория B (`B1` → `B2` → `B4`)** — диагностики, `panic` локации и host stack guard
3. **Категория C (`C1` → `C3` → `C4` → `C5`)** — `enum` с дискриминанти, raw strings, `for range`
4. **Категория D & E (`D1`, `E1`, `E2`, `E4`)** — `finc.work`/`replace`, `finc test ./... -run`, `std/testing`, fuzzing
5. **Категория F (`F1`, `F2`, `F4`)** — агент-ориентирани CLI инструменти
6. **Категория G, H & I** — паралелен MIR/`sema`/`codegen`, 100% MIR паритет, `std/*` довършване
