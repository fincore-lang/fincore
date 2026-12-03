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
- **Статус:** `[x] завършено` (`compiler/version/version.fc`, `compiler/bundle/bundle.fc`, `compiler/main.fc`, `.github/workflows/release.yml`, `.github/workflows/ci.yml`) | **Сложност:** `S`
- **Реализация:**
  - `compiler/version/version.fc`: добавени `HostTarget` (с `--define=finc/version.HostTarget=windows_amd64` при крос-компилация) и `Targets` списък с 8-те вградени таргета.
  - `compiler/bundle/bundle.fc`: `pure` Layer-2 Total `ArchiveInfo`, `Info`, `RuntimeInfo`, `StdInfo` и `FormatHashHex` (SHA-256 на вградените `runtime.bin` и `std.bin`, покрити с `TestBundleInfoAndHash`).
  - `compiler/main.fc`: `finc version --full` (версия, host, таргети, файлове/размер/SHA-256 на embed-натите `runtime` и `std`, плюс `dev_root` при зададен `FINC_DEV_ROOT`) и `finc version --json`, при 100% обратна съвместимост на `finc version`.
  - `.github/workflows/release.yml`: публикува директните самостоятелни бинарни артефакти `finc-linux-amd64` и `finc-windows-amd64.exe` (вкл. в `SHA256SUMS` + изолирана `env -i PATH=""` верификация) редом с архивите. (След първия таг с тези артефакти, 11-те екосистемни CI workflow-а могат да минат на директен `curl` вместо билд от seed.)

---

## Категория B — Диагностики, Stack Traces и Developer Experience (DX)

### B1. Богати компилаторни диагностики (сорс ред, `^~~~`, имена на символи, типове, `did you mean`)
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `compiler/pool/pool.fc`: `SpanLen` в `Diag`, включен `PrettyDiags = true` по подразбиране, и Layer-2 Total `EditDistance`.
  - `compiler/types/types.fc`: чист `FormatType` форматър за типове.
  - `compiler/sema/diag_helpers.fc` + `compiler/sema/check.fc`: `E2001` с име и Levenshtein ≤ 2 / prefix `did you mean '...'?` (локали, пакет, universe, импортиран пакет), `E2002` с `got T, want U`, `E2003` с `(got N, want M)`, `E5001`/`E5004` с конкретните имена на функции/символи.
  - `compiler/cli/diag_io.fc`: сорс ред + `^~~~` caret по подразбиране; `--json` с `severity`, `span_len`, `source_line`, `warnings`.
  - Тестове: `compiler/sema/diag_test.fc` (`TestPoolEditDistanceAndSeverity`, `TestRichDiagnosticsB1AndB5`).

### B2. Runtime `panic` с файл, ред, функция и граници (`index 5 out of range [0..4]`)
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `runtime/linux_amd64/sys.s` & `runtime/windows_amd64/sys.s`: `_fc_rt_panic_bounds_loc(file_ptr, file_len, line, idx, len)` печата `panic at <file>:<line>: index <idx> out of range [0..<len>]`, плюс безопасен `%rbp` stack unwind (`_fc_rt_print_backtrace`, до 16 фрейма) и за `_fc_rt_panic`, `_fc_rt_panic_bounds`, `_fc_rt_panic_div0`.
  - `compiler/codegen/codegen_expr.fc`: `emitBoundsTrapLoc` за всички 9 не-доказани bounds checks (array/ptr-array/slice/string indexing + 3-way slicing), с нулев overhead на hot path (`jb`/`jbe` към `.L_ok`).

### B3. Предупреждения (`Warning` ниво в `pool.Diag`) vs фатални грешки
- **Статус:** `[x] завършено` | **Сложност:** `S`
- **Реализация:**
  - `compiler/pool/pool.fc`: `DiagError` / `DiagWarning` / `DiagNote`, `ErrorCount` / `WarnCount`, `DenyWarnings`, `HasErrors()`, `AddWarningBytes`/`AddWarningStr`/`AddNoteBytes`/`AddNoteStr`.
  - `compiler/cli/diag_io.fc`: рендиране на `warning[W<code>]:` / `note:` и JSON `warnings` масив.
  - `compiler/cmd/check/check_cmd.fc` & `compiler/cmd/build/build.fc`: флаг `--deny-warnings`.

### B4. Compile-time Stack-Frame Guard на Host (x86-64 / Win64)
- **Статус:** `[x] завършено` | **Сложност:** `S`
- **Реализация:**
  - `compiler/analysis/mem.fc`: `CheckHostStackSafety` с `W3015` предупреждение над `1 MiB` (`DefaultHostStackWarnLimit`) и твърда грешка `E3015` над `6 MiB` (`HostStackHardLimit`) или при `--deny-warnings`.
  - `compiler/cmd/build/build.fc`: конфигурируем флаг `--max-stack=<bytes>` (`0` изключва проверката), интегриран в direct-bin и text-asm режимите за Linux x86-64 / Win64.
  - Тестове: `compiler/analysis/mem_test.fc` (`TestHostStackGuardW3015AndE3015`).

### B5. По-информативни грешки за `E4002` (Layer-2 Totality)
- **Статус:** `[x] завършено` | **Сложност:** `S`
- **Реализация:**
  - `compiler/sema/diag_helpers.fc` + `compiler/sema/check.fc`: конкретна причина защо `for` цикълът не е доказано терминиращ (`E4002`) с подсказка за `with Div` / bounded counter, и точна верига на взаимно-рекурсивния SCC цикъл (`'a -> b -> a'`) при `E4004`.
  - Тестове: `compiler/sema/diag_test.fc` (`TestRichDiagnosticsB1AndB5`).

---

## Категория C — Ергономия на езика и типовата система

### C1. C-style / Discriminated `enum` с експлицитни стойности (`type WasmOp enum u8 { ... = 0x20 }`)
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `syntax/parser.fc`, `types/types.fc`, `sema/{resolve,check,comptime}.fc`, `mir/lower.fc`, и всички 6 бекенда (`x86_64`, `wasm32`, `thumb`, `avr`, `spirv`, `wgsl`): опционален целочислен базов тип (`enum u8/u16/u32/u64/usize/i8/i16/i32/i64/int`), експлицитни константни стойности (`= 0x20`, `= -1`, `iota`), авто-инкремент, проверка за препълване и дубликати (`E2001`/`E2002`), скаларно представяне в регистър, explicit кастове (`u8(op)`, `Op(raw)`), `<`/`<=`/`>`/`>=` сравнения и `E2012` `match` exhaustiveness.

### C2. Миграция на MIR / вътрешните тагове на компилатора към `enum`
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `compiler/mir/mir.fc` + `lower.fc` + `opt.fc` + `eval.fc` + всички 6 MIR бекенда (`x64_from_mir`, `wasm_mir`, `thumb_mir`, `avr_mir`, `spirv_mir`, `wgsl_mir`): `Opcode`, `BinOp`, `UnaryOp` са типизирани `enum u8` с exhaustive `match` в `evalConstBin`.

### C3. Raw Multi-Line Strings (`` `...` ``)
- **Статус:** `[x] завършено` | **Сложност:** `S`
- **Реализация:**
  - `compiler/syntax/lexer.fc` (последователен и паралелен лексър, zero-copy за файлове без `\r`, без 4 KiB таван) и `compiler/cmd/fmt/fmt_tool.fc` (запазва многоредови `` `...` `` литерали verbatim).

