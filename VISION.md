# FinCore — Манифест и Визия (`VISION.md`)

> **В едно изречение:** FinCore е минимален, мощен системен език за програмиране с **ергономиката на Go**, изграден върху **математическия финитизъм**, който компилира директно до **статичен машинен и целеви код без GC, без `libc` и без външен toolchain** — от 8-битови микроконтролери и GPU шейдъри до WebAssembly и многоядрени сървъри — обединявайки в едно малко ядро **зависими типове с 0-cost erasure (QTT)**, **единни ефекти-като-capabilities с one-shot `resume`** и **двустепенна тоталност (`Total` < `with Guarded`)**.

---

## 1. Защо съществува FinCore (Манифест)

Съвременните езици принуждават програмистите да избират между три компромиса — и после да поддържат различни езици (или осакатени диалекти) за сървър, браузър, микроконтролер и GPU:

1. **Go** дава простота и бърза компилация, но изисква garbage collector, допуска ambient authority, скрити алокации, data races и изтичащи горутини — и за embedded/Wasm изисква отделен компилатор-диалект.
2. **Rust** дава нула GC и безопасност на паметта, но прехвърля сложността върху програмиста чрез лайфтайм анотации (`<'a>`), разцепване на езика (`sync`/`async`, `std`/`no_std`) и липса на алгебрични ефекти и зависими типове.
3. **Зависимо-типизираните и ефектните езици** (Idris 2, Lean 4, Koka, OCaml 5) имат силни типови системи, но разчитат на GC, heap-алокирани затваряния и тежки runtime-и, негодни за предвидим системен и embedded софтуер.

**Основната теза на FinCore:**
Причината тези светове да изглеждат несъвместими е, че приемат **актуалната безкрайност** за даденост — неограничен heap, неограничена рекурсия, неограничено клониране на континуейшъни, неограничен брой нишки.

Когато приемем **математическия финитизъм** като фундаментален принцип — всяко изчисление, ресурс, стек, арена и конкурентна единица има крайна, статично проследима граница — **зависимите типове**, **ефектите-като-capabilities**, **делимитираните one-shot континуейшъни** и **мултикор конкурентността** стават напълно съвместими без GC и работят **по един и същи начин** от 2.5 KiB SRAM до сървъри с десетки ядра.

### Седемте неизменни принципа

1. **Нула GC, нула `malloc`, нула скрити алокации, нула `libc`, нула външен toolchain.** Цялата памет живее на стека, във фиксирани статични буфери, в чистата `std/arena` или в явно резервирана на системната граница памет (`Mem`). Компилаторът генерира директно ELF64, PE32+, Wasm32, AVR/Thumb firmware, SPIR-V и WGSL без `gcc`, `clang`, `libc` или външен линкер.
2. **Мощно и минимално ядро — практичните неща живеят в `std/*`.** Езикът съдържа само примитиви, които *единствено* компилаторът може да гарантира: **3 потребителски вида типове** (`struct`, `enum`, `effect`), зависими типове с erasure (`Type`, `[...]`, `where`), двустепенна тоталност (`Total` < `with Guarded`), `linear`/`scoped`, `defer` и структурирана конкурентност (`scope`/`select`). ОС интерфейсите (`std/fs`, `std/net`, `std/clock`), Flix-подобните региони (`std/region`), ZIO-подобните слоеве, единиците (`std/units`), JSON/Protobuf кодеците и симулациите (`std/sim`) са обикновени библиотеки на FinCore.
3. **Нула ambient authority и нула скрито глобално състояние.** Всяко взаимодействие с външния свят, всяко продуктивно зацикляне (`Guarded`), всяко ниско ниво (`Unsafe`) и всяко глобално състояние (`Globals`) са явни ефекти — проследими на ниво функция и ограничени на ниво пакет (`package p pure` / `package p with ...`).
4. **Ресурсите и континуейшъните са линейни (`1`) и лексикално ограничени (`Scoped`).** Няма `nil` ресурси, няма изтекли конекции, няма висящи нишки, няма двойно затваряне или двойно извикване на `resume` — и без `<'a>` лайфтайм шум.
5. **Един универсален език за всички платформи — различават се само ефектите.** Конструкциите на езика работят **идентично** на всички CPU/VM таргети. Няма `#ifdef`, няма `no_std` диалекти и няма тихо орязани подмножества.
6. **Ергономиката на Go, не академичен шум.** Плосък, четим код — без монади, без effect-row полиморфизъм, без ръчни доказателствени тактики за ежедневни цикли, с автоматично извеждане на ефекти при анонимни closures.
7. **Самохостващ компилатор с единен типизиран MIR и cross-target верификация.** Компилаторът се пише на самия FinCore с верифицирана 3-степенна фиксирана точка (`finc2 == finc3`); всички бекенди се проверяват срещу един и същ differential test suite.

