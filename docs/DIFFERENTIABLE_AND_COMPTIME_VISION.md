# FinCore: Comptime DSL-и, Алгебрични Traits и MIR-Level Диференциране

Този документ събира архитектурната визия и индустриите, които се отключват за FinCore при обединяването на три фундаментални езикови механизма върху съществуващия `pure` / Layer-2 Total / Единен MIR компилатор (`v0.24.0+`).

---

## 1. Обединяващата математическа теза

На пръв поглед **инкременталният Datalog (DBSP)** (използван в `streams` и `std/datalog/dbsp.fc`) и **автоматичното диференциране (AD)** изглеждат като два различни свята. Всъщност те са **две инстанции на една и съща алгебрична структура** (диференциални категории / *Incremental $\lambda$-calculus*):

| Концепция | Автоматично диференциране (AD) | Инкрементален Datalog (DBSP) |
| :--- | :--- | :--- |
| **Пространство на промените** | Непрекъснато (вектори / дуални числа `dx`) | Дискретно ($\mathbb{Z}$-множества от `+1`/`-1` делти) |
| **Основен оператор** | Производна $Df$ (`jvp` / `vjp` / `grad`) | Потокова производна $Q^\Delta = D \circ Q \circ I$ |
| **Верижно правило (Chain Rule)** | $D(f \circ g) = Df \circ Dg$ | $(Q_1 \circ Q_2)^\Delta = Q_1^\Delta \circ Q_2^\Delta$ |
| **Правило на Лайбниц (Product Rule)** | $(u \cdot v)' = u'v + uv'$ | $\Delta(A \bowtie B) = \Delta A \bowtie \Delta B + A_{t-1} \bowtie \Delta B + \Delta A \bowtie B_{t-1}$ |

### Защо FinCore е уникално позициониран (дори пред Rust, C++ и Python)

1. **`pure` + `const []T` + нула `Globals`:** Компилаторът *вече* статично доказва, че дадена функция е чиста математическа трансформация $f : X \to Y$ без скрити странични ефекти и aliasing мутации — основният източник на бъгове в C++/Rust Enzyme и Python AD.
2. **Layer-2 Total (`decreases`) + статичен WCSE стек:** Всеки цикъл има статично доказана горна граница → **дори Reverse-Mode AD (backpropagation) може да се компилира с WCSE-доказан, фиксиран стек без heap-алокиран autograd tape** (zero-GC, нула `malloc`).
3. **Единен MIR → 7 бекенда:** Една-единствена MIR трансформация автоматично работи на **x86-64 (Linux ELF64 / Windows PE32+)**, **Wasm32**, **WebGPU (WGSL)**, **Vulkan (SPIR-V)** и **микроконтролери (RP2040 Cortex-M0+, AVR)**.

---

## 2. Трите фундаментални езикови механизма (Категория K)

### K1. `comptime for` (compile-time разгъване) + `compileError(...)`
- **Проблем:** Днес `Code 0` + `El(...)` позволява comptime синтез на *типове* (както в `protobuf/schema.fc`: `type Order = El(protobuf.Message(embed("order.proto"), "Order"))`), но за DSL-и, които описват и **изчисления** (Datalog правила, SQL заявки, бинарни протоколи, regex/парсери), липсва compile-time специализация на контролния поток.
- **Решение:**
  - `comptime for` (аналог на Zig `inline for`): разгъва цикъла по време на компилация върху `const` масив/структура (`plan.Ops[i]` или `0..fieldCount[T]()`), след което MIR constant folding изрязва мъртвите клонове до **100% специализиран машинен код без runtime interpreter loop и без генерирани файлове**.
  - `compileError(msg)`: позволява на `comptime` компилатори да спират компилацията с истинска FinCore диагностика (напр. при нестратифицирана негация `p(x) :- !p(x)` в `.dl` файл или невалидна `.proto` схема).
- **Бонус — по-чист заместител на Rust `#[derive(...)]`:** В комбинация с вече наличната структурна рефлексия (`fieldCount`, `fieldOffset`, `fieldKind`, `fieldTag`), една 10-редова generic функция с `comptime for` автоматично генерира `Equal`, `Hash`, `AbelianGroup`, JSON/Protobuf кодеци и тангенти за *всяка* структура — без proc-macros (`syn`/`quote`) и без забавяне на компилацията.

### K2. Потребителски алгебрични `trait`-ове (100% мономорфизирани, 0 vtable)
- **Проблем:** Вградените ограничения (`any`, `Equal`, `Ordered`, `Numeric`) не позволяват дефиниране на математически договори. В резултат `std/datalog/dbsp.fc` хардкодва теглата като `i64`.
- **Ключови алгебрични интерфейси:**
  - **`AbelianGroup` (`Zero`, `Add`, `Neg`):** комутативно натрупване (независимо от реда при Kafka/out-of-order събития и `NewParScope`) + **отмяна (`Neg`)** за ретракции при изтичане от `SlidingWindow`. Позволява един и същ DBSP оператор да работи не само с `i64`, а с `Avg { Count, Sum }`, `Histogram[N]`, вектори и AD градиенти.
  - **`Semiring` (`Zero`, `One`, `Add`, `Mul`):** *Provenance Semirings* (Green et al.) — един и същ Datalog двигател автоматично поддържа класически `Bool`, DBSP `i64`, тропически `MinPlus` (най-кратки пътища), вероятности (`f64`) и `Dual[f32]` (диференцируем Datalog).
  - **`Ring`** (`AbelianGroup` + `Semiring`) и **`Differentiable`** (`Tangent`, `ZeroTangent`, `AddTangent`).