### C4. `for i, v := range xs` / `for i := range n` (Layer-2 Total by construction!)
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `syntax/{ast,lexer,parser}.fc` (контекстуален `KwRange`, без да резервира `range`), `sema/{check,comptime}.fc` (автоматично Layer-2 Total + автоматично `NFBoundsProven` за `xs[i]`), `analysis/{graph,mem}.fc`, `mir/lower.fc` (всички 6 бекенда) и `codegen/codegen_func.fc`. Поддържа `for range n`, `for i := range n`, `for i, v := range arr/slice/string`, `for _, v := range ...`.

### C5. По-малко шум при целочислени индекси и малки типове
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `sema/check.fc`: константните `len(arr)` / `cap(arr)` / `len("lit")` се адаптират към целочисления контекст (`hint`, напр. `for i := u32(0); i < len(arr); i++` без каст), като запазват `usize` default.
  - `mir/lower.fc`: автоматично `coerceLoc(..., TYUsize)` за индекси (`a[u8/u16/u32]`) и слайс граници (`s[lo:hi]`) във всички MIR бекенди.

### C6. `const` методи (`func (s const *State) Foo()`) и read-only проекции
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - Потвърдено и покрито с тестове (`compiler/sema/lang_c_test.fc`): auto-borrow `T` / `*T` -> `const *T`, `[]T` -> `const []T`, статично отхвърляне на мутация и mutable-receiver извиквания през `const *T` (`E2014`).

### C7. `if-let` pattern matching (`if Opt.Some(v) := expr { ... } else { ... }`)
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `compiler/syntax/parser.fc`: `if Enum.Variant(v...) := expr { ... } else { ... }` (вкл. payload-less варианти и `else if`) се понижава чисто до `NKMatchStmt`, работейки автоматично в `sema`, `comptime`, `mir` и всички 6 бекенда.

### C8. Константни изрази с `comptime` функции в размери на масиви и `const` декларации
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - Потвърдено `[comptimeExpr]T` и `const X = comptimeFn(...)` в `compiler/sema/lang_c_test.fc` + обогатена `E4001` fuel диагностика в `compiler/sema/comptime.fc` с точния брой стъпки и `--comptime-fuel=<N>` подсказка.

---

## Категория D — Модули, Локални Overrides, Декларативни Targets и Екосистема

### D1. `finc.local` (`discover`/`override`), CLI `--override` и декларативни `target` записи в `finc.mod`
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - Вместо Go-стила `replace` в комитнатия `finc.mod` + отделно `go.work`:
    - Некомитван `finc.local` (автоматично търсен нагоре по дървото) с `discover .` (авто-открива всички съседни `*/finc.mod` репота) и `override <mod> <dir>`, без да се пипа `finc.mod` / `finc.lock`.
    - CLI флаг `--override <mod>=<dir>` (с най-висок приоритет) в `finc build`, `finc check`, `finc test`, `finc run`.
  - Декларативни `target <name> <pkg> [flags...]` (и блок `target (...)`) в `finc.mod` с `finc build --list`, `finc build @<name>` и `finc build @all` (`compiler/sema/mod.fc`, `compiler/cmd/build/build.fc`, `compiler/main.fc`).

### D2. `finc mod verify` / `finc mod tidy` / `finc get --offline` и подробни кеш-грешки
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `finc mod verify`: проверява всички отдалечени и транзитивни зависимости спрямо `finc.lock` (SHA-256) с точни пътища и diff при несъответствие (`compiler/cmd/get/get_cmd.fc`).
  - `finc mod tidy [--offline]`: регенерира чист, дедупликиран `finc.lock` за активните зависимости.
  - `finc get --offline`: проверява кеша и `finc.lock` без мрежови `git clone` заявки; подробна `E2001` диагностика с точния очакван път в `compiler/sema/resolve.fc`.

### D3. Инкрементално компилиране и кеш на обектни единици (`~/.cache/finc`)
- **Статус:** `[ ] отложено за след G1/G2` | **Сложност:** `L`
- **Проблем:** При големи проекти (`compiler/` ~70k LOC) всеки `finc test` или `finc build` прекомпилира всички 24 пакета от нулата (~1.5s днес). След премахването на `Globals` в `sema`/`codegen` (G1/G2) MIR кеширането по `(pkg hash + dep hashes + target + defines)` ще бъде значително по-чисто.

### D4. Стандартизирани шаблони през `finc init --template=lib|cli|avr|rp2040|web`
- **Статус:** `[x] завършено` | **Сложност:** `S`
- **Реализация:**
  - `finc init --template=lib|cli|avr|rp2040|web <module>` (`compiler/cmd/init/init_cmd.fc`) генерира `finc.mod` (с декларативни `target` записи), стартов `.fc`, `*_test.fc` и `.github/workflows/ci.yml` (запазвайки 100% обратна съвместимост на `finc init <module>` без `--template`).

---

## Категория E — Тестване, Детерминирани Property/Fuzz тестове и Бенчмаркове

### E1. `finc test ./...`, `finc check ./...`, `--run`, `--pure-only` и `--json` (NDJSON)
- **Статус:** `[x] завършено` | **Сложност:** `S`
- **Реализация:**
  - Рекурсивно `./...` разгръщане на пакети (сортирани детерминирано) в `finc test` (`compiler/cmd/test/test_cmd.fc`) и `finc check` (`compiler/cmd/check/check_cmd.fc`, `compiler/main.fc`).
  - `--json` излъчва валиден NDJSON (с JSON escaping) за всяко събитие (`pass`, `fail`, `skip`, `prop_pass`, `prop_fail`, `bench`, `summary`), включително статично известния `pure` флаг и `checks`.
  - `--pure-only` филтрира само чистите тестове без OS capabilities.

### E2. По-богат `pure` `std/testing` (hex-diff асърти, `Skip`, `Log`, `Gen`, `B`)
- **Статус:** `[x] завършено` | **Сложност:** `S`
- **Реализация:**
  - `std/testing/testing.fc` остава 100% `package testing pure` (Layer-2 Total, 0 `Div`, 0 GC): добавени `AssertEqBool`, `AssertEqString`, `AssertEqBytes` (с hex-diff на първия различен байт), `AssertContains`, `AssertErr`, `Skip`, `Log`, детерминиран `Gen` (SplitMix64 + Lemire multiply-shift без деление) и `B`.

### E3. Вградени Zero-GC бенчмаркове (`Bench*(b *testing.B)` + `finc test --bench`)
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - `func Bench*(b *testing.B)` с Layer-2 Total `for range b.N { ... }` (или `for b.Loop()`) — `finc test --bench [--bench-ms=N]` автоматично калибрира итерациите и отчита `ops`, `ns/op` и `0 allocs` (вкл. в `--json` режим).

### E4. Детерминиран Property / Fuzz двигател (`Prop*(t *testing.T, g *testing.Gen)`)
- **Статус:** `[x] завършено` | **Сложност:** `M`
- **Реализация:**
  - Обединен с `--seed`/`--runs` двигателя на `finc test`: всяка `Prop*` функция се пуска детерминирано за 256 (или `--runs=N`) seed-а, с Layer-2 totality гаранция, че никога не зависва в безкраен цикъл, и печата точна 1-редова `REPRODUCE: finc test --run <Name> --seed=<S> --runs=1 <pkg>` команда при провал.
  - Покрито с тестове, property тестове и бенчмаркове в `std/testing/testing_test.fc` и `std/encoding/hex/hex_test.fc`.

---

## Категория F — Инструменти за AI агенти и IDE (`finc doc`, LSP, Living Studio)