---

## 2. Математическа основа на минималното ядро

FinCore стъпва на **четири формални стълба**, които се композират без дублиране:

### Стълб I: Количествена собственост (QTT: `0 / 1 / ω`) + Лексикални области (`Scoped`)

Всяко свързване носи **крайност на употреба (multiplicity)** $\pi \in \{0, 1, \omega\}$ (*McBride 2016; Atkey 2018; Idris 2*):

| Крайност | Значение | Представяне в машинния код | Примери |
| :--- | :--- | :--- | :--- |
| **`0` (Erased)** | Съществува само при проверка на типове и `comptime` (`[...]`) | **0 байта** (напълно изтрито) | Типове `T Type`, индекси `n usize`, доказателства `where i < n`, региони `r RegionID` |
| **`1` (Linear)** | Консумира се **точно веднъж** по всеки път (`linear type`) | Стойност в регистър/стек, без heap | `Conn`, `Listener`, `Pin[Output]`, **one-shot `resume`** |
| **`ω` (Value)** | Неограничено четене и копиране по стойност | Обикновени байтове (`struct`, `[N]T`, `enum`) | `u8..u64`, `f32`/`f64`, `bool`, `string`, фиксирани буфери |

Ортогонално на това, второкласните стойности (`*T`, `[]T`, `string`, `scoped type`, `effect` evidence, `resume`) имат **лексикална дълбочина (`Scoped`)** и не могат да избягат в по-дългоживееща област или в глобална променлива.

### Стълб II: Зависими типове на световно ниво (без `Code`/`El` баласт)

Езикът има **един синтаксис за типове и стойности** със стратифицирани вселени (`Type 0 : Type 1 : Type 2`, избягвайки парадокса на Girard–Hurkens), като `Type` е съкращение за `Type 0`:

1. **Π-типове (зависими функции):** параметрите в `[...]` (erased) и `(...)` (runtime) са видими в следващите параметри и във връщания тип. Чисти Total функции могат да връщат `Type` (напр. `type OrderV2 = pb.Message(proto, "Order")`, `func PayloadType(tag u8) Type`).
2. **Първокласни refinement типове (`T where P`):** навсякъде — в алиаси, полета и зависими return типове (`(n usize where n <= len(dst), err error)`), както и структурни ограничения върху типове (`Type where self.Hash() u64`).
3. **Зависими структури (Σ-типове):** поле в `struct` може да зависи от предходно поле (`Matrix{Rows, Cols, Data []f64 where len(self) == Rows * Cols}`, `Frame{Len, Data [Len]byte}`, `Packet{Tag, Payload PayloadType(Tag)}`).
4. **Индексирани `enum`-и (GADTs):** всеки вариант фиксира точния си индекс (`IntLit(i64) -> Expr[i64]`), а `match` автоматично стеснява индекса и изключва невъзможните клонове.
5. **Бърз, детерминистичен NbE + линеен аритметичен prover (без SMT):** автоматично доказва `i < n`, `n <= len(dst)`, `m + n == n + m` и сгъва Total функции на ниво типове.

### Стълб III: Двустепенна тоталност (`Total` < `with Guarded`) + `Unsafe` / `Globals`

$$\text{Слой 1 (Типове и } \texttt{comptime}\text{: Pure Total)} \;\subset\; \text{Слой 2 (}\texttt{Total}\text{ по подразбиране)} \;\subset\; \text{Слой 3 (}\texttt{with Guarded}\text{ — продуктивна коиндукция }\triangleright\text{)}$$

- **Няма `Div` и няма `driver`.** Всяка функция по подразбиране е **Layer-2 Total** (проверени цикли и `decreases(...)` рекурсия чрез $O(V+E)$ Kosaraju SCC).
- **`with Guarded` (`E4006`):** допуска неограничени event loop-ове и коиндуктивна рекурсия, **само ако** всеки цикъл (и всяка директна или взаимна рекурсивна примка) минава през продуктивна стъпка `▷` (блокиращ I/O, `Clock.Sleep`, `FiberPark`/`FiberYield`, блокиращ `select`, операция на `effect` или продуктивна `Guarded` функция). Това елиминира 100% CPU spin бъгове при компилация.
- **`with Unsafe`** (сурови указатели, MMIO, `extern` FFI) и **`with Globals`** (пакетни mutable `var`) са напълно ортогонални.

### Стълб IV: Единни ефекти = Capabilities + ZLayers + One-Shot `resume`

> **Във FinCore няма отделно `capability` и отделно `effect` — има само `type Name effect { ... }`.**