- **Гаранция:** 100% compile-time мономорфизация (нула vtable, нула динамичен dispatch).

### K3. Първокласно MIR-Level Автоматично Диференциране (`jvp` / `vjp` / `grad`)
- **Forward-mode AD (`jvp`):** трансформация върху `compiler/mir`, преобразуваща чиста функция $f(x)$ в $(f(x), df(x) \cdot \dot{x})$ чрез дуална аритметика директно върху `f32`/`f64` MIR инструкции.
- **Reverse-mode AD (`vjp` / `grad`):** за скаларни загуби $L : \mathbb{R}^n \to \mathbb{R}$ с много параметри — преминава назад през MIR с фиксиран, WCSE-доказан стек/буфер (благодарение на Layer-2 Total циклите!).
- **Дългосрочно разширение:** Автоматична дискретна диференциация ($Q^\Delta$) на MIR ниво — директна инкрементализация на чисти функции върху колекции.

---

## 3. Индустрии и приложения, които се отключват на световно ниво

| Индустрия / Домейн | Какво го отключва във FinCore | Конкретни приложения и предимство |
| :--- | :--- | :--- |
| **1. Real-Time Streaming, Fintech & Fraud Detection** | `comptime for` + `.dl` Datalog + `AbelianGroup` DBSP | Единен `fraud.dl` файл вместо ръчни вериги; инкрементални прозорци за `Avg`/`Histogram`/risk scoring с ретракции, суб-милисекундна детерминирана латентност, **0 GC паузи**, `pure` доказателство за ядрото. |
| **2. Диференцируеми шейдъри & 3D графика (Inverse Rendering)** | MIR AD + `@vertex`/`@fragment`/`@compute` → SPIR-V & WGSL | Алтернатива на **NVIDIA Slang / Mitsuba 3 / Taichi** без CUDA и PyTorch: аналитични SDF нормали ($\nabla \text{sdf}(p)$) без finite-difference шум; **3D Gaussian Splatting** и 3D реконструкция от снимки; извличане на PBR материали (`albedo`, `roughness`, `metallic`, `normal map`) — нативно на **Vulkan** и директно в браузъра с **WebGPU**. |
| **3. Количествени финанси (Quant / Pricing / AAD Greeks)** | MIR Reverse-Mode AD + `pure` + Layer-2 Total + `NewParScope` | **Adjoint Algorithmic Differentiation (AAD)** за мигновено изчисляване на финансови „гърци“ ($\Delta, \Gamma, \text{Vega}, \Theta$, XVA чувствителности) върху Monte Carlo / pricing модели — с гарантирана терминация, без GC и с безопасно паралелизиране. |
| **4. Роботика, Дронове & Embedded контролери** | MIR AD + RP2040 Thumb-16 / ARM + WCSE стек | Точни якобиани и градиенти за **MPC (Model Predictive Control)**, **EKF/UKF (Kalman filters)** и обратна кинематика, компилирани без heap и без OS директно за микроконтролери (RP2040 / Cortex-M) или GPU физични симулации. |
| **5. Neuro-Symbolic AI (Differentiable Datalog)** | `Semiring` traits + Comptime Datalog + MIR AD | Системи от класа на **Scallop**: комбиниране на строги логически правила (Datalog) с градиентно обучение (`Dual[f32]` полупръстен) в един `pure`, zero-GC език. |
| **6. Zero-Codegen протоколи, БД и компилирани DSL-и** | `embed(...)` + `Code 0`/`El(...)` + `comptime for` + `compileError` | Protobuf, Datalog, SQL, FIX, ASN.1, бинарни wire формати и state machines без външни codegen инструменти (`protoc`, `souffle`, `ddlog`, `serde_derive`) и без генерирани файлове в Git. |
| **7. Научни симулации и диференцируема физика** | MIR AD + GPU `@compute` (WGSL/SPIR-V) + `std/sim` | Оптимизация на физични параметри, PDE/ODE солвъри и обратни задачи в инженерството директно на CPU/GPU с един и същ source код. |

---

## 4. Препоръчителен ред на реализация

1. **K1: `comptime for` + `compileError`** — най-малката и най-чистата промяна в компилатора; незабавно отключва:
   - zero-overhead `std/datalog/compile.fc` и пренаписване на `streams/topology/fraud.fc` върху истински `fraud.dl`;
   - compile-time специализация на `protobuf/codec.fc` и `std/json` без runtime парсване на тагове.
2. **K2: Мономорфизирани алгебрични `trait`-ове** (`AbelianGroup`, `Semiring`, `Ring`, `Differentiable`) — правят `std/datalog`, `std/flow` и AD истински обобщени без runtime цена.
3. **K3: MIR-Level Автоматично Диференциране (`jvp` → `grad`)** — първо Forward-mode (`jvp` за CPU + GPU SDF нормали / WebGPU), след това Reverse-mode (`grad` с WCSE-доказан zero-GC стек за Inverse Rendering, AAD и роботика).