### F1. `finc doc [--json] <pkg> [Symbol]`
- **Статус:** `[x] завършено` (`compiler/cmd/doc/doc_cmd.fc`, `doc_test.fc`) | **Сложност:** `S`
- **Реализация:**
  - Нова подкоманда `package doc with FS, Env, Stdio` (0 `Div`, 0 `Exec`, 0 `Globals`), работеща както за локални пакети/файлове, така и директно за embed-натите `std/*` пакети от `finc/bundle` (без нужда от `FINCROOT`).
  - Вади `package` capability ceiling (`pure` / `with ...`), doc коментари, `const`, `type` (полета/enum варианти), `effect`, и `func`/методи с ресийвъри, ефекти, `decreases` и тоталност. Поддържа филтър `[Symbol]` (вкл. методи на даден тип), `--all` и компактен `--json` изход за AI агенти.

### F2. `finc check --json` с пълни структурирани диагностики, fixes и зависими файлове
- **Статус:** `[x] завършено` (`compiler/cli/diag_io.fc`, `compiler/cmd/check/check_cmd.fc`, `compiler/sema/check.fc`) | **Сложност:** `S`
- **Реализация:**
  - Обогатена JSON схема за всяка диагностика: `symbol`, `actual_type`, `expected_type`, `suggested_fix`, `explain` (`finc explain E<code>`), плюс `"files":[...]` със зависимите файлове.
  - Нови флагове `--ceilings` и `--unused` (в текстов и `--json` режим) в `finc check`: показват декларирани vs реално използвани capabilities, неизползвани capabilities и `pure_candidate` пакети, готови да станат `package <name> pure`.

### F3. Подобрения в `finc lsp` (hover с ефекти/WCSE/totality, go-to-def, rename, quick-fixes)
- **Статус:** `[x] завършено` (`compiler/cmd/lsp/lsp.fc`, `lsp_features.fc`, `lsp_test.fc`) | **Сложност:** `M`
- **Реализация:**
  - Богат `textDocument/hover` с `types.State.FormatType`, Layer-2 Total vs `with Div` (`decreases`), локална WCSE оценка на стек-фрейма, списък на ефекти/capabilities (`pure`/`Div`/`Unsafe`/`Globals`/OS caps), layout размер/подравняване и doc коментар.
  - Точен span при `publishDiagnostics` (с warning/note severity) и `textDocument/definition`.
  - Семантичен `textDocument/prepareRename` + `textDocument/rename` (намира дефиницията и всички извиквания/референции по `SymID`).
  - `textDocument/codeAction` quick-fixes: „Replace with '...'“ (`E2001`), „Add 'with Div' to function signature“ (`E4002`/`E4004`/`E5001`), „Remove unnecessary 'with Div' / unused capability“ (`E5005`), „Fill missing match arms“ (`E2012`).

### F4. `finc explain <E-code>` (вградена документация на кодовете за грешки)
- **Статус:** `[x] завършено` (`compiler/cmd/explain/explain_cmd.fc`, `explain_test.fc`) | **Сложност:** `S`
- **Реализация:**
  - Нова подкоманда `package explain with Env, Stdio` (0 `FS`, 0 `Div`, 0 `Exec`, 0 `Globals`) с вградена документация за всички 38 диагностични кода (`E1001`–`E6001`, вкл. `W3015` и case-insensitive/числови ключове): кратко обяснение, минимален пример и 2 начина за поправка, плюс `--list` и `--json`.

---

## Категория G — Паралелизация и производителност на компилатора

### G1. Премахване на `Globals` в `compiler/sema` и `compiler/codegen`
- **Статус:** `[x] завършено (100% от ядрото на компилатора — pool, syntax, types, version, bundle, sema, mir, codegen pure, analysis, cli + cmd/{check,doc,explain,fmt,get,graph,init,lsp,mem,parse,watch} = 21/27 пакета без Globals!)` | **Сложност:** `L`
- **Реализация (Част 1 — `compiler/sema`):**
  - `compiler/sema/state.fc`: `type State struct` (111 бивши глобални променливи, 100% Value struct за `.bss` без `E3001`) + `scoped type Ctx struct { P *pool.State; S *syntax.State; T *types.State; Sem *State }`.
  - Всички 8 не-тестови файла в `compiler/sema/` (`~13.6k LOC`) рефакторирани до `package sema with FS, Env` (0 `Globals`, 0 `import "finc/store"`).
  - Автоматично запечатани без `Globals`: `cmd/check`, `cmd/get`, `cmd/lsp` (`lsp.State` + `scoped type Server`).
  - `compiler/sema/test_helpers_test.fc` премахва цикличната зависимост `store <-> sema` в unit тестовете.
- **Реализация (Част 2 — `compiler/codegen`):**
  - `compiler/codegen/state.fc`: 362 бивши глобални променливи, групирани в 8 кохезивни подструктури (`AsmState`, `X64State`, `LinkState`, `WasmState`, `SpvState`, `WgslState`, `ThumbState`, `AvrState` — всяка `<= 73` полета, съвместимо с `finc_seed`) + `scoped type Ctx` и `scoped type` за `FnGen`/`ThFnGen`/`AvrFnGen`/`XExprState`/`MCodeBuf`.
  - Всички 28 не-тестови файла в `compiler/codegen/` (`~39.1k LOC`, 6 таргет бекенда: x86-64, PE32+, ELF64, Wasm32, WebGPU/WGSL, SPIR-V, ARM Thumb-16/RP2040, AVR) запечатани като **`package codegen pure`** (0 `Globals`, 0 `IO`, 0 `Div`, 0 `Unsafe`, 0 `import "finc/store"`!).
  - `types.State.{Under,IsIntType,IsSignedInt,IsBoolType}` и `mir.OptimizeFunc` направени `const *types.State` за истинска compile-time read-only безопасност при `NewParScope` (`E3010`), а `X64State.parEpoch Atomic[u32]` синхронизира паралелните бачове в `x64_par.fc`.
  - Автоматично запечатани без `Globals`: `cmd/graph`, `cmd/mem`, `cmd/watch` (`compiler/codegen/test_helpers_test.fc` премахва цикъла `store <-> codegen` в тестовете).
  - Верифицирано: `bin/finc check --deny-warnings --ceilings ./compiler` (0 грешки), 3-етапен fixed point (`finc_seed -> finc1 -> finc2 == finc3`, `stage2.s == stage3.s`), всички 8 compiler и 22 stdlib тестови пакета.

### G2. Паралелен MIR Pipeline (`NewParScope` за `LowerFuncRaw` → `OptimizeFunc` → `VerifyFunc`)
- **Статус:** `[x] завършено` (`compiler/types/types.fc`, `compiler/mir/lower.fc`, `compiler/codegen/{mir_bridge,x64_from_mir,asm_buf,codegen_func,mir_diff_test}.fc`) | **Сложност:** `M`
- **Реализация:**
  - `types.State.PrewarmLayouts()` загрява `layoutCacheSz`/`fieldOffCache` в един линеен цикъл, след което четенето на layouts от паралелните работници е 100% read-only.
  - `mir.LowerFuncRaw` премахва двойното извикване на `LayoutFrame` преди оптимизация; `mirParPrepareBatch` (`MirParBatch = 32`) пуска `OptimizeFunc + LayoutFrame + VerifyFunc` паралелно на 8 ядра през `NewParScope(8, 16)` (WCSE-доказано < 32 KiB стек), подавайки директно към `x64EmitFromLoweredMIR` → `x64_par.fc` с бит-за-бит детерминизъм (`finc2 == finc3`).
  - По пътя беше открит и поправен реален бъг в `codegen_func.fc` (`prescanStmt`), при който `NKScope`/`NKCancelScope`/`NKDefer` слотове можеха да споделят върнат стек-слот от предходен `for` блок.
  - Покрито с тест `TestMIRParallelBatchAndPrewarmDeterminism`.