- **Един вид декларация за 4 задачи:**
  1. **OS и потребителски capabilities** (`std/fs`, `std/net`, `std/clock`, `std/signals` като обикновени `effect` пакети над коренния `Syscall`/FFI).
  2. **Автоматично Go-style стесняване (attenuation):** ако `Net ⊇ ConnIO` (по embedding или структурно съвпадение на операциите), функция `with Net` извиква функция `with ConnIO` **директно, с 0 boilerplate**.
  3. **Плосък multi-`handle` и именувани `scoped` инстанции:**
     - Имплицитно (90% от кода): `handle { ... } with Clock { ... } with Log { ... }`
     - Именувано (при 2 инстанции на един и същ ефект): `handle (a ReadFS, b ReadFS) { ... } with a { ... } with b { ... }`
  4. **ZIO-подобни Layers без нова концепция в типовете:** обикновена функция `func WithPostgres(body func() error with DB) error with Net, Config` + `defer conn.Close()`, композирана плоско чрез Koka-style `with expr` захар:
     ```go
     func main() error with FS, Net, Clock {
         with WithConfig("app.conf")
         with WithPostgres()
         with WithMetrics()
         return runServer()
     }
     ```
- **Автоматично извеждане на ефекти за анонимни closures:** топ-ниво функциите декларират `with ...` явно, но анонимните `func(...) { ... }` извеждат ефектите си от тялото и контекста (`conns.Go(func() { handleConn(drain, conn) })`).
- **Линейно one-shot `resume` + тристепенно 0-GC снижаване:** tail-resumptive → пряко извикване (0 overhead); abort → LIFO `defer` unwind; suspend/yield → статично ограничен fiber стек.
- **0-cost `defer` + `std/region`:** `defer` остава в ядрото за 0-байтов effectful cleanup (`defer net.ConnIO.Close(conn)`), а Flix-подобните региони (`Region[r]`, `Arena[r]`, `Handle[r, T]`) се реализират чисто като библиотека `std/region` върху зависимите типове.

---

## 3. Само 3 потребителски вида типове (и нищо излишно)

| Вид декларация | Роля |
| :--- | :--- |
| **`type Name struct { ... }`** | Данни и зависими Σ-типове (опционално `scoped` или `linear`) |
| **`type Name enum { ... }`** | Сумарни типове, C-enums (`enum u8`) и индексирани GADTs |
| **`type Name effect { ... }`** | Capabilities, attenuation, DI/layers и алгебрични ефекти с `resume` |

Всички останали абстракции (constraints `Type where ...`, физични единици `Qty[m, kg, s]`, Type Providers `pb.Message(...) -> Type`, OS пакети `std/fs`/`std/net`, Flix региони `std/region`, ZLayers) се изграждат **над тези 3 вида** без нови ключови думи.

---

## 4. Ергономия: как изглежда минималният FinCore

### 4.1. Зависими типове, Σ-структури и GADTs
```go
type NonZero         = usize where self > 0
type Index[n usize]  = usize where self < n

type Matrix struct {
    Rows NonZero
    Cols NonZero
    Data []f64 where len(self) == Rows * Cols
}

func (m const *Matrix) At(r Index[m.Rows], c Index[m.Cols]) f64 {
    return m.Data[r*m.Cols + c] // 0 runtime bounds check!
}

type Expr[T Type] enum {
    IntLit(i64)                              -> Expr[i64]
    BoolLit(bool)                            -> Expr[bool]
    Add(Expr[i64], Expr[i64])                -> Expr[i64]
    If[U Type](Expr[bool], Expr[U], Expr[U]) -> Expr[U]
}
```

### 4.2. Единни ефекти, автоматичен attenuation и TCP Echo Server
```go
func writeAll(c *net.Conn, data const []byte) error with net.ConnIO {
    for rem := data; len(rem) > 0; decreases(len(rem)) {
        n, err := net.ConnIO.Write(c, rem) // n usize where n <= len(rem)
        if err != nil { return err }
        if n == 0 { return net.ErrZeroWrite }
        rem = rem[n:] // 0 runtime bounds check!
    }
    return nil
}

func handleConn(drain scope.CancelToken, conn net.Conn) with net.ConnIO, Guarded {
    defer net.ConnIO.Close(conn)
    var buf [BufSize]byte
    for {
        if drain.Done() { _ = net.ConnIO.CloseWrite(&conn); return }
        n, err := net.ConnIO.Read(&conn, buf[:], IdleTimeout)
        if err != nil { return }
        if err := writeAll(&conn, buf[:n]); err != nil { return }
    }
}

func main() error with net.Net, signals.Signals, Guarded {
    ln, err := net.Net.ListenTCP("0.0.0.0:8080")
    if err != nil { return err }
    defer net.Net.CloseListener(ln)

    drain, stop := signals.Signals.Notify(SIGINT, SIGTERM)
    defer stop()

    scope conns := scope.New[MaxConns]() {
        for {
            if drain.Done() { break }
            conn, err := net.Net.Accept(&ln, IdleTimeout)
            if err != nil { continue }
            conns.Go(func() { handleConn(drain, conn) }) // извежда with ConnIO, Guarded!
        }
    }
    return nil
}
```