### G3. По-бързо `PoolInit`/`TypesInit`/`ResolveInit` и намаляване на `.bss` дубликациите
- **Статус:** `[x] завършено` (`compiler/pool/pool.fc`, `compiler/syntax/ast.fc`, `compiler/types/types.fc`, `compiler/sema/resolve.fc`, `compiler/main.fc`) | **Сложност:** `M`
- **Реализация:**
  - `pool.State.PoolInit`: sparse изчистване чрез `strHashSlot [MaxStrs]u16` — 0 записа при студен старт и `O(StrCount)` вместо 32,768 записа при повторен анализ.
  - `syntax.State.AstDirtyCount` + `types.State.TypesInit`: занулява само точното предходно замърсено множество (`AstDirtyCount`, `symDirtyCount`, `typeDirtyCount`, `callDirtyCount`) вместо доживотния максимум `AstHighWater`, ускорявайки многократните тестове/LSP/`check ./...` **2–6×**.
  - `sema.ResolveInit`: sparse изчистване на `PkgSymHashVal` (`pkgSymHashDirty`) и `symFnRef` до `symFnRefDirty`.
  - Премахнати дублираните `.bss` инстанции на `analysis.MemAnalyzer` и `analysis.GraphState` в `cmd/mem` и `cmd/graph` (споделени от `main.fc`).

### G4. Премахване на зависимостта от `store.P/S/T` в горните `cmd/*` пакети
- **Статус:** `[x] завършено (cmd/{check,graph,mem,get,lsp,watch} са 100% без Globals и без import "finc/store" -> 21/27 компилаторни пакета без Globals)` | **Сложност:** `M`
- **Реализация:**
  - `cmd/check`, `cmd/graph`, `cmd/mem`, `cmd/get`, `cmd/lsp` и `cmd/watch` вече нямат нито `import "finc/store"`, нито собствени глобални променливи, нито `with Globals` — получават `*pool.State`, `*syntax.State`, `*types.State`, `*sema.State`, `*codegen.State` и споделените анализатори/state структури директно от `main.fc`.

---

## Категория H — Завършване на Единния MIR и 100% паритет по таргети

### H1. Разширяване на MIR покритието (`float`/`slice`/`string`, генерици, `AutoDrop`)
- **Статус:** `[x] завършено` (`compiler/mir/{lower,eval}.fc`, `compiler/codegen/{mir_bridge,x64_from_mir,wasm_mir,thumb_mir,avr_mir}.fc`) | **Сложност:** `L`
- **Реализация:**
  - `float` (`f32`/`f64` SSE2 аритметика, сравнения, `Neg` и `miSseCvt(0..5)` преобразувания) + 24-байтови `slice` (`ptr`/`len`/`cap`) + `string` (`ConstStr`, `SliceMake`, `SliceLen`, `IndexAddr[slice]`) активирани в `x64_from_mir.fc` и `wasm_mir.fc`, както и `slice` + `string` в `thumb_mir.fc`.
  - Генерични мономерфизации (`it.TpCount > 0 && it.TpCount == it.TaCount`) вече минават директно през `mir.LowerFuncRaw` (`mir_bridge.fc`, `x64_from_mir.fc`, `thumb_mir.fc`, `avr_mir.fc`).
  - `AutoDrop` RAII деструктори (`Drop()` методи) се спускат на едно място в `mir/lower.fc` (`lowerNodeDrops` при изход от блок/цикъл/`return`/`break`/`continue`/функция) за всички 6 бекенда едновременно (OS ресурси `Conn`/`Listener`/`CancelFunc` остават защитени на legacy runtime пътя).
  - `mir/eval.fc` поддържа `ConstStr` (`Imm = len`) и агрегатни/слайс аргументи (`Size > 8`) за директно диференциално изпълнение.
  - (Забележка: затваряния `LitNode != 0` и `handle`/`resume` остават за отделна последваща итерация преди премахване на legacy AST codegen.)

### H2. Допълнителни MIR оптимизации (copy prop, DSE, алгебра, leaf inlining, `bounds_proven` elision)
- **Статус:** `[x] завършено` (`compiler/mir/{mir,opt,lower}.fc`, `compiler/codegen/{x64_from_mir,wasm_mir,thumb_mir,wgsl_mir,spirv_mir}.fc`) | **Сложност:** `M`
- **Реализация:**
  - `optConstFoldAndBranch`: разширено с комутативни LHS константи (`0+x`, `1*x`, `0*x`, `0&x`, `0|x`, `0^x`) и self-идентичности (`x-x`, `x^x`, `x&x`, `x|x`, `x==x`, `x!=x`, `x<x`, `x>x`, `x<=x`, `x>=x`).
  - `optCopyPropAndDSE`: коректно single-assignment copy propagation (с регионно/loop-depth доказателство) + 4-пасова Dead-Store Elimination + маркиране на `LocDead` в `ComputeLiveness` (премахва мъртви временни слотове от стека и от WGSL/SPIR-V променливите; WCSE-доказано `< 32 KiB` стек за `NewParScope`!).
  - `InlineSmallCallees`: вгражда директни извиквания към малки чисти листни функции (`<= 12` MIR инструкции) в `mir.Module`.
  - `IdxFlagBoundsProven` (`0x80` върху `IndexAddr.SubOp`): пренася `types.NFBoundsProven` (и доказаните `for range` / `NKSlice` граници) в MIR за изпускане на runtime bounds checks в `x64_from_mir.fc`, `wasm_mir.fc` и `thumb_mir.fc`.

### H3. MIR Dump & Inspect CLI (`finc build --emit-mir` + Living Studio MIR Lens)
- **Статус:** `[x] завършено` (`compiler/mir/print.fc`, `compiler/codegen/mir_bridge.fc`, `compiler/cmd/build/build.fc`, `compiler/cmd/studio/{studio.fc,studio_ui.html}`) | **Сложност:** `S`
- **Реализация:**
  - `compiler/mir/print.fc` (`package mir pure`): `FormatFunc` и `FormatProgramMIR` отпечатват локали (име, тип, размер, подравняване, frame offset, liveness `[birth..death]`, `param`/`dead`/`addr_taken` флагове) и идентнати структурирани MIR инструкции (вкл. `[bounds_proven]`).
  - `finc build --emit-mir=out.mir` (или `--emit-mir=-` към stdout) работи за всички таргети (и през `finc.mod` target аргументи).
  - Living Studio: добавен `/api/mir` маршрут и 6-та леща `6: Unified MIR` с live филтър по функции.

### H4. Cross-Target диференциални тестове (`compiler/mir/mir_test.fc` + Thumb-16 Emulator + Wasm32 + x86-64)
- **Статус:** `[x] завършено` (`compiler/mir/mir_test.fc`, `compiler/codegen/mir_diff_test.fc`, `compiler/analysis/thumb_test.fc`, `Makefile`) | **Сложност:** `S`
- **Реализация:**
  - `compiler/mir/mir_test.fc` (добавен в `make test-compiler` като 9-ти пакет, без зависимост от `codegen`): `TestMIRCopyPropDSEAndAlgebraicFolding`, `TestMIRInlineSmallLeafCallees`, `TestMIRPrinterAndBoundsProvenTag`.
  - `TestMIRCoverageH1FloatSliceStringGenericAutoDrop` в `mir_diff_test.fc` верифицира H1 MIR покритието на x86-64, Wasm32 и RP2040 Thumb-16.
  - `TestRP2040Thumb16MIRCrossTargetDifferential` в `thumb_test.fc` изпълнява на живо един и същ код (`slice` + `string` + `AutoDrop`) на **RP2040 Cortex-M0+ Thumb-16 Емулатор == MIR `EvalVM`** (`65 == 65`), а Wasm32 (Node.js WebAssembly) == Native x86-64 (`51 == 51`) е верифицирано на живо.

---

## Категория I — Стандартна библиотека и Zero-GC градивни блокове

### I1. Unit тестове за всички останали `std/*` пакети (от 22/44 към 44/44 — 100% покритие)
- **Статус:** `[x] завършено` (`std/{bytes,core,crypto/sha256,encoding/base64,gpu,hot,iter,log,maps,net/dns,os,par,path,proto,rand,retry,sort,strconv,strings,sync,time,vec}/*_test.fc`, `Makefile`, `compiler/mir/lower.fc`, `compiler/sema/check.fc`, `compiler/cmd/test/test_cmd.fc`) | **Сложност:** `M`
- **Реализация:**
  - Добавени unit и property-based тестове (`PropBase64RoundTrip`, `PropSortU32Ordered`) за всички 22 непокрити `std/*` пакета — `make test-std` вече изпълнява и верифицира **44/44 `std/*` пакета** (прагът в `Makefile` е вдигнат на `test "$count" -ge 44`).
  - По пътя бяха открити и поправени 3 реални бъга в компилатора:
    1. `compiler/mir/lower.fc`: `NKUnary` (`-`, `^`, `+`) вече спуска операнда чрез `lowerExprForType(n.A, ety)` и директно излъчва `ConstFloat` за целевия тип (`f32`/`f64`), поправяйки унарния минус върху untyped float литерал в `f32` контекст (напр. `gpu.Abs(-3.5)`).
    2. `compiler/sema/check.fc`: `E3012` проверката за `std/par` разпознава и суфикса `"/std/par"` при директно `finc test ./std/par`.
    3. `compiler/cmd/test/test_cmd.fc`: добавена поддръжка за `isOsPkg` (`std/os` засенчва `Clock` със собствен `scoped type Clock`), така че `finc test ./std/os` компилира и измерва времето през `Root(sys).Clock().MonotonicNs()`.

### I2. Липсващи zero-GC структури: `RingBuf[N, T]`, `BitSet[W]`, `StrBuf[N]`
- **Статус:** `[x] завършено` (`std/vec/ring.fc`, `std/vec/bitset.fc`, `std/bytes/strbuf.fc`, `std/vec/vec_test.fc`, `std/bytes/bytes_test.fc`) | **Сложност:** `S`
- **Реализация:**
  - `std/vec/ring.fc` (`package vec pure`): фиксиран FIFO цикличен буфер `RingBuf[N, T]` с `Push`, `PushOverwrite`, `Pop`, `Peek`, `PeekBack`, `Get`, `Len`, `Cap`, `IsEmpty`, `IsFull`, `Clear`.
  - `std/vec/bitset.fc` (`package vec pure`): `BitSet[W]` (`W * 64` бита) със `Set`, `Clear`, `Toggle`, `Has`, `ClearAll`, `Count` (SWAR popcount), `FirstSet`, `UnionWith`, `IntersectWith`, `DiffWith`, `Equals`.
  - `std/bytes/strbuf.fc` (`package bytes pure`): фиксиран стеков низ/буфер `StrBuf[N]` с `WriteByte`, `WriteBytes`, `WriteStr`, `WriteUint`, `WriteInt`, `Bytes`, `View`, `Len`, `Cap`, `Remaining`, `Overflowed`, `Clear`, `Truncate`.

### I3. Консистентно `const []byte` API в `std/bytes`, `std/maps`, `std/path`, `std/strconv`
- **Статус:** `[x] завършено` (`std/bytes/bytes.fc`, `std/maps/maps.fc`, `std/path/path.fc`, `std/strconv/strconv.fc`) | **Сложност:** `S`
- **Реализация:**
  - Одитирани и обновени read-only `[]byte` параметри към `const []byte` в `std/bytes` (`Equal`, `Compare`, `IndexByte`, `LastIndexByte`, `ContainsByte`, `Index`, `Contains`, `HasPrefix`, `HasSuffix`, `Count`, `TrimSpace`, `TrimPrefix`, `TrimSuffix`, `Cut`, `Builder.Write`), `std/maps` (`HashBytes`, `Interner.Intern`, `StrMap.Get`/`Put`/`Delete`), `std/path` (`Clean`, `Join`, `Base`, `Dir`, `Ext`, `IsAbs`, `HasExt`, `Split`), и `std/strconv` (`ParseInt`, `ParseUint`, `ParseHex`, `ParseBool`, `Quote`). Вече могат да се викат директно със `strView(...)` и от `NewParScope` без `E3010`.

### I4. Ергономичен `BufWriter` (`scoped type` върху `[]byte`)
- **Статус:** `[x] завършено` (`std/bytes/writer.fc`, `std/bytes/bytes_test.fc`) | **Сложност:** `S`
- **Реализация:**
  - `std/bytes/writer.fc` (`package bytes pure`): `scoped type BufWriter` върху caller-owned `[]byte` с `NewWriter`, `WriteByte`, `WriteBytes`, `WriteStr`, `WriteRepeat`, `WriteBool`, `WriteUint`, `WriteInt`, `WriteHex`, `WriteHexFixed`, `WriteJSONStr`, `Bytes`, `Len`, `Cap`, `Remaining`, `Overflowed`, `Reset` — 100% Layer-2 Total, zero-GC, без ръчни индекси и с траен overflow флаг.

---

## Категория J — Content-Addressed MIR, Семантични AI заявки & Zero-Cost Algebraic Effects в Единния MIR

### J1. Content-Addressed MIR/AST SHA-256 хеширане + `finc test --cached`
- **Статус:** `[x] завършено` (`compiler/mir/hash.fc`, `compiler/mir/mir_test.fc`, `compiler/cmd/test/test_cmd.fc`, `.gitignore`) | **Сложност:** `M`
- **Реализация:**
  - `compiler/mir/hash.fc` (`package mir pure`): канонично SHA-256 хеширане на всяка функция (`SigHash`, `EffHash`, `SelfHash` върху нормализиран MIR или каноничен AST, и транзитивен Merkle `TransHash` до фиксирана точка по call-graph) — 100% инвариантно спрямо коментари, форматиране, пренареждане на декларации, път на файла и преименуване на локални променливи.
  - `finc test --cached [--cache-file=...]`: кешира преминалите `pure` `Test*`/`Prop*` по техния транзитивен SHA-256 + `(seed, runs)` в `.finc_pure_test_cache`; при 100% cache hit прескача компилацията, асемблирането, линкването и изпълнението на тестовия бинари (`--- CACHED:` / NDJSON `"event":"cached"`).
  - Покрито с `TestMIRContentAddressedSemanticHashAndTransitiveMerkle` в `compiler/mir/mir_test.fc`.