---

## 5. Универсалност по таргети и Червени линии

### 5.1. Езикът vs Средата
- **100% универсално ядро** на `x86_64`, `aarch64`, `Wasm32`, `Thumb/RP2040`, `AVR`: `struct`, `enum`/`match`, зависими типове, `defer`, `?`, closures, `effect`/`handle`/`resume`, `scope`, канали, `select`.
- **Единствената разлика между платформите са ефектите:** Native OS (`Net`, `FS`, `Clock`, `Signals`, `Exec`), Web (`Canvas`/`WebGPU`, `WebSocket`), Embedded (`MMIO`, `GPIO`, `USB`, Flash/SRAM WCSE), GPU (`SPIR-V`/`WGSL` = чист Слой 2 Total).
- **Нула тихи диалекти (`E6001`):** нито един бекенд не игнорира MIR конструкция тихо.

### 5.2. Червени линии (Anti-Goals)
1. **Никакъв GC, никакво `libc`, никакъв скрит `malloc`, никакъв външен C toolchain.**
2. **Никакъв SMT солвър (Z3) в компилатора** — проверката на зависими типове и тоталност остава мигновена и 100% детерминистична (NbE + линеен prover).
3. **Никакъв синтактичен баласт** — без `<'a>` лайфтайми, без `Div`/`driver`, без дублиращи се механизми (`capability` vs `effect`, `Code`/`El` vs `Type`).
4. **Никакви multi-shot континуейшъни** — само линейни one-shot континуейшъни.
5. **Решенията се валидират върху реални програми** (`edit`, `pi`, `streams`, `tetris`, `avr`, `rp2040`, `audio`, `pg`, `kafka`, `protobuf`, `window`, `vulkan`, `flash`).

---

## 6. Пътна карта към FinCore v1.0 (Minimal & Dependent Core)

| Вълна | Статус | Фокус | Ключови доставки |
| :--- | :--- | :--- | :--- |
| **Вълна 1** | **Готова** | Синтаксис на единните ефекти и ергономия | `type Name effect { ... }`, квалифицирани `Effect.Op(...)`, плосък multi-`handle { ... } with E1 { ... } with E2 { ... }`, Koka `with expr` ZLayer захар, автоматично извеждане на ефекти в closures, почистване на мъртвия `TYEffDiv` |
| **Вълна 2** | **Готова** | Структурни ефекти и олекотяване на компилатора | Go-style структурно съвпадение `Net ⊇ ConnIO` + effect embedding + автоматично evidence стесняване, именувани `handle (a E, b E)` с scoped escape защита, премахване на `Slot[T]` (`AcquireSlot`/`ReleaseSlot`) |
| **Вълна 3** | **Готова** | Зависими типове на световно ниво | Стратифициран `Type` (`Type 0 : Type 1 : ...`) + директни типови функции, полиномен `DimExpr` нормализатор (асоциативност/комутативност/дистрибутивност/съкращаване), `Type where self.M(...)`, първокласни `T where P`, зависими Σ-структури, зависими return postconditions, индексирани GADTs с index narrowing и dead-arm elimination |
| **Вълна 4** | **Готова** | Минимален компилатор, богата `std/*` и пълна екосистемна миграция | `std/region` (Flix-стил именувани региони + generic `defer`), премахнати legacy `trait`, `effect Name {`, `type ... capability`, `Code N`/`El(...)` (само 3 потребителски вида: `struct`, `enum`, `effect`), `std/cap/effects.fc` + `std/os/effects.fc` (чисти Linux `Syscall` ZLayers за `FSEff`/`ClockEff`/`StdioEff` + 0-syscall mocks), Tier-1 `if/else` tail-resume и Tier-2/3 non-prefix narrowing, мигриран самият компилатор (`compiler/cli` с `DiagSink` ефект + зависими return типове, `lsp`/`doc`/`explain`), мигрирани и верифицирани всички 14 репозитория (`fincore`, `audio`, `avr`, `edit`, `flash`, `kafka`, `pg`, `pi`, `protobuf`, `rp2040`, `streams`, `tetris`, `vulkan`, `window`) |