### J2. `finc query` & `finc diff --semantic` (AI-Agent Семантична база данни върху Git)
- **Статус:** `[x] завършено` (`compiler/cmd/query/{query_cmd,query_test}.fc`, `compiler/cli/diag_io.fc`, `compiler/main.fc`, `Makefile`, `.github/workflows/{ci,release}.yml`) | **Сложност:** `M`
- **Реализация:**
  - `compiler/cmd/query` е запечатан като `package query with FS, Env, Stdio` (**0 `Globals`, 0 `import "finc/store"`** — 22/28 компилаторни пакета без `Globals`).
  - Подкоманди (всички поддържат `--json`): `finc query symbols`, `finc query callers <sym>`, `finc query callees <sym>`, `finc query effects <sym>`, `finc query affected-tests <sym>` (обратен BFS до всички засегнати `Test*`/`Prop*`/`Bench*`), и `finc query diff` / `finc diff --semantic <pathA> <pathB>` (класифицира всяка функция като `unchanged`, `effects-changed`, `sig-changed`, `body-changed`, `dep-changed`, `added`, `removed`).
  - Добавен като 10-ти компилаторен тестов пакет в `make test-compiler` и GitHub Actions (`TestQueryReverseReachAndSemanticDiffSnapshot`).

### J3. Zero-Cost Tier-1 Алгебрични ефекти (`effect`/`handle`/`resume`) в Единния MIR
- **Статус:** `[x] завършено` (`compiler/mir/{lower,eval,mir_test}.fc`, `compiler/analysis/thumb_test.fc`, `compiler/codegen/{avr_vm_test,wasm_test}.fc`) | **Сложност:** `L`
- **Реализация:**
  - `compiler/mir/lower.fc` спуска Tier-1 tail-resumptive `NKHandleStmt`/`NKHandleExpr`, `CKEffectOp`, `CKResume` и транзитивно вгражда ефектни помощни функции (`CallEvCount > 0`) директно в чист структуриран MIR (**0 runtime `effect.s` / 0 thunks / 0 stack switches**), докато Tier-2/3 (abortive / deep one-shot continuations) остават 100% съвместими през x86-64 `codegen_effect.fc` (`pass_v03_effects` exact match).
  - Multi-level `Opcode.Break{Aux}` активиран и в `compiler/mir/eval.fc` (наред с x86-64, Wasm32, Thumb-16 и AVR).
  - Композируеми много-ефектни DI програми (`State[i32]` + `Yield[i32]`) вече работят нативно и бит-за-бит идентично (`20060`) на **x86-64**, **Wasm32 (Node.js)**, **RP2040 Cortex-M0+ Thumb-16 (жив емулатор)**, **ATmega32U4 8-bit AVR (21 B SRAM)** и **MIR `EvalVM`** (`TestMIRZeroCostAlgebraicEffectsDI`, `TestRP2040Thumb16AlgebraicEffectsDI`).

---

## Категория K — `comptime for`, Алгебрични `trait`-ове, MIR Автоматично диференциране (`jvp`/`grad`), Comptime & Диференцируем Datalog и `std/ad`

### K1. `comptime for` (compile-time unrolling) + `compileError(msg)`
- **Статус:** `[x] завършено` (`compiler/types/types.fc`, `compiler/syntax/parser.fc`, `compiler/sema/{resolve,check,comptime}.fc`, `compiler/mir/{lower,mir_test}.fc`) | **Сложност:** `M`
- **Реализация:**
  - `comptime for i := range N` и `comptime for i, v := range arr` разгъват константни цикли (`<= 256`) директно в плосък прав MIR код (**0 `Opcode.Loop` инструкции**), позволявайки compile-time елиминация на клони, zero-overhead DBSP оператори и статично разгъване на физични симулации за reverse-mode AD.
  - `compileError(msg string)` прекъсва `comptime` оценяването с детерминирана диагностика `E2002` (напр. при нестратифицирана Datalog негация или невалидна схема).

### K2. Нулево-разходни мономорфизирани алгебрични `trait`-ове + `std/algebra`
- **Статус:** `[x] завършено` (`compiler/syntax/{ast,parser}.fc`, `compiler/types/types.fc`, `compiler/sema/{state,resolve,check}.fc`, `compiler/codegen/{codegen_call,codegen_thumb}.fc`, `compiler/mir/lower.fc`, `std/algebra/{algebra,algebra_test}.fc`) | **Сложност:** `L`
- **Реализация:**
  - `type Semiring trait { Zero() Self; One() Self; Add(b Self) Self; Mul(b Self) Self; IsZero() bool }` — контекстуални `trait` и `Self` без нови ключови думи, 100% статична верификация (`E2011`), нула vtable, нула алокации, поддръжка за `T.Zero()` асоциирани и `x.Add(y)` инстанционни извиквания.
  - `std/algebra` (`package algebra pure`): `AbelianGroup`, `Semiring`, `BoolSemi`, `IntGroup` (DBSP Z-Set), `MinPlus` (тропичен semiring за най-къси пътища), `ProbSemi`, `Dual32`/`Dual64` (дуални числа), плюс генерични `Sum`, `Dot`, `MatMul2x2`.

### K3. Първокласно MIR Автоматично диференциране (`jvp` и `grad`)
- **Статус:** `[x] завършено` (`compiler/mir/{ad,lower,mir_test}.fc`, `compiler/types/types.fc`, `compiler/sema/{resolve,check}.fc`, `compiler/codegen/codegen_call.fc`) | **Сложност:** `L`
- **Реализация:**
  - `compiler/mir/ad.fc` (`package mir pure`, zero-GC, zero heap tape, WCSE < 32 KiB):
    - **Forward-mode `jvp(f, x..., dx...) -> (val, dval)`** с O(1) памет (аритметика, `if`/`else`, ранни `return`, вградени помощни функции, цикли, `Sqrt`/`Abs`/`Min`/`Max`).
    - **Reverse-mode `grad(f, x...) -> df/dx` / `(df/dx0, ...)`** в един обратен пас чрез SSA-преименуване, forward activity analysis, нулево-копиен `Copy` aliasing, стек булеви branch флагове и пълно освобождаване на мъртвите primal локали.
  - Статична проверка за чистота (`E5001` отхвърля нечисти `Div`/`Unsafe`/ефектни функции). Автоматично работи на **x86-64**, **Wasm32 (Node.js)**, **RP2040 Thumb-16** и **WebGPU WGSL шейдъри** (`@fragment` с точни аналитични SDF нормали без finite-difference epsilon!).

### K4. Comptime Datalog (`std/datalog/compile.fc`) + Semiring / Диференцируем Datalog (`std/datalog/semiring.fc`) + `streams/topology/fraud.dl`
- **Статус:** `[x] завършено` (`std/datalog/{compile,semiring,compile_test}.fc`, `streams/topology/{fraud.dl,fraud.fc}`) | **Сложност:** `M`
- **Реализация:**
  - 1:1 аналог на `protobuf/schema.fc`: `embed("fraud.dl")` + `const plan = datalog.Compile(src)` парсва, проверява арности и **стратификация на негацията (Bellman-Ford)** по време на компилация (`compileError` при цикъл като `p(x) :- !p(x)`!), `El(datalog.Relation(src, "transfer"))` синтезира типизиран FinCore struct, а `comptime for` разгъва DBSP операторите с нулев runtime overhead.
  - `SemiringPropagate[N, E, K, W algebra.Semiring]`: един и същ алгоритъм смята класическа достижимост (`BoolSemi`), най-къси пътища (`MinPlus`) и **Диференцируем Datalog (`Dual64`)** с точни градиенти през логически правила.
  - `streams/topology/fraud.fc` е захранен директно от реален `streams/topology/fraud.dl`.

### K5. `std/ad` — Диференцируема физика, Zero-GC оптимизатори и SDF шейдър примитиви
- **Статус:** `[x] завършено` (`std/ad/{ad,ad_test}.fc`, `Makefile`, `.github/workflows/ci.yml`) | **Сложност:** `M`
- **Реализация:**
  - `std/ad` (`package ad pure`, Layer-2 Total, zero-GC): `SGD2`, `Adam2`, `AdamN[N]`, `Sqrt64`, диференцируема 16-стъпкова балистична симулация с гравитация и съпротивление (`BallisticMissSq` — 200 Adam стъпки сходящи до `< 1e-6` за `222 µs`!), консервативни Duffing пружинни сили `F = -∇U`, и 2D/3D/smooth-min SDF примитиви с точни аналитични нормали и Lambert осветление.

---

## Категория L — Първокласен Унифициран `datalog` Блок (Flix-стил + Reverse-Mode Диференцируем Datalog) & Екосистемна Миграция

### L1. Първокласен `datalog` блок в езика (AST, Sema, Стратификация, Unified MIR & `grad` през Datalog)
- **Статус:** `[x] завършено` (`compiler/syntax/{ast,lexer,parser}.fc`, `compiler/sema/{datalog,check}.fc`, `compiler/analysis/graph.fc`, `compiler/mir/{datalog,lower,hash,mir_test}.fc`, `std/datalog/compile_test.fc`) | **Сложност:** `L`
- **Реализация:**
  - **Синтаксис (контекстуална ключова дума `datalog`, 0 счупвания):**
    - `datalog { ... }` (булев по подразбиране), `datalog[256]` (капацитет shorthand с `bool` тегло), `datalog[W]`, `datalog[W, hops]`, `datalog[W, hops, cap]` с поддръжка за `bool`, `f32`, `f64` и произволен `algebra.Semiring` тип.
    - Факти (`pred(a, b) [= w].`), поточно захранване от FinCore слайсове/масиви (`sanctioned(x) <- sanctioned`, `transfer(f, t, a) <- transfers`, `transfer(f, t, a) <- for e in transfers { (e.From, e.To, e.Amt) }`), Horn правила с реални FinCore `const` стойности, `pure` функции-гардове и стратифицирана негация (`alert(acc) :- tainted(acc), !whitelisted(acc), isHighRisk(acc).`), `query pred(k)`, zero-GC sink **`emit alert -> out`** (1-колонни `[]T` и многоколонни `[]StructT`, връща `usize` брой записани елементи), zero-cost Tier-1 ефектен sink **`emit alert -> OnAlert`**, както и блоковата форма `emit pred(v0, ...) [= w] { body }`.
  - **Sema, Стратификация и Tooling:**
    - `compiler/sema/datalog.fc`: пълно извеждане и проверка на арности и типове на колони, range-restriction, `pure`-only гардове (`E5001`), защита срещу запис в `const []T` (`E2014`), и **Bellman-Ford стратификация на негацията** (self и mutual цикли) с точна диагностика `^~~~` директно върху проблемния `!neg(...)` атом.
    - `compiler/analysis/graph.fc` + `compiler/mir/hash.fc`: `finc query callers/callees/affected-tests` и content-addressed MIR SHA-256 хеширането виждат всички FinCore функции и константи, викани вътре в `datalog` правилата!
  - **Двурежимен `package mir pure` lowering (`compiler/mir/datalog.fc`):**
    - **Режим A (Static-Key Диференцируем / Semiring Datalog):** полу-наивно разгъване на фиксирания Herbrand фронт в плосък скаларен `f64`/`f32` MIR (0 цикли, 0 heap), така че **reverse-mode `grad(fn, w0, w1)` диференцира директно през `datalog[f64, 4]` логически правила в един обратен пас!** (`TestFirstClassDatalogPureGuardsAndNeuroSymbolicTraining`: невро-символично обучение с `ad.NewAdam2` до `< 1e-8`).
    - **Режим B (Dynamic Relational Datalog):** стеково алокирани фиксирани таблици (`AddrLocal` + `IndexAddr`), споделени константни локали (`WCSE < 32 KiB`), `<- slice` / `<- for` ингестия, стратифицирани fixpoint цикли, equi-join, произволни `pure` FinCore гардове, `!neg`, `query`, `emit -> out` (bounds-checked `usize`), `emit -> EffectOp` (Tier-1 MIR effect inlining) и `emit { ... }` — **0 промени по бекендите**, верифицирано крос-таргетно на x86-64, Wasm32 (Node.js), RP2040 Thumb-16 и `mir.EvalVM` (`TestL1FirstClassDatalogCrossTargetMIR`).
  - Допълнителни подобрения: `SymConst` lowering в `compiler/mir/lower.fc` за типизирани пакетни константи + AVR MIR code-size оптимизации в `compiler/codegen/avr_mir.fc` (спестени 162 B Flash, `tetris/avr_bot` 28642/28672 B).

### L2. Екосистемна миграция (`streams`, `tetris`, `protobuf`)
- **Статус:** `[x] завършено` (`streams/topology/{fraud,fraud_test}.fc`, `tetris/shaders.fc`, `protobuf/schema.fc`) | **Сложност:** `M`
- **Реализация:**
  - **`streams`:** `EvaluateHighValueAlerts` използва първокласния `datalog[256]` блок с реална `pure` FinCore функция `isSuspiciousAccount`, `const HighValueMinAmount`, `!whitelisted(acc)` и zero-GC `emit alert -> out`; `FraudRiskScore` + `CalibrateFraudWeights` обучават теглата на multi-hop fraud риск модел чрез `grad` през `datalog[f64, 4]` + `ad.NewAdam2`.
  - **`tetris`:** `tetris/shaders.fc` (Mode 1 3D фасетирани плочки) замества ръчното осветление с гладък rounded-box SDF (`tileBevelSDF`) + **точни аналитични GPU повърхностни нормали чрез reverse-mode MIR `grad`** (`tileBevelNormalX`/`tileBevelNormalY`), компилиращ се към WGSL, SPIR-V, Web и Win64 (докато `tetris/game` запазва компактния цикъл заради 28 KiB Flash бюджета на `avr_bot`).
  - **`protobuf`:** `schema.fc` (`Message` и `Extension`) вече извиква `compileError(...)` при липсващо съобщение или extension в `.proto` схемата вместо тихо да връща празна структура.

---

## Категория M — Векторен `grad` & Втори производни (`HVP`), DBSP Z-Set / Tropical `datalog`, `std/physics`, `std/dsp`, `finc audit` & D3 Check Cache

### M1. Векторен `grad([N]f64)` / `jvp([N]f64, [N]f64)`, точни 2-ри производни (`jvp(grad(f))` = HVP) и `@compute` GPU AD
- **Статус:** `[x] завършено` (`compiler/sema/check.fc`, `compiler/mir/{lower,ad}.fc`, `std/ad/ad_test.fc`) | **Сложност:** `M`
- **Реализация:**
  - `grad(f, p)` и `jvp(f, p, v)` вече поддържат фиксирани масиви `[N]f64` / `[N]f32` (`1 <= N <= 16`) чрез compile-time скаларизация (`adArrParamSym`/`adTryConstIndex` + `comptime for` индексиране), диференцирайки в един обратен пас и връщайки `[N]f64` (`TestVectorGradAndSecondOrderHVP`: 6D оптимизация с `AdamN[6]` до `< 1e-8` градиентна норма).
  - Композицията `jvp(grad(f))` изчислява точни **второредови Hessian-Vector продукти (`HVP`)** в чист MIR (`HVP_x = 36`, `HVP_y = 244` с точност `< 1e-10`).
  - Верифицирано `shader(compute)` с reverse-mode `grad` директно към WGSL и SPIR-V + поправка в `compiler/mir/lower.fc` за пакетно-квалифицирани константи (`SymConst` в `NKSelector`).

### M2. Първокласен DBSP Z-Set (`datalog[i64]`) & Tropical Semiring (`datalog[algebra.MinPlus]`) Datalog
- **Статус:** `[x] завършено` (`compiler/sema/datalog.fc`, `compiler/mir/datalog.fc`, `std/datalog/compile_test.fc`) | **Сложност:** `M`
- **Реализация:**
  - `datalog[i64]` / `datalog[i32]` въвежда нативна **DBSP Z-Set алгебра** (умножаване на кратности при join, `-1` ретракции, автоматично анулиране `+1 + (-1) == 0`, retraction-aware anti-join `!pred(...)` и пропускане на нулевите тегла при `emit`).
  - `datalog[algebra.MinPlus, 8]` изпълнява най-къси пътища чрез Semiring методи (`Zero`/`One`/`Add`/`Mul`) директно в Единния MIR (`TestFirstClassSemiringMinPlusAndZSetRetractions`).

### M3. `std/physics` (Диференцируема физика, 3-звенна роботика IK, траектории, 3D SDF) & `std/dsp` (Диференцируем IIR/FM аудио синтез)
- **Статус:** `[x] завършено` (`std/physics/{physics,physics_test}.fc`, `std/dsp/{dsp,dsp_test}.fc`, `Makefile`) | **Сложност:** `M`
- **Реализация:**
  - `std/physics` (`package physics pure`, 0 `libm`, 0 GC): диференцируема тригонометрия (`Sin64`/`Cos64`/`SinPoly64`/`CosPoly64`), 3-звенна роботизирана ръка с инверсна кинематика чрез векторен `grad([3]f64)` + `AdamN[3]` (`315 µs`), 2D управление на траектория покрай препятствие с `grad([4]f64)` (`410 µs`), и 3D SDF raymarching с аналитични `grad` нормали + инверсно възстановяване на радиус (`8 µs`).
  - `std/dsp` (`package dsp pure`, 0 `libm`, 0 GC): диференцируем 1-полюсен IIR филтър (възстановява `alpha = 0.35` за `46 µs`) и FM синтезатор (възстановява едновременно `fc = 1.5` и `modIdx = 0.8` за `326 µs` до `< 1e-6` MSE).

### M4. `finc audit` (Междупроцедурен Security & Capability Taint анализатор) & D3 `finc check --cached`
- **Статус:** `[x] завършено` (`compiler/cmd/audit/{audit_cmd,audit_test}.fc`, `compiler/cmd/check/check_cmd.fc`, `compiler/main.fc`, `.gitignore`) | **Сложност:** `M`
- **Реализация:**
  - `compiler/cmd/audit` е запечатан като `package audit with FS, Env, Stdio` (**0 `Globals`, 0 `Div`, 0 `Exec`** — 23/29 компилаторни пакета без `Globals`, 11-ти компилаторен тестов пакет): открива `HIGH` taint пътища (`Net`/`Env`/`FS` -> `Exec`/`Unsafe`), `MEDIUM` транзитивен `Unsafe` и `INFO` незапечатани `pure` пакети (текст + `--json` + `--strict` за CI).
  - `finc check --cached [--cache-file=...]`: content-addressed SHA-256 кеширане на проверените изходни файлове + таргет + версия за мигновени повторни проверки.

### M5. Differentiable 3D SDF Studio Showcase (`examples/diff_3d_sdf`)
- **Статус:** `[x] завършено` (`examples/diff_3d_sdf/{shaders,main}.fc`, `Makefile`, `.github/workflows/ci.yml`) | **Сложност:** `S`
- **Реализация:**
  - Самодостатъчен FinCore пример, който компилира и вгражда **48 KiB SPIR-V 1.3** и **31 KiB WebGPU WGSL** 3D metaball raymarching шейдъри с точни аналитични `grad` нормали + пуска на живо 3-звенна роботика IK, инверсен 3D рендеринг и FM аудио фитване в един бинари.

---

## Резюме на матрицата (55 предложения)

| Кат. | Брой | Фокус | Ключови "game changers" |
| :--- | :---: | :--- | :--- |
| **A** | 4 | Самодостатъчен `finc` | **A1+A2**: край на `FINCROOT`/`FINCORE_ROOT`, 1 binary навсякъде |
| **B** | 5 | Диагностики & DX | **B1+B2**: богати грешки с имена/типове + `panic` файл/ред/stacktrace |
| **C** | 8 | Език & типове | **C1**: C-style `enum u8/u32`, **C3**: `` `raw strings` ``, **C4**: `for range` |
| **D** | 4 | Модули & екосистема | **D1**: `finc.local` / `--override`, **D3**: `finc check --cached` |
| **E** | 4 | Тестване & fuzzing | **E1**: `finc test ./... -run -json`, **E4**: детерминиран `finc fuzz` |
| **F** | 4 | AI агенти & IDE | **F1**: `finc doc --json`, **F3**: LSP quick-fixes, **F4**: `finc explain` |
| **G** | 4 | Паралелен компилатор | **G1+G2**: паралелен MIR + премахване на `Globals` в `sema`/`codegen` |
| **H** | 4 | Единен MIR | **H1+H2**: 100% покритие + copy-prop/inline + bounds-check elision навсякъде |
| **I** | 4 | Стандартна библиотека | **I1**: 48/48 тестове, **I2**: `RingBuf`/`BitSet`/`StrBuf`, **I3**: `const []byte` одит |
| **J** | 3 | Content-Addressed & Effects | **J1**: MIR SHA-256 + `test --cached`, **J2**: `finc query`/`diff`, **J3**: Zero-Cost MIR Effects навсякъде |
| **K** | 5 | Algebraic Traits, MIR AD & Comptime Datalog | **K1**: `comptime for`/`compileError`, **K2**: Zero-Cost `trait`, **K3**: MIR `jvp`/`grad` (CPU+Wasm+GPU), **K4**: Comptime & Differentiable Datalog, **K5**: `std/ad` |
| **L** | 2 | First-Class Unified `datalog` & Ecosystem Migration | **L1**: Първокласен `datalog[N]` блок (`<- slice`, `emit -> out/EffectOp`, `grad` през `datalog[f64, 4]`, `finc query`), **L2**: Миграция на `streams`, `tetris` (GPU AD нормали), `protobuf` (`compileError`) |
| **M** | 5 | Vector AD/HVP, Z-Set/Semiring Datalog, Physics/DSP & Security Audit | **M1**: Векторен `grad([N]f64)` + 2-ри производни (`HVP`) + `@compute` AD, **M2**: `datalog[i64]` Z-Set & `datalog[MinPlus]`, **M3**: `std/physics` & `std/dsp`, **M4**: `finc audit` + `check --cached`, **M5**: `examples/diff_3d_sdf` |

---

## Предложен ред за обсъждане (една по една)
1. **Категория A (`A1` → `A2` → `A3`)** — самодостатъчност и премахване на `FINCROOT`/`FINCORE_ROOT`
2. **Категория B (`B1` → `B2` → `B4`)** — диагностики, `panic` локации и host stack guard
3. **Категория C (`C1` → `C3` → `C4` → `C5`)** — `enum` с дискриминанти, raw strings, `for range`
4. **Категория D & E (`D1`, `E1`, `E2`, `E4`)** — `finc.work`/`replace`, `finc test ./... -run`, `std/testing`, fuzzing
5. **Категория F (`F1`, `F2`, `F4`)** — агент-ориентирани CLI инструменти
6. **Категория G, H & I** — паралелен MIR/`sema`/`codegen`, 100% MIR паритет, `std/*` довършване
