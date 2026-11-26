# Whoopsy Mathematical & Physiological Algorithms Specification

> **Reading order.** This file answers *how each number is computed*.
> Previous: **[docs/DATAFLOW.md](DATAFLOW.md)** — which step calls this math, and which writer stores it.
> Screens that draw it: **[docs/PAGES.md](PAGES.md)** · Wire format: **[docs/BLE_PROTOCOL.md](BLE_PROTOCOL.md)**

This document details the open mathematical models implemented in Whoopsy for computing **Recovery**, **Strain**, **Heart Rate Variability (HRV)**, **Sleep Staging**, **Sleep Need**, **Stress Monitor**, **VO₂ Max** and **Steps**.

Two sections are exceptions to the rest, in opposite directions. §6 is the only model whose constant is **not** this app's own and is not fitted to anything this app can see — it is quoted from a published method and cited — and it is the only one whose output the screen labels as an **estimate** rather than a measurement. It also still records WHOOP's own three-tier model and why none of that is implemented. §7 is the reverse case: WHOOP publishes no step model at all, so there is nothing to cite and nothing to fit against, and its two fitted constants are stated as this app's own calibration.

> **Sources.** Other people's reverse-engineering is cited here by **role**, never by project
> name — the community reference, the research reference, the APK reading and the Swift 4.0
> client. Each role resolves to one file under `docs/<project>/`
> holding that project's identity, URLs and verbatim excerpts; the table is
> [`docs/BLE_PROTOCOL.md` § Sources](BLE_PROTOCOL.md#sources). The step counter's material is
> excerpted under [`docs/noop/ALGORITHMS.md`](noop/ALGORITHMS.md).

Two sources feed these models, and the split matters because one of them carries a permission this
app cannot verify. The **WHOOP strap** supplies high-frequency telemetry over BLE (heart rate, R-R
intervals, accelerometer, skin temperature, SpO2) **and the step count** (§7), which is accumulated
from that accelerometer rather than read from HealthKit. **Apple HealthKit** supplies daily
aggregates: SDNN, resting heart rate and staged sleep — and neither a VO₂ max nor a step total,
because this app does not ask to read either. A **WHOOP data export**, imported once through the profile page's `LOGS` pane, supplies three years of the same daily aggregates WHOOP itself computed (HRV, resting
heart rate, SpO2, skin temperature, respiratory rate, sleep stage totals) — plus WHOOP's own
finished Recovery and Strain scores. Which source can feed which model is a real constraint, not a
preference — §2, §4, §5 and §7 state where it binds, and §1 and §3 state what the export does and
does not decide.

---

## 1. Heart Rate Variability (HRV)

Whoopsy records two different HRV quantities. Which one a reading is depends entirely on where it came from — the two are **not** interchangeable:

| Metric | Definition | Source | Typical range |
| :--- | :--- | :--- | :--- |
| **RMSSD** | Root mean square of successive differences | Strap R-R intervals over BLE | ~40 – 90 ms |
| **SDNN** | Standard deviation of all N-N intervals | Apple HealthKit (`heartRateVariabilitySDNN`) | ~20 – 60 ms |
| **RMSSD** *(inferred)* | Same quantity, computed by WHOOP | WHOOP data export, `Heart rate variability (ms)` | ~15 – 99 ms observed |

$$\text{RMSSD} = \sqrt{\frac{1}{N-1} \sum_{i=1}^{N-1} (RR_{i+1} - RR_i)^2}$$

$$\text{SDNN} = \sqrt{\frac{1}{N-1} \sum_{i=1}^{N} (RR_i - \overline{RR})^2}$$

HealthKit exposes **no RMSSD type at all** — SDNN is the only HRV quantity it publishes. Apple's SDNN
arrives already computed and is read as published; it is never passed through the filter below.

### The never-mix rule

SDNN and RMSSD measure different things and are systematically offset, so they must never share a
baseline. Every stored reading therefore carries the metric it was measured with (`HRVMetric` on
`RecoveryMetric`, persisted as `recoveries.hrv_metric`), and every consumer filters history to the
matching metric before doing arithmetic on it — see `RecoveryScoring`, which holds the only such
filter. A baseline pooled across both would sit between two distributions and mis-score every day,
silently, because a wrong z-score is still a number in range.

Cold-start baselines are per-metric (`HRVMetric.coldStartMeanMs` / `coldStartStdDevMs`): RMSSD
65.0 ± 12.0 ms, SDNN 40.0 ± 10.0 ms. The SDNN pair is a **placeholder**, unvalidated against real
Apple Watch data; revise it once the import has run on a device for a few weeks.

### Artifact Rejection & Filtering
* **Physiological Range**: R-R intervals outside 300 ms (200 BPM) to 2000 ms (30 BPM) are rejected.
* **Ectopic Beat Filter**: Each interval is compared against the median of itself and its immediate neighbours **within the same run** — one neighbour at either end, two in the middle — and dropped when it differs from that local median by more than 20%. Failed intervals are **dropped, never interpolated**: there is no interpolation anywhere in the HRV path. Judging the ends as well is deliberate, because the pairs RMSSD is built from are exactly the adjacent beats an end-exempt rule would never inspect.

Both apply only to strap R-R intervals, in `Core/Math/HeartRateVariabilityMath.swift`
(`filterRRIntervals`, `calculateRMSSD`, `calculateSDNN`, `calculatePNN50`).

### RMSSD is computed per contiguous run, and the seam between runs is not a difference

A successive difference is only defined between two beats that were **actually adjacent**, and the
only adjacency the schema can prove is the one inside a single notification: `biometric_samples.timestamp`
is an *arrival* instant (`CLAUDE.md` records this), so two notifications' interval lists are joined by
no known amount of time. `HeartRateVariabilityMath.calculateRMSSD(fromRuns:)` is therefore the entry
point that takes the runs separately, differences each one on its own, and pools the squared
differences:

$$\text{RMSSD} = \sqrt{\frac{\sum_{\text{runs}} \sum_{i} (RR_{i+1} - RR_i)^2}{\sum_{\text{runs}} (n_{\text{run}} - 1)}}$$

`calculateRMSSD(from:)` forwards to it as a single run, so a caller holding one contiguous series is
unchanged. The difference is not academic: two runs of beats alternating ±40 ms about a 500 ms gap
pool to **58.3 ms** across the seam against **40.0 ms** within the runs, and the inflated figure
scores as *calmer* than the night was. Measured, that is 1.083 against 2.0 on a window whose own
score is 2.0.

**One consumer still has the defect**, and it is recorded rather than quietly fixed:
`AnalyzeStressUseCase` gathers its intervals with `samples.compactMap(\.rrIntervalMs)` — one interval
per notification — so the daytime Stress Monitor differences beats that were never adjacent. Fixing
it moves the Stress Monitor's existing numbers, which is a change with its own justification and its
own evidence; the within-sleep model (§5) is built on `fromRuns` and does not inherit it.

### Coverage, and why it is not yet a contiguous series

The strap's Heart Rate characteristic sends several adjacent beats per notification
(`docs/BLE_PROTOCOL.md` §4), and `biometric_samples.rrIntervalsMs` holds that full per-notification list
as of `v8`, and a series stored before `v8` held only the first interval. **No such series is
backfilled**, because a one-element series written as if it were the whole notification would
misrepresent the capture. The series is therefore contiguous **within** a notification and not
across a night, which is why the per-run entry point above exists; the daytime model's single-
interval thinning is the other half of the same limitation, and both are open and recorded here
rather than left to look like properties of the model.

### The imported export is RMSSD, and that is an inference

The third row in the table above is the one claim in this document that is **not** a closed fact. The
export does not name the quantity its `Heart rate variability (ms)` column holds. It is classified as
RMSSD because WHOOP publishes its overnight HRV as rMSSD, and because the imported distribution is
consistent with that: mean $52.5$ ms, SD $10.5$ ms, range $15$–$99$ over 910 nights, which sits in
this document's RMSSD band and reaches values SDNN rarely does. The classification is made in exactly
one place — `WhoopExportImporter`, where `todayHrvMetric: .rmssd` is passed to `RecoveryScoring` and
written to `hrv_metric` — so it can be revised in one edit if the evidence changes.

It matters because of the never-mix rule: this is what decides which baselines the imported days
join. Classified as RMSSD, three years of imported history and every future strap night share one
baseline and the app scores them alike. Misclassified as SDNN, they would join the HealthKit baseline
instead and every z-score either side would be computed between two different distributions.

**What would falsify it**, and how to check: a strap night's own RMSSD should be the same order of
magnitude as the imported values for the same period. If strap RMSSD comes out at roughly twice the
imported figure, the export is not RMSSD and the constant above is wrong. `ios/Tests/WhoopsyTestRunner`
§11 pins the imported distribution; the strap side of the comparison needs a device.

### One HealthKit path not taken

HealthKit also exposes `HKHeartbeatSeriesSample`, which carries true beat-to-beat intervals and
could therefore yield a real RMSSD from Apple data. It is not used: those series are produced only
by the ECG app and by narrow on-demand watch recordings, so their coverage is far sparser than
overnight SDNN, and sourcing one metric name from two provenances would make a baseline's meaning
ambiguous. Revisit only after the never-mix rule is replaced.

---

## 2. Daily & Activity Strain (0.0 – 21.0 Scale)

Strain is a continuous, non-linear metric reflecting both cardiovascular and muscular load. Whoopsy's day model is a modified **Borg-scale exponential integration** over a **heart-rate term** and, since `hr-motion-v2`, a **wrist-motion term** combined with it per 30-second window (§2.a):

$$\text{Total Load} = \underbrace{\sum_{z=1}^5 w_z \Delta t_z}_{\text{five zones}} \;+\; \underbrace{w_0 \, \Delta t_{\text{above rest, below zone 1}}}_{\text{low-intensity band, } w_0 = 1}$$

The low-intensity band is **not a sixth zone**: it credits a heart rate above resting but below zone 1's
floor at weight 1.0 — WHOOP's disclosed weight-1 floor (`docs/PATENTS.md` §1) — while adding no zone
time, so the five band percentages still sum to at most 100. Time at or below resting adds nothing.

**There is no muscular second term in the heart-rate model.** WHOOP's muscular load lives in a separate granted patent family (`docs/PATENTS.md` §1.4) and nothing here computes it: no `V_normalized`, no `w_muscular`, and no `w_cardio` either, since a single summed term needs no weight. What the day model *does* now add is a **wrist-motion term** (§2.a below), which is a different quantity: it is this app's own substitution for muscular work and is calibrated, not recovered.

**Load is scored through two curves, one per timescale.** A day spans ~16 waking hours and a session
spans minutes, so one scaling constant cannot put both a quiet day near WHOOP's no-workout mean and a
short light session at a sensible figure (a 1:48 time ratio). The two are fitted separately over the
same weights:

$$\text{Daily Strain} = 21 \times \left(1 - e^{-k_{\text{day}} \cdot L}\right), \quad k_{\text{day}} \approx 1.085 \times 10^{-5}$$

$$\text{Session Strain} = 21 \times \left(1 - e^{-k_{\text{session}} \cdot L^{\,p}}\right), \quad k_{\text{session}} = 0.005,\; p = 0.55$$

`CalculateStrainUseCase` scores a day with the first; `LiveSessionAccumulator` scores a session with the
second. `k_day` is calibrated so a 16-hour quiet day (`57,600` weighted seconds) scores `≈ 9.8`, WHOOP's
no-workout `Day Strain` mean; `k_session` and `p` are a grid fit to the 673 workouts in the bundled
export (RMSE ≈ 2.17), and the sub-linear power `L^0.55` is what keeps a 20-minute light walk (load
`≈ 1,200`) scoring `≈ 4.6` rather than the `≈ 0.3` the day's `k` would give it.

### 2.a The motion term, and the per-window maximum

**Why it exists.** The heart-rate integral cannot see work that does not raise the rate. Eight hours at
a bench, carrying boxes, or standing in a cold room can keep a wrist below zone 1's floor all day, and
the day then scores what a day on the sofa scores. The strap already measures that work with its
accelerometer — `RecordMotionUseCase` reduces it to one 30-second window per row — so the missing term
is a translation, not a sensor.

**ENMO.** `MotionLoadMath` takes a window's mean magnitude, subtracts gravity and clamps at zero:
$\text{ENMO} = \max(0, \overline{|a|} - 1)$. A still worn strap reads ≈1.0 g because gravity is inside
the vector, and sensor noise below it clamps rather than becoming negative — a negative weight would
subtract load from the day.

**The weight table is this app's calibration, not WHOOP's.** WHOOP publishes neither its all-day motion
weighting nor any non-exercise strain term.

| ENMO | Weight | Typical |
| :--- | ---: | :--- |
| `< 0.02 g` | 0 | still |
| `0.02 – 0.05 g` | 1 | fidgeting, light movement |
| `0.05 – 0.10 g` | 2 | walking, manual work |
| `0.10 – 0.20 g` | 3 | brisk walk, lifting |
| `≥ 0.20 g` | 4 | running, vigorous work |

A window contributes `weight × min(30, sampleCount / 100)` weighted seconds — both motion layouts run
at 100 Hz, so a full window is 3,000 samples and a partial one is credited only for the seconds it
covers. **A weight above 1 is the point**: a table that mapped every moving window to 1 could never beat
the heart-rate low band's `1 × duration`, so the term would be a no-op on every window it was combined
with.

The scale was chosen against one target: a hard eight-hour manual day — 960 windows at 0.05–0.10 g,
weight 2 — is `57,600` weighted seconds, which on the day curve is about **+3 ring points** over a quiet
day already near 9.8. That is the calibration this table is; retuning it means a new algorithm version.

**The combination is a partition, not a sum.** Heart-rate load and motion load use the same unit, and
adding them would charge the same minute twice — a run raises the rate *and* moves the wrist, so
`hr + motion` would score a vigorous hour as though it were two. Over each 30-second window:

$$\text{dayLoad} = \sum_{\text{windows}} \begin{cases} \max(\text{hrLoad}, \text{motionLoad}) & \text{an epoch exists} \\ \text{hrLoad} & \text{no epoch} \end{cases}$$

The maximum rather than the sum, and the window rather than the day: a day-level maximum would let a
hard run cover an afternoon of low-HR manual work. Per window, an elevated heart rate wins its own
window (exercise is measured better by HR) and a still rate loses to a moving wrist (manual work is
measured only by motion). HR intervals are credited to the **earlier** sample's window — where the time
elapsed — so a straddling interval is off by at most its own length and is never double-counted.

**The heart-rate guard stays.** A day with no HR samples returns `nil` and writes no row, however much
motion it holds. Motion modulates a day that has a heart-rate record; it never invents one, because
`averageHeartRate = 0` is not an absence but a rate no worn strap can produce.

**A day with no motion epochs is bit-identical to the old algorithm**, including the order the floats
are summed in — §25 pins the `Double` equality against a verbatim copy of the pre-change loop, so a
refactor that re-associates the sum fails rather than rounds the same.

**What it cannot see.** Wrist motion is not load in the sense the heart is: carrying a heavy bag with a
still arm, cycling with the hands on the bars, and a stationary bike all read much lower than the work
done. The term is an addition that lifts the low end, not a replacement for the cardiovascular
integral, and a day whose only activity is leg work against a fixed wrist still under-scores.

**The pathological ceiling.** Every window of a full day at running weight is
`2,880 × 4 × 30 = 345,600` weighted seconds, which the day curve takes to **20.5 of 21**; a full day at
light-movement weight (`86,400`) is **12.8**. Both are pinned in §25, so the table's reach is a stated
fact rather than a surprise at the top of the ring.

### 2.b Algorithm versions — a row records the formula that produced it

A stored score without its formula is a number nobody can explain later. Every `strains` row now names
the model that wrote it (`strains.algorithm`), and the constants of each model are stored **in the
database** (`strainAlgorithms` locally, `strain_algorithms` on the Worker) as well as here. The wire
carries the name too, because the app computes the row and the server cannot know which formula ran.

**A parameter change is a new version string, a new seed row and a new enum case — never an edit.**
Editing a weight in place would leave every historical row claiming a formula it was not computed with,
which is worse than no provenance at all.

| Version | Formula | Applies to |
| :--- | :--- | :--- |
| `hr-zone-v1` | $L = \sum w_z \Delta t_z + w_0 \Delta t_{\text{low}}$; five zone weights `1 / 2 / 4.5 / 9 / 16`, low-band weight `1`, $k_{\text{day}} = 1.085\times10^{-5}$, first sample `1 s`, gap clamp `5 s`; score $= 21(1-e^{-k_{\text{day}}L})$ | Every row this app computed before the motion term |
| `hr-motion-v2` | The v1 integral + the motion term of §2.a, combined per 30-second window by `max` | The current writer (`StrainAlgorithm.current`) |
| `whoop-export` | WHOOP's own `Day Strain`, stored verbatim | Every imported row (`WhoopExportImporter`) |

**These constants are recorded twice on purpose** — in the catalogue tables and in this section — and a
§25 assertion pins `StrainAlgorithm.current` against the newest catalogue row, so the writer, the
database and this table cannot come to describe three different models.

**A stored row is refreshed only when its input advances.** `strains.scoredThrough` holds the newest
input instant a row included (the later of the newest sample and the newest motion window's measured
edge). `RefreshStrainUseCase` ticks every five minutes, on foreground, and after a drain; it recomputes
a day only when the newest input is later than that watermark, so an unchanged day costs one indexed
read and no write. A day is never frozen at the moment its page was first opened — which is what the
old recompute-on-open rule did — and the last minutes of every day are finalised by the tick that
follows midnight, which revisits yesterday as well as today.

**Imported rows are never refreshed.** `StrainScore.isDeviceScored` is false for a `whoop-export` row,
and the backfill additionally stops at the newest imported day: the export is a contiguous span, so a
day before it is WHOOP's territory even where the export carried no strain for that day. Filling such
a gap with this app's estimate would be the same crossing between a computed and an imported need that
`AnalyzeSleepUseCase` refuses.

**Recovery follows the same rule since `v39`.** `recoveries.scored_through` holds the newest input the
row included — the night's own `scoredThrough`, or the night's end when it carries none, because the
night is the whole of a recovery day's input — and `recoveries.algorithm` names the formula. A day is
re-scored when `RefreshRecoveryUseCase.isOwed` says either the formula is not `RecoveryAlgorithm.current`
or that edge has moved. The one input this watermark cannot see is a **corrected past day**: recovery is
a z-score against the last thirty days that have measurements, so a rewritten baseline row changes
today's score without moving today's edge. Like strain's, that case is answered by the version — a
parameter change is a bump, and so is any change to the window or the guards — rather than by the
watermark.

### 2.b.iv Zone time on the strain page, and the strength figure

Two quantities on the strain page's activity card are not a stored row, and both have a definition rather
than a constant. **Zone time** comes from the one fold — `ZoneTimeMath.totals` over a session's own
heart-rate samples — whenever the app recorded the session, falling back to WHOOP's `HR Zone n %` block
only when there are no samples. The day's figure is the sum over its sessions, measured first, and the
comparison against the trailing thirty-day mean is **withheld when the day's figure was measured**, because
that mean is built from blocks: a comparison across two producers is the same defect as averaging RMSSD
with SDNN. **Strength activity time** is `WhoopActivityCatalog.strengthActivities` — four resistance names
this app defines, because WHOOP publishes the `^` footnote but not its membership in any reproducible form
— summed over the day's session spans. It is the app's figure, and the row says so by being derived here
rather than in the card.

### 2.c Session-RPE — the user's own figure

The heart-rate model cannot see heat, a heavy carry that never raised the rate, or an emotional day the
user trained through. `WorkoutSession.rpe` is a 0–10 perceived exertion, entered from a prompt after the
session ends and editable afterwards, and the sheet offers five words rather than a slider because a
number nobody can reproduce a week later is not a measurement:

| Word | Value |
| :--- | ---: |
| `EASY` | 2 |
| `MODERATE` | 4 |
| `HARD` | 6 |
| `VERY HARD` | 8 |
| `MAX` | 10 |

The value is **local-only** — the wire has no field for it — and it is **never converted onto the 0–21
strain scale or compared with a strain score**: the two are different quantities, and any conversion
between them would be an invented calibration. The one arithmetic is the session-RPE training load,
`RPE × minutes`, shown in arbitrary units on the detail page.

The rating is written by a **second write of the same session** after `end()` has stamped `endedAt`, so
the recorded window never includes the time spent answering the prompt. There is no clear path: `nil`
means *never rated*, and a synced row that arrives without one must not erase a stored value — which is
why `LocalDatabaseManager.writeWorkout` preserves it.

### Zone Weights ($w_z$)
Heart rate is classified into 5 personalized zones based on Heart Rate Reserve ($\text{HRR} = \text{Max HR} - \text{Resting HR}$):

| Zone | % HRR Range | Multiplier Weight ($w_z$) | Intensity Level |
| :--- | :--- | :--- | :--- |
| **Zone 1** | 50% – 60% | $1.0$ | Active Recovery |
| **Zone 2** | 60% – 70% | $2.0$ | Aerobic Base |
| **Zone 3** | 70% – 80% | $4.5$ | Tempo / Threshold |
| **Zone 4** | 80% – 90% | $9.0$ | Anaerobic Capacity |
| **Zone 5** | 90% – 100% | $16.0$ | Maximal Effort |

Both curves asymptote to 21.0. `21` is WHOOP's disclosed display-scale multiplier; the two scaling
constants and the `0.55` power are this app's own fitted values — `docs/PATENTS.md` §1.2 records the
divergence, and §1.5 the `k_day` anchor against WHOOP's no-workout mean.

**The table above is one of three readers of a single array, and the array is the definition.**
`StrainAccumulatorMath.zoneReserveFractions` holds the five pairs; `computeZones` builds each zone's
bpm edges from it, and `zoneReserveBandLabels` derives the `50-59%` … `90-100%` strings the live
session screen prints beneath its band row. Moving an edge means moving all three or none — this
document is the third reader, and it is the only one the compiler cannot check. Two details of the
labels are not decoration. The upper bound prints as `upper − 1` because the percentages name a
**half-open** interval, so `50-59%` is 50% up to but not including 60%; printing `50-60%` beside
`60-69%` would show 60 in two bands at once. The last band is the exception: its ceiling *is* the
reserve, which is `maxHR`, so nothing lies above it to exclude and it closes at `100%` rather than
`99%`.

**The five bands are also drawn as one scale, and there the two ends matter rather than the edges.**
`StrainAccumulatorMath.bandScalePosition(forHeartRate:zones:)` answers where a reading sits on the
five bands laid end to end, as a `0…1` fraction of the scale's width — which is what the live session
screen's mark is placed by. It reads the scale's two ends off the **zone table it is handed** (zone 1's
`lowerBpm` and the last zone's `upperBpm`) rather than recomputing them from `zoneReserveFractions`,
and that is not a style choice: `computeZones` floors the reserve at 20 bpm, so on a profile whose
`maxHR − restHR` falls under that floor the fractions and the table no longer describe the same scale,
and a mark placed against a re-derived span would sit on bands the session was never scored on. The
clamp is the ordinary case rather than an edge — a heart rate at rest is below zone 1's floor by
construction, so a worn strap at rest draws at the left edge — and the right edge is `maxHR`. A table
that cannot define a scale (empty, or with a non-positive span) returns `0` so no caller can divide by
its own zero; `computeZones` never produces one.

### Strain is strap-only, and HealthKit must not feed it

The integrator assumes a sample roughly once per second: each step contributes
$\min(5.0, \Delta t)$ seconds of zone time, and the day's duration is taken as `sampleCount / 60`.
Apple Watch heart rate is sampled every **1–5 minutes**, so every interval clamps to the 5-second
ceiling and a full day contributes a few hundred seconds of zone time instead of ~12 hours.

Because $21 \times (1 - e^{-k \cdot \text{Load}})$ saturates, under-integration does not produce an
obviously broken output — it produces a *plausible low number* (a wrong 3.4 rather than an error),
which is worse than no reading at all. HealthKit also has no accelerometer type — though that costs
this model nothing, since the integrator has no muscular term to feed with one. Strain therefore
remains strap-driven, and a HealthKit strain path would require a different algorithm over `HKWorkout`
windows rather than this one fed with coarser data.

### Imported strain days are WHOOP's number, not this formula's output

The data export carries **no heart-rate time series at all** — it holds one row per day, so the
integrand above has nothing to integrate. Its `Day Strain` column is WHOOP's own finished score, and
that is what `WhoopExportImporter` writes to `strains.strainScore`.

This is the one place in the app where a stored strain value was **not** produced by
`StrainAccumulatorMath`, and it is stated plainly here because it is otherwise invisible: the column
holds a number in the same $0 \dots 21$ range, and a reader has no way to tell which of the two
produced it. Two consequences follow.

* The imported score is a **different algorithm's output**. It is not comparable term-for-term with a
  strap day's, even though both saturate at 21. Where the two meet in a chart, the older half is
  WHOOP's model and the newer half is this one.
* There is **no zone breakdown**, because a distribution cannot be recovered from a total. The
  imported rows carry `averageHeartRate` and `maxHeartRate` — real measurements from the same row —
  but `StrainScore.zones` is empty for every one of them, and `StrainDashboardView` renders that
  absence rather than a stand-in.

### Zone time on the strain detail page is WHOOP's measurement, read out of `workouts.csv`

The strain detail page draws two zone rows, `HEART RATE ZONES 1-3` and `HEART RATE ZONES 4-5` — the
page's other two rows are not zones and are not this section's subject — and they are
**the one place in this app a zone figure reaches a screen** — so it is worth being exact about what
they are and are not. They are not the zone integral above, and they are not a `%HRR` classification
of anything this app measured. They are WHOOP's own `HR Zone 1 %`…`HR Zone 5 %` columns out of
`workouts.csv`, one block per logged workout.

**Percentages are the file's unit, and the conversion is one multiplication.** A workout's zone
seconds are

$$\text{zoneSeconds}(a \dots b) = \frac{1}{100}\sum_{z=a}^{b} \text{pct}_z \;\times\; (\text{end} - \text{start})$$

and a day's two rows are the sum of those over its workouts:
`WorkoutZoneTime.aggregate(_:)`. The percentages are stored rather than the seconds (`v14`'s
`hr_zone_percents`), so the file's own resolution is preserved and no derived duration is baked into
a row — `endedAt − startedAt` is already there.

Three properties of the data decide what the card may draw, and each is measured over the bundled
file rather than assumed:

* **The five sum to at most 100** (exactly 100 on 146 of the 673 rows) and often sum well below it.
  The remainder is time below zone 1, which WHOOP publishes no column for. So zones 1–3 plus zones
  4–5 is deliberately **not** the workout's duration, and neither row's figure excludes the other's.
* **Forty-five of the 673 rows are `0` in every band** — a workout that never reached zone 1. Those
  are *measurements*, and they must draw `0:00` rather than the dash an absent block draws. That is
  why the block is `[Double]?` and never a defaulted five-element array: `nil` says *unmeasured* and
  `[0, 0, 0, 0, 0]` says *measured, and none of it in zone*.
* **A workout the app recorded itself has no block at all**, because the live path writes no
  percentages. Its rows are dashes, which is the same answer the CSV's absence gives.

**The resolution is minutes at best and the card prints it that way.** Rounding a workout's own
percentage to a whole second would claim two more digits of precision than the producer had, so the
rows go through `Double.formattedCompactHoursMinutes()` — `0:34`, not `0:34:12`. That rounding is also
what `MetricChange` compares the two columns on, so a figure and its baseline a few seconds apart
print alike and read as the same, which is the honest reading of two `0:25`s.

### Active calories, and why this section says "this app's approximation" rather than a citation

`StrainAccumulatorMath.estimateCalories` is **this app's own heuristic, not a published equation**:

$$\text{kcal} = \max\left(0.5,\ (\text{HR} - \text{HR}_{\text{rest}}) \times 0.014 \times \text{kg} \times 0.07\right) \times \Delta t_{\text{min}}$$

The `0.014` mL·kg⁻¹·beat⁻¹ term is an oxygen-uptake-per-beat figure and the `0.07` converts that to
kilocalories per minute, so the arithmetic is a **VO₂-delta heuristic**: it integrates the heart rate
above resting, scaled by body mass. It is a shape with a plausible constant in it, and no fit against
measured energy expenditure stands behind either number.

**This is not the Keytel equation, and it must not be labelled one.** No Keytel coefficient appears
in the body, no `÷ 4.184` conversion happens anywhere in the function, and Keytel's own regressions
are **sex-specific and take both age and weight** — this app has no sex field and no basis for
choosing between the two forms. A citation attached to arithmetic that does not implement it makes
an unvalidated constant read as validated, which is the one failure this whole document exists to
prevent. The formula stays as it is because it is what `CalculateStrainUseCase` computes, so
changing it would move every stored calorie figure this app has written.

Three properties of the function are rules rather than details.

* **`nil` when no body weight has been supplied.** The figure is reported to the user as *their own*
  expenditure, so a defaulted 75 kg would be an invented measurement about a person — the same
  fabrication class as a dash drawn as a zero. The weight comes from `UserProfile.weightKg` through
  `user_profiles.weightKg`, and until the user fills in the profile page every calorie figure in
  this app is correctly absent. **The function takes no `age:` parameter.** An argument nothing
  reads is not a term in the model, and carrying one invites a caller to believe it is.
* **`0.0` is a real reading and not an absence.** At or below resting heart rate the session accrued
  no *active* calories, which a worn strap genuinely reports. The caller distinguishes it from the
  `nil` above, so a session at rest draws `0` and a session with no weight draws `—`.
* **The `max(0.5, …)` floor stands for the resting metabolic term.** A session only exists while the strap is being worn, and a worn strap at rest is still a body with a resting metabolic rate — so this is the one place in this file where a non-zero answer is produced without a measurement of active work behind it.

**The two callers divide by different durations, and the session's is the honest one.**
`CalculateStrainUseCase` passes `samples.count / 60` — a *count* of samples standing in for a span,
which is only seconds if the strap delivered exactly one notification per second. `LiveSessionAccumulator`
passes `Σ min(5.0, Δt)`, the same measured span its own zone percentages are computed against. On a 1 Hz
stream the two coincide exactly; where they diverge, the session screen's figure is the one taken over
time the strap actually reported. The day model's count is left as it is for the reason above — it is
what every stored row already holds. The session reads through this same function rather than
reimplementing it, so the fork is confined to the denominator and the two cannot come to disagree about
the constant.

### Days with no measurement

**A day with no samples is not stored.** `CalculateStrainUseCase`'s empty branch returns `nil` and
writes no row, matching Recovery and Sleep; its measured branch writes `hasMeasurement: true`, so a
returned value always reads back as a measurement.

**A reserved-zero row must not come back, and a reader must still tolerate one.** Rows written
before this rule are on disk holding `strainScore` `0.0` with no heart rates, which is why
`StrainScore.hasMeasurement` stays at all — as reader tolerance, not as a marker any writer sets.
The writer it replaced cost two things: a placeholder row is a day `WhoopExportImporter` skips, so
WHOOP's genuine `Day Strain` for it is never imported, and a day `StrainViewModel` treats as
settled.

The flag is required, and **the score is not the test**. A `0.0` is representable on a measured path:
`WhoopExportImporter` stores WHOOP's own `Day Strain` verbatim, and the export's column is non-empty
on 933 of its 935 rows while holding exactly `0.0` on **two** of them — 2024-06-05 and 2024-12-31,
both genuinely measured (average heart rate 59 and 80). A rule keyed on `score == 0` would have
marked two real measurements as absences. The measured branch computes `hrSum / samples.count` over
a non-empty sample set, so it can never write `averageHeartRate = 0`; that is what makes the *whole
signature* — `0.0` score, `0` average heart rate, no `source` — identifiable, and it is the predicate
`v7_strain_measurement_marker` backfilled on. Most existing rows are measurements, so the column
defaults to `true` and the migration's `UPDATE` corrects the placeholders; the `source IS NULL` clause
is what keeps a row an importer wrote from ever matching, whatever its heart-rate fields hold.

`StrainDashboardView` gates on the flag rather than on the score, so a legacy placeholder renders
`—` instead of a confident `0.0`. Its zone test is `hasMeasurement && !zones.isEmpty`, and both
halves are needed: a row can carry all five zones with every duration at zero, so testing emptiness
alone would draw a bar asserting no time in any zone on a day nobody measured.

### 2.d Time in zone, and an activity's typical time there

**Time in a band is a sample-interval integral, and it has one definition** (`ZoneTimeMath`). Each
sample is credited with the interval since the previous accepted sample — the first is credited `1.0` s,
and an interval longer than `5.0` s is credited as `5.0`, because a strap that stopped notifying was
not measuring the gap — and that interval belongs to the **current** sample's band. A reading of
`0` bpm is refused outright: no worn strap reports it, and admitting it would credit time to a reading
no sensor produced. Time above resting but below zone 1 is **measured and belongs to no band**, so the
five band times sum to at most the measured span and never to the session's wall length.

Three consumers share it and must keep sharing it: the live session's accumulator, the day's Strain
model (whose zone block is a diagnostic beside the score, not an input to it) and the activity page's
completed-session fold.

**A session's band times come from exactly one producer.** An imported session has WHOOP's own
`HR Zone n %` block, and its time is that share of the session's length; a session this app recorded
has no block — the live path writes `nil` deliberately — so its time is the integral above. When both
somehow exist the integral wins, because it is the session's actual readings rather than a percentage
rounded before storage.

**The activity page's grey mark is the mean of that same integral over the last ten sessions of the
same activity** (the window `ActivityBaseline` owns), shown once three of them have samples. It is
built only from measured folds: an imported prior has a percentage and no samples, and letting its
share into the mean would mix WHOOP's producer with this app's inside one figure. The mark is absent
on a row with no time of its own — a comparison with one side missing is withheld.

---

## 3. Recovery Score (0% – 100%)

The Recovery score quantifies physiological readiness as deviations from a personal baseline. The
baseline is a **flat mean and standard deviation over the last 30 days of history** — not an
exponentially weighted moving average, and with no recency weighting. Which thirty days that is, and
which of the resulting means a screen is allowed to print, are the two rules in the subsection
below:

$$\text{Recovery} = 50 + 24 \cdot z_{\text{HRV}} - 18 \cdot z_{\text{RHR}} + \left(\text{clamp}(\text{SleepPerf},\, 0.4,\, 1.2) - 0.70\right) \cdot 20$$

$$\text{result} = \text{round}\left(\max\left(1, \min\left(99,\, \text{Recovery}\right)\right)\right)$$

Where:
* $z_{\text{HRV}} = \frac{\text{HRV}_{\text{today}} - \mu_{\text{HRV}}}{\sigma_{\text{HRV}}}$, computed **within one HRV metric** (§1). Higher HRV increases recovery.
* $z_{\text{RHR}} = \frac{\text{RHR}_{\text{today}} - \mu_{\text{RHR}}}{\sigma_{\text{RHR}}}$. Lower RHR increases recovery. Resting heart rate is metric-independent, so its baseline draws on the whole window.
* $\text{SleepPerf} = \frac{\text{Actual Sleep Duration}}{\text{Target Sleep Need}}$, clamped to $0.4 \dots 1.2$ before use.

There is **no respiratory-rate term**, and the reason is **scope rather than absence**. The strap
does not sense respiration directly, but `RespiratoryRateMath` derives a rate from the R-R series on
the strap path (see **Respiratory Rate (RSA)** in §4) — so a measured input now exists on that path
and the term is still out, because the great majority of days in this app's database are imported
nights carrying WHOOP's own stored rate: introducing the term would re-score all 910 of them through
a model none of them was scored by, moving every historical Recovery figure on the strength of an
estimator this document describes as unvalidatable. A measured input existing on one path is not a
reason to move every number on another.

The output range is $1 \dots 99$, never $0$ or $100$: the score is an estimate drawn from a
statistical window, so a perfect or hopeless reading is not claimable.

### The scoring window, and the baseline a screen may print

Two decisions live here rather than at a call site, because both are wrong in a way that looks right.

**The window is the last 30 days that *have rows*, not the last 30 calendar days.**
`RecoveryScoring.baselineWindow(before:in:)` filters to the days strictly before the day being scored
and *then* takes the trailing `baselineWindowDays` (= 30) — the cap is applied after the filter,
because slicing first would take the wrong thirty. Strictly before, so a day never contributes to its
own baseline. The series handed in must be **oldest-first**, which is what the repositories return
(`order(Column("date").asc)`) and what the importer's chronological walk produces.

**"Strictly before" is a comparison of calendar days, not of instants, and that distinction is
load-bearing because the two callers pass different kinds of anchor.** Rows are keyed on
`startOfDay`, but `WhoopExportImporter` hands a snapped day key while the Recovery screen hands the
`Date` it is displaying — an instant, which on any day this app runs is hours after midnight.
Compared raw, that instant is *later* than the day's own midnight row, so the day falls inside its
own baseline and the printed mean is taken over a different set of days than the score above it. The
two answers are close enough to look alike and are not: on 2026-08-17 the raw comparison gives an
HRV baseline of 53 ms and a sleep-performance baseline of 80%, where the strictly-before window
gives 52 ms and 78%. Both sides are snapped inside `baselineWindow` rather than at the call sites,
so the rule holds for whatever anchor a caller passes.

The distinction is not academic, and it is measured rather than assumed. Over the bundled export, on
the 907 days with a comparable predecessor, **391 days (43%) have a calendar-30 window that differs
from the last-30-rows window**. The mean differs by up to **18.03 ms** (p95 5.59, median 0.40), and
104 days differ by more than 1 ms. The worst case reaches back **172 calendar days** to fill thirty
rows; 420 of 910 HRV days have a gap somewhere in the prior thirty. So the two definitions are not
nearly the same number — they are different baselines, and printing one while scoring against the
other would put a figure under a ring that the ring never saw. A reader must therefore fetch far
enough back for the window to fill: `baselineWindowLookbackDays` = 180 covers every day this app has
data for. A short read does not fail loudly; it silently prints a baseline built from fewer days than
the score above it used.

**A mean is not a baseline until the window held observations, and the scorer no longer substitutes
one.** `BaselineStatisticsMath.baseline` still falls back to a **cold-start constant** on an empty
window — 65 ms RMSSD, 40 ms SDNN, 54 bpm — but **no scoring path reaches that fallback**:
`CalculateRecoveryUseCase` and `WhoopExportImporter` both require `minimumBaselineDays` (= 3) measured
days before a day. The first days are still **measurements**, not absences: their HRV and resting
rate are stored with `hasScore == false` and the reserved `0` that nothing draws, so the window can
build and the fourth day is the first scorable one. A score against a cold-start constant would be a
default dressed as a result. `RecoveryScoring.baselines(history:todayHrvMetric:...)` returns each
mean **and the count it was taken over**, and `Baselines.displayed` withholds a mean below three; the
counts are the whole mechanism, so a caller that read the means directly would print the cold start.

`RecoveryScoring.score(_:)` is built on `baselines(...)`, so the Recovery detail screen's four rows —
HRV, resting heart rate, respiratory rate, sleep performance — print the numbers the score in the
ring above them was computed from, and cannot drift from it. Two narrowings are applied inside
`baselines` rather than by the screen, because a screen that forgot one would print a mean across two
quantities: the HRV mean is filtered to `todayHrvMetric` (the never-mix rule, §1), and the HRV mean
is taken over **measured** days only — the placeholder filter, since a legacy `score: 0` row would
otherwise drag every mean toward zero. Respiratory rate is a mean over the days carrying one (it is
optional and only now produced on both paths, so a window can hold thirty days and no rate at all),
and sleep performance is a mean over the nights handed in, in the **printed** integer percentage —
`SleepSession.sleepSufficiencyPercentage` is an `Int`, so 5 h of an 8 h need is 63, not 62.5.

### Imported days are scored by this same formula

The data export supplies the *inputs* above — an overnight HRV, a resting heart rate, SpO2, skin
temperature, a respiratory rate, and a night's sleep stages — and `WhoopExportImporter` scores every
one of them through `RecoveryScoring`, in chronological order, against the 30 imported days before
it. This is the whole reason the import recomputes rather than storing what it was given: one formula
covers the entire history, so the chart has no seam and this section stays true for it.

WHOOP's own `Recovery score %` column is **deliberately not stored**. A historical day's percentage
in this app will therefore generally differ from what the WHOOP app displayed that day, because the
two are different models over the same measurements. The alternative — storing WHOOP's number for
old days and computing this app's for new ones — would put two incompatible y-axes in one chart and
make every trend line across the join meaningless.

Two properties of the walk are worth knowing when reading old scores:

* **The baseline is the imported window, and the first days are measurements rather than scores.**
  The first three days have no baseline; they are stored unscored and join the window, so the fourth
  is the first scorable day. **No cold-start constant reaches a score**, on the import path or the
  strap path. The coefficient-of-variation floor keeps a thin 1–3 value window from pinning a score
  to the $\pm 4$ clamp once the minimum is met. That is the deliberate difference from
  `Baselines.displayed` above, which is a *display* gate: a one-day window still scores a day, it
  just is not printed as that day's baseline.
* **A day the app already measured is never overwritten.** Imported rows are written only where no
  measurement exists, so a strap day and an imported day can never disagree about the same date.

Finally, a consequence of the formula's sensitivity rather than of the import: the weights above are
$24$ and $18$ per unit of $z$, so **a day two standard deviations out genuinely reaches the clamp**.
On real imported history, roughly a quarter of 910 days sit at $1$ or $99$ — the `±4σ` guard exists
to stop one wild observation dominating, and it binds well before that.

### Days with no measurement

**A day the strap recorded nothing for is not stored.** `CalculateRecoveryUseCase` returns `nil` and
writes no row, so a day with no data is absent from `recoveries` rather than present as a reserved
zero. Nothing is substituted from the user profile. Scoring such a day from
`UserProfile.baselineHrvRmssd` would present a constant as though the strap had measured it, making
an unworn night indistinguishable from an average one, and would overwrite a HealthKit SDNN row for
the same day.

The test the writer uses is the test its readers use. `RecoveryMetric.hasMeasurement` is
`hrvValueMs > 0`, and the guard is that same comparison made against the value **as it will be
stored** — rounded to one decimal, because an RMSSD below $0.05$ ms would otherwise pass on the raw
value and still be written as `0.0`. `HeartRateVariabilityMath.calculateRMSSD` returns exactly `0.0`
when `filterRRIntervals` leaves fewer than two beats, so a guard on the *interval count* is not the
same test: one surviving interval produces a `0.0` ms row that every reader calls unmeasured.

Two rules hang off the marker, and a third party does too:

* **A placeholder is not an observation.** `RecoveryScoring` filters history to measured rows before
  computing any mean or standard deviation. Counting a legacy placeholder would put a $0$ ms HRV and
  a $0$ bpm RHR into the window and drag every subsequent baseline toward them — the day would then
  read as a real measurement of zero rather than as the absence of one.
* **A placeholder is not a score.** Presentation renders one as `—` with no ring rather than as a red
  0%.
* **A placeholder does not block an import.** It says the strap had no data, not that the day is
  finished, so `HealthKitImporter` may fill it with SDNN — the day the strap left unworn is exactly
  the day HealthKit can supply. `RecoveryRepository.getLocalRecovery(for:)` is the query both ask,
  and it exists precisely because "a row is stored" and "a measurement is stored" are different
  questions.

**`RecoveryMetric.hasMeasurement` is reader tolerance, not a marker any writer sets**, because rows
written before this rule are on disk in the placeholder shape — `recovery_score` `0`, `hrv_value_ms`
`0`, `resting_heart_rate` `0`, `spo2_percentage` and `respiratory_rate` `NULL` — and no production
path can create one now. `0` is the reserved value on them because the formula above cannot produce
it (the clamp is $1 \dots 99$), and no HRV or resting heart rate is ever physiologically zero
either. Three independent signals, one meaning.

**All four metrics now report absence the same way: no row, and the optional is the answer.**

| Metric | A day with no measurement is | The test | Where |
| :--- | :--- | :--- | :--- |
| Recovery | **no row** (legacy rows: a row of zeros) | the optional — `RecoveryMetric?`; `hasMeasurement` on a legacy row | this section |
| Strain | **no row** (legacy rows: a row of zeros) | the optional — `StrainScore?`; `hasMeasurement` on a legacy row | §2, *Days with no measurement* |
| Sleep | **no row at all** | the optional — `SleepSession?` | §4, *Nights with no measurement* |
| Stress | **no score and no series** | the optional — `StressDay?` | §5, *Days with no measurement have no score* |

**All four metrics report a day with no measurement as no row, and the optional is the answer.** A
reserved zero is the weaker design: every second reader has to remember to exclude it, and a reader
that forgets imports an unworn day as a real score or plots it as a measured `0.0`. An absent row
cannot be mistaken for data by a reader that forgot the rule. `MetricWeek` encodes all four side by
side, which is what keeps a chart's seven points and a panel's mean from disagreeing about which
days were measured.

### The rolling baseline is a mean, and that is deliberate

The small figure under Home's RHR and Sleep Needed panels is the **7-day mean of that same metric
over the slots that carry a measurement** — not a z-score, not a baseline with a standard deviation,
and not the previous day. It is `nil` below `MetricWeek.minimumBaselineDays` ($3$), the same floor
`StressMath` uses, because a mean of two days is arithmetically defined but is not a baseline.

This is a **display** statistic and nothing scores from it, which is why it is not
`BaselineStatisticsMath` and why the floor is duplicated in `Domain` rather than imported from
`Core`: `Domain` imports only `Foundation` and cannot name `StressMath`. The two constants are
deliberately equal and separately documented for that reason.

The baseline is also **not** a constant from the profile. The strap path learns it from the person's
prior stored needs (`SleepNeedBaselineMath`), with the age band as cold-start/floor context;
`UserProfile.targetSleepHours` is no longer read, and comparing a real imported night against a
profile constant would be comparing WHOOP's own need to a number this app invented.

**On the strap path, no classified night is no recovery at all**: `CalculateRecoveryUseCase` refuses a
day whose session is absent, because the HRV window is the night and an arbitrary eight hours would be
a default window under the same metric tag. The import paths still score a day that carries an HRV and
no night, and what such a day contributes to the session-less term is the sleep *pivot*,
$0.70$ — the one value of that term which shifts the score by zero. Substituting a plausible night
would turn "we do not know how you slept" into a real adjustment.

**The HRV window asks for sixty successive differences, and that is `scorer-v2`.** The anchor is
unchanged — the last deep run, and its end is the instant the patent names — but the window no longer
stops the moment it can be measured. `minimumRMSSDDifferences` (20) is the floor for *a measurement*;
`preferredHRVDifferences` (60) is the floor for *a stable one*, and the backward expansion now walks
until it reaches it, falling back to the whole session when the night cannot supply it. The measurement
gate is untouched, so a night with 20–59 differences still produces a number — from a wider window.

The basis is measured rather than assumed. The export's own history is tightly distributed — a
standard deviation a small fraction of its median — while this app's first nights spread several times
wider, and the cause is the strap's R-R stream: on one night, **22,264 of 22,572 notifications carried
exactly one interval**, so successive differences exist only in the few
hundred multi-beat notifications and a whole night yields about 190 of them. A 20-difference window is
a handful of pairs scattered across the night, which is why sliding thirty-minute windows over that
same night read 21, 39, 51, 64, 191, 196 and 211 ms depending only on which pairs fell inside. Pooled
over the whole night the same nights land on the export's own median.

That night's stored figure was roughly double the baseline mean, and it scored at the model's ceiling
because a z of that size against a short baseline saturates it. Under `scorer-v2` the same night reads
about forty per cent above the mean — a z near 1, and a recovery in the sixties.

### Degenerate-input guards

Both are in `Core/Math/BaselineStatisticsMath.swift` and both exist because their absence produced a
silently wrong score rather than an error:

* **Coefficient-of-variation floor** (`minimumCoefficientOfVariation = 0.05`). A baseline's standard
  deviation is never allowed below 5% of its own mean. Without it, a near-constant history collapses
  the denominator: a series with one repeated value scored a ~500σ deviation from a 0.5 ms
  difference and pinned to the floor while looking like a perfectly ordinary number.
* **Absolute z-score ceiling** (`maximumAbsoluteZScore = 4.0`). One wild observation cannot dominate
  the score.

Cold-start values, used only while the history is empty, live on `HRVMetric` (HRV) and
`RecoveryScoring.coldStartRestingHeartRateStdDev` (resting heart rate).

### Recovery Tiers
* **Green (67% – 100%)**: High readiness, primed for high strain.
* **Yellow (34% – 66%)**: Moderate readiness, maintain baseline volume.
* **Red (0% – 33%)**: Low readiness, focus on active recovery and sleep.

The boundaries are written down once, as the three half-open `Range<Int>` constants on
`RecoveryMetric.RecoveryState` — `greenRange = 67..<101`, `yellowRange = 34..<67`,
`redRange = 0..<34` — which `RecoveryState.init(score:)` is built from. They are ranges rather than
`case 67...100` literals because a **view** prints them: the month calendar's key reads `<34%`, `34%
- 66%` and `>66%` off them (`RecoveryTierLegend.entries`) rather than typing the numbers a second
time, so the key cannot come to disagree with the tier it is describing. The inclusive bounds the
key needs are arithmetic on the range and deliberately not new constants — `>66%` is
`greenRange.lowerBound - 1`, not yellow's lower bound, which is the off-by-one a key that read both
labels as "the same number" would ship.

`RecoveryMetric.state` forwards to the initialiser, and nothing anywhere holds a bare score and
compares against `67` itself — the calendar's key prints `>66%` off `greenRange.lowerBound - 1`
rather than restating it. `RecoveryState.color` (in `Presentation/DesignSystem/`) is the only place a
tier becomes a colour: the Recovery tab's gauge, HRV card and trend chart, Home's recovery ring, and
each day of the month calendar's grid all read through it.

A tier is computed from the **score**, so it is defined only for a measured day: a placeholder row
(`score: 0`, `hrvValueMs: 0`) reports `.red`, and every drawing of it therefore gates on
`hasMeasurement` first, which is why an unmeasured day is `—` with no ring rather than a hard 0% red.

---

## 4. Sleep Staging & Sleep Need

### Sleep Staging (Actigraphy + HR Dips)

**The stillness spine has two sources, and the second is not a relaxation of the first.** The
sleep/wake decision rests on how *quiet* the accelerometer was per 30-second window — a motionless
wrist still reads ≈1 g, because gravity is inside the magnitude. That signal arrives as `R21` motion
records while a phone is connected, and **the strap banks no `R21` in flash** [measured 2026-10-26],
so a phone-away night has no epoch from that path. `R18` body 24 carries mean acceleration X/Y/Z, and
`SampleStillnessMath` folds the second-to-second change into the same 30-second windows on the same
scale (`1 + mean |Δa|`, ≈1.0 at rest), so `motionQuietCeiling` (1.05) and `motionCeiling` (1.25)
apply unchanged.

**They are merged per window, because each describes the windows its producer covered and no more.**
The two producers run on one grid (`MotionEpochGrid.index`), so the spine over a read window is
`motion` where an `R21` epoch exists and `samples` everywhere else; `motion` wins an overlap because
100 Hz per axis is stronger than one averaged vector per second. A night is refused only when
**neither** source holds evidence — never because one of them covered only part of the window. The
first version chose a single source for the whole night and was measured wrong on 2026-10-27: two
evening hours of `R21` (all awake) suppressed thirteen hours of `R18` stillness and the night was
refused. A night assembled from both records `sleeps.stillness_spine = merged`; see
`docs/GOTCHAS.md` **"A stored night records the rule…"**.

**What this was chosen over, and why neither substitute was needed.** Two alternatives were on the
table before the `R18` field was found, and both are still what the community reference's open work
proposes for straps that cannot get motion — see [`docs/noop/BLE_PROTOCOL.md`](noop/BLE_PROTOCOL.md)
for its own words:

- **Staging from heart rate when no motion exists.** Refused here, and it stays refused: a heart rate
  cannot separate sleep from lying still awake, so an HR-only path turns a night that never happened
  into a session. That is the same reason the stage bands were never allowed to decide onset.
- **Opening a live IMU stream to get a spine.** Unnecessary once the record is banked: the gravity
  triplet arrives with the heart rate, one vector a second, and the phone-away night is precisely the
  case where a live stream would need a connection that is not there.
- **Choosing one source for the whole night.** Tried, measured wrong on 2026-10-27, and replaced by
  the per-window merge above.

The limit that remains is granularity, not availability: one mean vector per second averages a
movement inside the second before it can be seen, which is why the row records `samples` or `merged`
rather than claiming a recorded night.

This is the model for **strap-only** nights. It reads the accelerometer and heart-rate channels, so
it is only as real as the R-R and accelerometer round-trip is — see the note below.

Each epoch is a **30-second motion window** written by `RecordMotionUseCase` — wall time, not a count
of samples — classified by its mean heart rate against the profile's resting rate and its mean
accelerometer magnitude against the line between a still strap and a moving one.
`accelerationMagnitude` is $\lvert a \rvert$ in Gs, so **gravity is inside it**: a motionless strap
reads $\approx 1.0$, not $0$, which is why the movement thresholds sit just above 1 rather than near
zero.

**Onset is a motion decision, and the stage bands are not consulted for it.** The analyzer calls an
epoch asleep only when its mean magnitude is below 1.05 G **and** its mean heart rate is below the
night's measured ceiling — the lowest third's resting rate × **1.10**, the estimator
`CalculateRecoveryUseCase` already applies. **The multiple is smaller than the stage bands' 1.25
because it multiplies a different rate**: 1.25 is a band around the profile's *awake* baseline, while
this ceiling is a small margin above the night's own *sleeping* rate. Measured on a real night, 1.25
put the ceiling at 63.75 inside an awake 58–61 plateau and reported a 21:27 onset for a 22:30
bedtime; 1.10 put it at 56.1 and the onset at 22:44, with everything from 1.04 to 1.18 landing in the
same window. **When the window is too thin to measure a rate, the fallback keeps the stage bands'
1.25**: the profile's value is an *awake* baseline, so it is on the other scale — `onsetRestingMultiple`
(1.10) and `onsetFallbackMultiple` (1.25) are separate constants for exactly that reason. Sleep is the first sustained ten-minute run of such
epochs; wake is the end of the last. **A window with no motion epochs is an absent night**: a heart
rate alone cannot separate sleep from lying still awake, so the app reports no night rather than
guessing one, and a night whose motion never settles is absent for the same reason. This replaced an
onset rule that classified epochs through the heart-rate stager, which reported a real wearer's 22:30
bedtime as 9 PM — the window's first minute — because a cold-start resting rate of 60 bpm made "awake"
mean above 75.

The **stage bands** keep the profile's resting rate while the ceiling is measured, and the split is
deliberate. Putting the bands on the measured 51 bpm collapsed deep sleep to 0.04 h on a real night;
the profile's 60 left 4.8 h. The measured rate decides *when the night began*; the profile's decides
*which stage*.

1. **Awake**: mean acceleration $> 1.25$ G **or** mean heart rate $> 1.25 \times$ resting.
2. **Deep / SWS**: mean heart rate $< 0.92 \times$ resting **and** mean acceleration $< 1.05$ G.
3. **REM**: mean heart rate $> 1.05 \times$ resting **and** mean acceleration $< 1.05$ G.
4. **Light**: everything else.

These are the numbers in `AnalyzeSleepUseCase`, which is the only instantiation of this model, and
`StressMath.motionCeiling` reuses the $1.25$ G line rather than re-deriving it. The awake test is a
disjunction of a loose movement threshold and a heart-rate one, which makes it *easy* to be called
awake and — the half that matters below — **impossible to be called awake while lying still**.

**Motion is a separate channel from the heart-rate samples, and that is the point.** The live
`0x2A37` samples carry no accelerometer; `RecordMotionUseCase` reads the strap's R21 stream and writes
`motionEpochs`, so the analyzer no longer has to answer "was there motion?" from a field that is
always absent on the live path. A window the recorder never filled is not treated as still — it is
not a window at all, which is what makes the no-sleep case an absence rather than a guess. A
defaulted $0.0$ would satisfy both motion tests outright, since a fabricated free-fall reading is
below every threshold; $0.0$ G is free fall and unreachable on a body at rest, and a motionless worn
strap reads $\approx 1.0$ G with gravity inside the magnitude.

HealthKit publishes stages directly from `sleepAnalysis` (AASM-derived), which is a measurement
rather than a heuristic and is strictly better where it exists. `HealthSleepStage` already defines
the mapping — `asleepCore` and `asleepUnspecified` → light, `asleepDeep` → deep, `asleepREM` → rem,
`awake` → awake, with the `inBed` envelope excluded from stage totals because it overlaps every
other stage. Nothing writes `sleeps` rows from it yet; the importer in §3's data path covers HRV and
resting heart rate only. Until it does, this actigraphy model is what produces sleep sessions, and
the two must not both claim the same night.

### Where a night begins and ends

The rules above classify epochs; they do not say which epochs are the night. That is a separate
rule, `SleepOnsetMath`, and the strap path needs it: a session's first and last sample are the edges
of the **read window** (9 PM → 10 AM) — *when the strap might have been worn*, not the night — so a
strap put on at 7 PM would report a night beginning at 7 PM. The `TIME IN BED` card plots exactly
this pair, and the export path has always supplied a real one from WHOOP's `Sleep onset` → `Wake
onset`, so the detector is what makes the strap a producer of the same quantity rather than a second
kind of thing.

**Onset is the start of the first run of consecutive non-`awake` epochs whose own wall-clock span
reaches ten minutes; wake is the end of the last such run.** A window with no qualifying run holds no
night: `AnalyzeSleepUseCase` returns `nil` and writes nothing, on the discipline the subsection below
already establishes. Awake epochs *between* the two ends are kept and counted as wake — that is WASO,
and it is the correct content of the span — while awake epochs outside them are trimmed. The four
stage sums and the disturbance count are recomputed over the retained epochs, so the span and the
totals always describe the same set; §15's `asleep + awake = DURATION` identity is asserted against
exactly that.

**The run is measured in wall time, from the epochs' own timestamps, and never in a count of epochs.**
A stride is 30 *samples*, which is 30 seconds only if the samples arrived a second apart — at a minute
apart one epoch spans 29 minutes. Counting epochs would call twenty minutes of unbroken sleep "one
epoch, not a night".

The ten minutes is the actigraphy convention rather than a fitted value. The family is
`SO1`/`SO5`/`SO10` — the first epoch of 1, 5 or 10 consecutive minutes scored sleep — and the
ten-minute form is the most commonly applied operational definition. Busa et al. 2022, *Sensors*
22(13):5041, drove all three against polysomnography and found the choice produced **no significant
difference** in any sleep variable, so the constant is not load-bearing and the standard form ships
without a fitting exercise. That is the same doctrine that puts `SleepNeedMath` at 6.40 over a
marginally luckier 7.0. WHOOP's sleep-intention filings (§3.3 of `docs/PATENTS.md`) corroborate the
*structure* — a waking event ends a sleep period only when the wearer intends to stay awake, as
distinct from "transitory stirring or other intermittent activity" — while disclosing no threshold, no
variable and no model, so the shape is borrowed and nothing numeric is. **AASM's definition is
deliberately not used**: it scores onset as the first epoch of any sleep stage, which is a definition
for polysomnography, where a technologist scores EEG. Importing it into a threshold on a wrist
accelerometer and a heart rate would give this rule an authority it has not earned.

What the rule produces is polysomnography's **sleep period time** — first-asleep to last-asleep,
$\text{SPT} = \text{TST} + \text{WASO}$ — which is what `SleepSession.sleepPeriodSeconds` already
names.

**What it cannot see is quiet wakefulness, and that is the half that matters.** A still, wakeful
person satisfies neither half of the awake test above and so classifies as light sleep — and an hour
of lying awake reading a phone is, to the classifier, one unbroken run of it. So quiet wakefulness
satisfies `SO1`, `SO5` and `SO10` alike: **no run length fixes this.** The run guard buys robustness
against a brief misclassification — one epoch of standing still in an otherwise awake evening — and
buys nothing against the dominant error.
This is the same low wake specificity (29–52%) the validation literature reports for every wrist-worn
device, and it is a property of the sensor and the classifier rather than of the threshold.

### Imported nights are WHOOP's totals, not this classifier's output

The data export carries stage *totals* — light, deep, REM, awake, asleep and in-bed minutes, plus a
respiratory rate — and one row per night. `WhoopExportImporter` writes them straight through, so an
imported `sleeps` row is a set of measured durations rather than the output of the classifier above.

Two consequences. `SleepSession.sleepStages` is **empty** for every imported night: the export has no
per-epoch timeline, so there is no hypnogram to draw, and `SleepDashboardView` renders "No stages
recorded." rather than a fabricated one. And `disturbanceCount` is `nil`, because the export reports
awake *minutes* — a different measurement — and labelling one as the other is precisely the
fabrication the actigraphy path was emptied of.

The sleep *performance* on such a row is still derived here, not copied: `SleepSession` computes
`asleep / need` itself, and the export's own `Sleep performance %` column is unused. What that costs
is not one number, because **the export's column changes meaning partway through the file.**

The export carries a **137-day recording gap, 2024-12-31 → 2025-05-17**, and WHOOP's score either
side of it is a different function. Before the gap the column **is** `round(asleep / need × 100)`:
423 of 451 nights match exactly, the other 28 are off by one from rounding, MAE **0.062**, worst case
**1** — and a least-squares fit over that era's own rows returns `asleep/need` with a coefficient of
**+100.04**, an intercept of 1.7, and every other candidate feature at zero. That is the app's
expression, recovered from the data rather than assumed — and it is not a coincidence, because
WHOOP's own API specification still defines `sleep_performance_percentage` as *"a percentage (0-100%)
of the time a user is asleep over the amount of sleep the user needed."* After the gap the same
expression matches **33 of 459** nights, at MAE **7.05** and a worst case of **51**: the column is no
longer a ratio, though the published definition was never updated to say so.

So the whole-file figure — 454 disagreements in 910 nights — is 28 plus 426, and quoting it alone
says the app's formula is a poor approximation of WHOOP's when over the older half **it is WHOOP's**.
The honest statement is era-dependent: identical before 2025, a different quantity on the 459 nights
since. The same gap and the same boundary already appear in `SleepConsistencyMath`'s fit, where the
pre-gap scores are scattered relative to their own timestamps and the post-gap ones are not — one
event with two symptoms.

After the gap the column is a **composite**, and WHOOP names its four components while publishing no
weights: *"Quality of sleep based on efficiency, sufficiency, sleep stress, and consistency."* Two of
those this page already derives, the third is `SleepConsistencyMath`, and the fourth is sleep stress,
for which this app has no producer at all. **That missing term is what the
residual is.** A least-squares fit on the three visible components, trained on the earlier 70% of the
era and tested forward, reaches MAE **3.61** and R² **0.796** against the expression's 12.75 on the
same split, and its failures are not noise: on **38 of the 455** post-gap nights carrying all three,
WHOOP's score sits below *every one* of them, which no weighted average of those three can produce —
and the residual tracks exactly the inputs sleep stress is built from (resting heart rate r = −0.415,
HRV +0.346, recovery score +0.374) while lying flat against skin temperature (+0.000) and day strain
(+0.003). The pinned 2026-08-19 night is the shape of it: 4th-percentile HRV, 97th-percentile
resting heart rate, 5th-percentile recovery, and a score 20 points under its own ratio.

So the gap is a **missing input, not a recoverable non-linearity** — and it is not one this app can
supply, because neither the export nor the `SleepScore` object in WHOOP's published API carries a
sleep-stress field at all. Do not fit a substitute for it and ship that as WHOOP's formula; the fit
above predicts the number without explaining it, and its intercept of −32 is the signature of a
linearisation rather than a set of weights anyone wrote down.

One property of the app's expression is load-bearing at both eras. The `min(100, …)` clamp matters
because fifteen nights on this export carry more stage time than need at all — the worst is
2024-12-10 at `940 / 415` minutes. Dropping it moves the whole-file disagreement count from 454 to
**457**, and the three nights in between are 2026-07-22 (`485 / 463`), 2026-02-21 (`490 / 476`) and
2024-12-10, which WHOOP scores exactly `100` and an unclamped ratio rounds to `105`, `103` and `227`.
Re-measure through `SleepSession.sleepSufficiencyPercentage` when this changes, not by re-deriving the
ratio — the clamp is part of the answer, and the era decides what the answer is being compared to.

### Nights with no measurement

Actigraphy needs epochs to average, so a night whose window holds fewer than one full 30-second epoch
($30$ samples) is **not classified at all**. `AnalyzeSleepUseCase.execute(for:)` returns `nil` and
writes nothing.

**There is a second reason a night is absent, and it is not about sample count.** A window holding
plenty of samples but no sustained run of sleep — a strap worn all evening, or a night of brief
doze-offs that never reach the ten minutes the subsection above requires — holds no night either, and
`SleepOnsetMath.sleepPeriod(of:)` returns `nil` for it. The two guards answer different questions and
both are needed: `minimumEpochSamples` asks whether there is enough to average, the onset rule asks
whether there is a night here at all. A window can fail either.

There is no placeholder row here, unlike Recovery: `sleeps` has no reserved marker to write, and a
night invented from literals is indistinguishable from a measured one in every column. An eight-hour
night assembled as $4.2$ h light, $1.8$ h deep, $1.6$ h rem and $0.4$ h awake is exactly that shape,
and it must never be written: a strap left on the charger would be recorded as a full night's sleep
and then scored as one.

Absence is therefore carried by the *absence of a row*: `SleepRepository.getSleepSession(for:)` and
`getSleepHistory(days:)` return `nil` / `[]`, and the callers that read them already accept an
optional. `SleepDashboardView` and the Home ring render it as `—`. Recovery is unaffected — a day
with no sleep session contributes the sleep pivot above, which is a defined value, not a guess.

### Sleep Need Calculation
$$\text{Sleep Need} = \text{Baseline Need} + \text{Previous Day's Strain} \times 6.40 \text{ minutes}$$

Implemented in `Core/Math/SleepNeedMath.swift`, and applied to **strap nights only** — see the last
subsection below. **The baseline is learned from the individual, and age is population context
rather than the answer.** `SleepNeedBaselineMath.personalBaselineSeconds(for:age:)` inverts the model
for each prior night that carries a strain row — `need − clamp(strain, 0…21) × 6.40 min` — and takes
the **median of the last 28** such implied baselines, once there are **seven**. The age band
contributes three things and nothing else: the cold-start value until seven nights exist (9.0 h under
18, 8.0 h for adults, 7.5 h at 65+), a floor at the band's lower bound (7 h adults and older adults,
8 h teens), and a 9.5-hour ceiling. A missing birth date takes the adult cold-start midpoint.

**The estimator reads stored needs, not achieved sleep, and that distinction is load-bearing.** The
person's actual hours are below their need while they carry a deficit; learning a baseline from
achieved sleep would slowly lower the target toward the deficit and erase the very thing the need
exists to express. This is the self-referential trap the debt model documents, applied to the
baseline.

Over the export's 902 nights carrying a preceding strain day and at least seven priors, the
median-of-28 learner scores **MAE 24.89 min** against WHOOP's own `Sleep need (min)`, where a fixed
480-minute baseline scores **26.74**; the learned baseline averages **479.9 min** — this history sits
near the population midpoint, which is the expected result and not a reason to keep a constant. A
different history is free to move. `UserProfile.targetSleepHours` lost its last reader when the
baseline became learned.

The *shape* is WHOOP's. Its developer API publishes `sleep_needed` as an additive breakdown —
`baseline_milli` + `need_from_sleep_debt_milli` + `need_from_recent_strain_milli` −
`need_from_recent_nap_milli` — so a personal baseline plus a positive strain term is their published
structure rather than an invention of this app's. What WHOOP does not publish is any of the
constants.

**So the constant is fitted, not cited.** Least squares of WHOOP's own `Sleep need (min)` on its own
`Day Strain`, taken from the *previous* day, over the 909 nights of the bundled export that carry a
preceding strain day, with the intercept pinned to the 8-hour baseline, gives **6.40 minutes of
additional need per strain point**. Leaving the intercept free puts it at 478 minutes — within two
minutes of the adult 8 hours — which is why pinning it costs nothing. **The learned baseline now
supplies that intercept**; the coefficient and the learner are one calibration, fitted and validated
separately, and neither is WHOOP's function.

Scored by 5-fold cross-validation — the model fitted on four fifths of the series and its error
measured on the held-out fifth, five times over — against the sleep performance WHOOP's *own* need
implies (`asleep / their need`), so the figure isolates error in the need rather than in the
four-component performance composite, which this app approximates with a different fourth term
(restorative share for sleep stress — see "The composite sleep score"):

| model | mean sleep-performance error |
|---|---|
| flat 480 min, no strain term | 10.06 |
| $480 + 4.5 \times \text{strain}$ | 4.64 |
| $480 + 6.40 \times \text{strain}$ — the coefficient chosen | **3.77** |
| refitting the coefficient on each fold's own four fifths | 3.87 |
| … plus a fitted 7-night deficit term | 3.41 |
| $480 + \text{strain} \times 4.5 + \text{7-night deficit} \times 0.20$ | 18.44 |

The curve is flat between 6.4 and 7.0 (3.77, 3.76, 3.78), so the fitted value is shipped rather than
the marginally luckier one — a constant reproducible from the export in one line is worth more than
0.01 of a point.

Three inputs WHOOP names that this model deliberately does **not** use:

- **Accumulated Sleep Debt.** A fitted 7-night deficit term does help — 3.77 → 3.41 — and WHOOP's own
  `Sleep debt (min)` column, lagged a night so it cannot contain the night being predicted, does no
  better (3.43), so a reconstruction of the debt series has no hidden headroom to find. It is left
  out as a judgement rather than a measurement: 0.35 of a point on a 0–100 scale, for a second fitted
  constant and seven nights of history to read. The strain coefficient absorbs what the debt term
  would carry — it falls from 6.40 to about 2.9 when the term is present — so the two are
  near-substitutes, not independent inputs. WHOOP's patent confirms a capped carryover term exists
  and publishes neither its size nor its window; its own column here ranges 0–127 minutes (mean 79),
  far below any simple sum of nightly shortfalls.
- **Naps.** WHOOP's API shows naps *subtract* from need — `need_from_recent_nap_milli` carries a
  minus sign — and the export's eight nap records are the one thing `sleeps.csv` holds that the
  bundled cycle file does not. They are now **stored** (`naps`, `v11`; see `docs/ARCHITECTURE.md` §2.B),
  so the term is measurable rather than merely unobtainable, and measuring it changed the verdict's
  reason without changing the verdict.

  **The term is real.** Looked up at the night that *follows* each nap — the night a nap should
  shorten — the shipped model's residual runs 24 to 228 minutes *below* prediction, and it tracks
  nap length: over the **7 naps with a following scorable night** the fit is
  $-1.035$ min of need per min of nap with $R^2 = 0.881$. On the whole file, refitting with the term
  free gives $-0.434 \pm 0.076$ min/min, $t = -5.74$. **The nap is read at the night it precedes and
  not on its own day** — read on its own day the column is unrelated to need, which is a property of
  the lookup rather than of the data.

  **And the term still is not shipped, for a reason that is now measured rather than assumed.** The
  coefficient is fit on **14 nights out of 882** — eight naps, each reaching at most two following
  nights — and it is significant in sample while being *harmful* out of it: under 5-fold
  cross-validation on those 882 nights, scored as the sleep-performance error WHOOP's own need
  implies, the formula with the term scores **3.634** against **3.588** without it. A second free
  constant that improves the fit it was fitted to and worsens the fit it was not is the signature of
  a term carried by fourteen points, and the shortest nap in the file (33 minutes) shows no
  reduction at all while the longest (237) shows 228. So the coefficient stays out of
  `SleepNeedMath` for sample size rather than for absence of signal, and a future export with more
  naps is what should re-measure that.
- **Sleep Stress.** WHOOP's fourth component, quantified in prose only. It is not a column in any of
  the four export CSVs and not a field in the WHOOP API, so it is unobtainable from this data.

### Why there is no sleep-debt carryover term

The need is a baseline plus a strain term and nothing else, and the carryover is the candidate a
reader will expect to find here. **It is out on measurement.** A 7-night deficit averages about 1000
minutes, so a fifth of it does not adjust the baseline — it swamps it: written as
$\text{Sleep Debt Carryover} \times 0.20$ over a 7-night deficit it scores **18.44**, nearly twice
the flat 480 min it would replace. The strain coefficient is the same error one order smaller: `4.5`
instead of the fitted `6.40` scores 4.64 where 6.40 scores 3.77.

The **lag** is the part that holds. Across those 909 nights the previous day's strain fits need at
$R^2 = 0.366$ against the same day's $0.161$, and WHOOP's own wording names the previous day. The app
reads the previous day's row for exactly this reason — `strains` is keyed on
`startOfDay(wakeOnset)`, so the cycle that preceded the night ending on morning D is keyed D.

### What the coefficient is, and is not

It is **effective**, not WHOOP's own $f(\text{strain})$. It is fitted against a *fixed* baseline, so
it also absorbs whatever drift in WHOOP's learned baseline correlates with strain, and WHOOP's own
API example shows its strain term contributing single-digit minutes where 6.40 implies far more. It
is a calibration that reproduces WHOOP's need — which is the goal — not a recovery of their function.

The model consequently under-disperses: predicted need spans 491–613 min against WHOOP's actual
321–650 ($\sigma$ 26.0 against 42.5), so it captures roughly 60% of the variation. The remainder is
the components not modelled above.

Two rules the code enforces, and they are this document's no-fabrication rule applied to an *input*
rather than an output:

- **No strain row means the baseline, exactly.** An absent row says yesterday is unmeasured; a
  substituted strain would turn "we do not know how hard yesterday was" into a real change in
  tonight's target.
- **The strain input is clamped to $0 \ldots 21$, not the output.** Strain is *defined* on that
  scale, so a value outside it is a corrupt row rather than a hard day. At the maximum the term is
  worth 134 minutes, which keeps the need inside the band WHOOP's own figures occupy.

### An imported night's need is WHOOP's number, not the formula above

An imported night's `targetSleepNeedSeconds` is **not** this formula's output either — it is the
export's own `Sleep need (min)` column, in minutes, converted to seconds. WHOOP computed it from the
same inputs but its own coefficients, and recomputing a need for a 2023 night would require that
night's strain debt and carryover, which the export does not carry row-by-row. The need is stored as
measured so the performance figure above derives from a real denominator.

That is also why the need is a *stored* field rather than a computed one: two models would otherwise
meet on one chart. The test suite asserts it directly — every imported night carries a whole number
of minutes, and 53 of the 910 needed *less* than the 8-hour baseline, which the formula above cannot
produce because its floor is the baseline.

### Splitting a stored need into its parts

WHOOP's published breakdown has four terms and the export carries two of them: the total
(`Sleep need (min)`) and one component (`Sleep debt (min)`). No column of any of the four bundled
CSVs holds a personal baseline or a strain contribution. So the split this app can source is
**two parts**, not the reference app's three — `need − debt`, and `debt` — and the first is named
`Healthy Minimum + Recent Strain` because it *is* both of WHOOP's remaining terms at once.

**That the two parts are WHOOP's own is a measurement, not an assumption.** Regressing the export's
own need on its own inputs recovers the published shape and fixes the coefficient the debt enters at:

$$\text{need} = 427.5 + 4.05 \times \text{previousDayStrain} + 0.98 \times \text{debt}$$

MAE 4.64 min over 882 nights. **The debt coefficient is 0.98**, and that is the finding the split
rests on: the stored debt is an additive component of the stored need at face value, so subtracting
it leaves exactly the other two terms. Had it come back at, say, 0.4, `need − debt` would have been a
quantity with no published meaning and the split would not have been buildable from this data at all.

Note the strain coefficient here is **4.05**, against the 6.40 in the formula above, and the
difference is not noise: the need fitted above already contains the debt term, so the strain term
absorbs what the debt would otherwise carry — the same substitution §"Accumulated Sleep Debt" records
in the other direction. The two fits are not two answers to one question.

**The split holds only for a need that contains the debt, which is why it is gated.** WHOOP's need
contains the term; `SleepNeedMath`'s deliberately does not. On a strap night the same subtraction is
`baseline + strain − debt` — a base requirement short by the whole deficit, printed under a row
labelled `Healthy Minimum + Recent Strain`. Both producers store a need *and* a debt, so nothing in
the two numbers tells them apart; `SleepSession.hasWhoopSleepNeed` does, it is read off `sleeps.source`,
and it is `false` for a strap night *and* for a row written before that column existed.

Three states produce no split, and the card draws its need bar undivided rather than a false one: a
need this app computed, a night with no stored debt, and a stored pair whose debt exceeds its need.
The last is a guard rather than an assumption — over all 910 imported nights `need − debt` runs
228…523 min — and it is what keeps a corrupt row from drawing a negative segment. **A debt of `0` is a
measurement and not an absence**: seventeen of the export's nights are in perfect sleep credit, and
they produce a split whose second part is zero-length.

`docs/TODO.md` §1 records `Sleep debt (min)`'s coverage line against this reader.

### Sleep Consistency

Sleep Consistency scores how closely a night's **timing** matches the nights before it, on a 0–100%
scale, independently of how long the night was. Implemented in
`Core/Math/SleepConsistencyMath.swift`.

WHOOP's developer documentation describes the mechanism as timepoint concordance — "the percentage
of time you are in the same state (asleep vs. awake) at specific clock times across consecutive
nights" — with comparisons further apart weighted less. That description is right about the
mechanism and wrong about the window by one night, and both halves of that were measured rather than
assumed.

**The described mechanism is a boundary-shift model.** For two nights reduced to an onset and a
wake, the fraction of the day spent in the same state is exactly $1 - (|\Delta\text{onset}| +
|\Delta\text{wake}|)/1440$. The concordance description and a boundary-shift model are therefore the
same quantity written two ways; the shift form is used here because it is what the exported column
actually tracks.

$$\begin{aligned}
\Delta\text{onset}_j,\ \Delta\text{wake}_j &= \text{circular minute distance (mod 1440, } \min(d,\ 1440-d)\text{)} \\
&\quad \text{between tonight and the night } j \text{ records earlier} \\[4pt]
P &= \frac{4|\Delta\text{onset}_1| + 3|\Delta\text{onset}_2| + 2|\Delta\text{onset}_3| + 1|\Delta\text{onset}_4|
+ 4|\Delta\text{wake}_1| + 3|\Delta\text{wake}_2| + 2|\Delta\text{wake}_3| + 1|\Delta\text{wake}_4|}{10} \\[4pt]
C &= \operatorname{clip}\left(\operatorname{round}\left(107.4883 - 1.81848 \cdot P^{\,0.60}\right),\ 0,\ 100\right)
\end{aligned}$$

**The window is four prior nights, not the three the description names.** Free per-lag coefficients
on the twelve boundary features are significant at lags 1–4 and collapse at lag 5 ($t = +0.44$), and
refitting the whole model at each window size peaks sharply at four:

| Prior nights | 1 | 2 | 3 | **4** | 5 | 6 |
| :--- | --- | --- | --- | --- | --- | --- |
| MAE | 5.317 | 3.935 | 3.119 | **2.749** | 2.935 | 3.247 |

Below four priors there is **no partial rendering**: `consistency(for:history:)` returns `nil`. At
one prior the model's MAE is 6.547, which is worse than saying nothing, and the row renders `—` —
the same gate `SleepNeedMath` and `BaselineStatisticsMath` apply to insufficient history.

**The link is concave.** The score is not linear in the mean boundary shift: $P^{0.60}$ fits and a
linear link does not. Fitted linearly the model reports a spurious 1.8:1 onset-to-wake asymmetry,
which vanishes at the exponent above — so the concavity is measured, not chosen.

**Recency weighting is real but gentle.** 4:3:2:1 sits inside the noise of the fitted exponential,
and a flat 1:1:1:1 is measurably worse. It is kept because it is the direction the documentation
describes and it costs nothing in accuracy.

Agreement against WHOOP's own `Sleep consistency %` on the export's 891 scorable nights, in sample:
**MAE 2.749, median error 1.379, R² 0.728, 79.0% within ±3 points, 86.6% within ±5.** A forward time
split — fitted on 2023-07 → 2025-11, tested on 2025-11 → 2026-08 — is *better*, not worse: **MAE
1.978, 88.8% within ±3.** An independent re-derivation lands in the same place (MAE 2.732, R² 0.726,
81.6% within ±3), so these are a fit rather than a transcription.

**The error is period-dependent, and that ships as a caveat rather than being hidden.** Every
60-night window ending on or after 2025-05-23 sits at MAE 1.23–2.13 (455 nights, **MAE 1.190,
R² 0.927, 91.0% within ±3**); every window ending before 2024-12-08 sits at 2.25–5.42 (436 nights,
MAE 4.238). The discontinuity coincides exactly with a 137-day recording gap and the lag structure
is *identical* on both sides of it, so it is not an algorithm change. The 2023–24 exports carry a
consistency score that is scattered relative to the timestamps in the same file, and no model
applied to those timestamps can fix that.

Three implementation properties are load-bearing, each of which the data demonstrates:

- **Records, not calendar days.** The window is the four most recent *rows* for that night, whatever
  their dates. Deriving it by subtracting days from the onset is what the export's 137-day gap
  breaks: the span to the fourth prior exceeds five calendar days on 17 of 891 nights and reaches
  140. The caller narrows the read to `SleepConsistencyMath.historyLookbackDays` (12) and the model
  then truncates to four records; the eight nights whose fourth predecessor is 13–148 days back
  render `—`, which is the honest answer for a night scored across a recording gap.
- **Night-clock minutes, noon-pivoted.** All arithmetic is on $(\text{minutesOfDay} - 720) \bmod
  1440$ with circular distance. **297 of the 910 nights have an onset before midnight**, and a naive
  minute-of-day difference breaks across midnight for 613 of them — worst exactly where a schedule
  is most regular. The pivot is also why the model never has to decide which day an onset "belongs"
  to: `SleepConsistencyMath.Night` carries a `day` for ordering and two `Date`s of which only the
  clock time is read.
- **Ordering is the model's, not the caller's.** `consistency(for:history:)` filters to nights
  strictly before the one being scored and sorts newest-first itself, so the repositories'
  oldest-first order and the importer's file order both work. The strict-before filter is what keeps
  a forward-dated row — a time-zone artefact, a clock change — from being taken as the nearest prior
  and given the heaviest weight.

**A strap night is computed; an imported night is WHOOP's.** Like the need above, the export's
`Sleep consistency %` column is stored verbatim for imported rows, and `SleepViewModel` reads the
stored value first and falls through to this formula only when it is absent. `sleeps.sleep_consistency`
is nullable for exactly that reason: NULL means "not scored" and `0` means "scored as badly as the
scale allows", and both are reachable. The test suite's guard is disagreement — the model reproduces
WHOOP's figure closely but not exactly, so a column that had been recomputed rather than read would
agree on *every* night, and the suite asserts that a large number of nights disagree by more than the
model's own error bar.

**The two rules the consistency chart draws are that mean, computed circularly.**
`typicalBoundaries(for:history:)` takes the recency-weighted mean of the same four priors the score
was read against — one for their onsets, one for their wakes — and `SleepConsistencyScoring` puts
them on the screen beside the five nights as spans. The window is deliberately the model's own four
rather than the 30-day window the figure's comparison uses: the four grey columns *are* the reference
the fifth was scored against, so a reader can check the rule against the bars by eye, which no other
arrangement of that chart allows. It follows the day stepper, because the window moves with the
anchor; over the bundled export the derived rule has a p05–p95 spread of 2.6 hours.

**The mean is taken around the clock, not along the number line.** Each sample becomes a unit vector
at $2\pi \cdot \text{minutes}/1440$, the vectors are summed with their weights, and the answer is the
direction of the sum, $\operatorname{atan2}(y, x)$ mapped back to minutes. A naive mean of the four
bedtimes 23:50, 23:50, 00:10, 00:10 is 12:00 — midday, twelve hours from either sample — because
minutes past midnight are not a linear coordinate for a time of day. The same four read on the
noon-pivoted night clock average to midnight. That is not a refinement of the display: the rules are
drawn across a chart a reader measures against the bars, and a rule through the middle of the day
would be read as a fact about the history.

The degeneracy is tested on the **resultant's length**, `hypot(x, y) > 1e-9 · Σw`, and not on the
components being zero. Two boundaries exactly twelve hours apart genuinely have no mean, but their
components do not cancel in floating point — `sin(π)` is `1.2e-16`, not `0` — so a component-wise
guard passes the very input it exists to catch and answers 06:00. The concentration ratio is the
standard test for this: it is near 1 for any set with a direction at all and at the rounding error of
the sum for a cancellation.

**The chart's axis is the night clock read as a chart, and it widens rather than clipping.** The
default window is 7 PM → 11 AM (night-clock 420…1380), so a whole night is one contiguous run with no
midnight seam inside it; a boundary outside it — a bar's or either rule's — pushes that edge out to
the enclosing whole hour and no further, which is the rule `HoursOfSleepChartView` follows for a
reading outside its own scale. Measured over the export this affects 1 night in 910. Five ticks at the
quarter points are derived from the widened span rather than written as literals, so a widened axis
relabels itself; on the default sixteen-hour window the quarter points land on whole hours and the
labels are the reference's own `7 PM / 11 PM / 3 AM / 7 AM / 11 AM`.

`SleepConsistencyChartLayout.init?` refuses a night whose interval **contains noon** — its wake not
after its own onset on the night clock — and draws no chart rather than a bar running backwards up the
plot. The condition is about the interval and not its length: an 11:00 → 13:00 row is two hours long
and is refused, and a fifteen-hour mis-keyed row is refused by the same comparison. Like the model's
own gate this is a corrupt row rather than an absence, so the figure above the chart is drawn either
way.

### The composite sleep score

The ring on the Sleep detail screen and Home's sleep ring print **`SleepScoreScoring`'s composite**,
not `asleep ÷ need`. The ratio is still on the page — the `HOURS VS. NEEDED` row, the need card and
the Recovery page's `SLEEP PERFORMANCE` row read it — but it is the **sufficiency component** of the
score rather than the score itself.

| Component | Source | Weight | Full marks |
| :--- | :--- | ---: | :--- |
| Sufficiency | `asleep ÷ targetSleepNeedSeconds` | 45 | asleep ≥ need |
| Efficiency | `asleep ÷ sleepPeriodSeconds` | 20 | 100% |
| Restorative | `(deep + REM) ÷ asleep`, normalised against 50% | 20 | ≥ 50% of asleep |
| Timing | resolved `SleepConsistencyMath`, else `CircadianAgeMath` | 15 | 100 consistency, or midpoint at the age target |

Each component is an integer 0–100, rounded once; the score is
`round(Σ wᵢcᵢ ÷ Σ wᵢ)` over the components that have a denominator, clamped 0–100. A term with no
denominator is **absent**, not zero and not 100: a night with no stored need has no sufficiency even
though the legacy `SleepSession.sleepSufficiencyPercentage` answers `100` for it. Fewer than two
available terms is no score at all, and a night with three terms is renormalised over their 85
points rather than being counted as a night that failed a fourth.

**The weights are this app's calibration, not WHOOP's.** WHOOP publishes the post-2025 column's
components — sufficiency, efficiency, sleep stress and consistency — and none of its weights. This
app has no producer for sleep stress, so the restorative share stands in for that term, and the
45/20/20/15 split is chosen to keep duration the largest single term while giving the quality terms
half the score. The comparison is against WHOOP's **post-gap** column only: over the 459 nights after
2025-05-17 the composite has **MAE 4.27, bias +3.46, r 0.833, 79.5% within ±5 and 93.9% within ±10**.
The pre-gap column is the duration ratio and is not a comparison target. This is a calibration that
reproduces the shape of WHOOP's score, not a recovery of its function.

**The need baseline is learned from the individual; age is population context.** The median-of-28
learner described under "Sleep Need Calculation" supplies the baseline `SleepNeedMath` adds strain
to. The age band supplies only the cold-start value, the floor and the cap:

| Age | NSF band | Cold-start midpoint |
| :--- | :--- | ---: |
| < 18 | teens 8–10 h | 9.0 h |
| 18–64 | 7–9 h | 8.0 h |
| ≥ 65 | 7–8 h | 7.5 h |
| no birth date | — | 8.0 h (adult midpoint) |

It is written by `AnalyzeSleepUseCase` when a strap night is analysed. The learner reads prior
stored needs, so a birthday entered later changes the cold-start value and floor for future strap
nights and does not re-score past ones; imported nights keep WHOOP's stored `Sleep need (min)` and
never reach this path. `UserProfile.targetSleepHours` lost its last reader when the baseline became
learned.

**The timing term has two sources, and the age one is a prior.** With four prior nights it is
`SleepConsistencyMath`'s boundary-consistency score — a measure of **regularity**, not circadian
phase. That score is resolved against a `SleepConsistencyMath.historyLookbackDays` (12-day) window
even when the week is built from a wider read, because the model takes the four most recent prior
records it is handed and the read width is the only guard against scoring across a recording gap.
Without four, and with an age, it is `CircadianAgeMath`'s alignment of the night's circular
midpoint to an age-typical free-day mid-sleep:

| Age | Target mid-sleep | Between-person SD |
| :--- | ---: | ---: |
| 20 | 4:30 | 150 min |
| 25 | 3:58 | 149 min |
| 65 | 2:58 | 119 min |
| 70 | 2:49 | 110 min |
| 75+ | 2:49 | 100 min |

The anchors are Fischer et al. 2017's US MSF-by-age bins, pooled across the sexes the paper reports
and linearly interpolated; the app has no sex field. A midpoint on the target scores 100, one SD 50,
two SD 0. A span shorter than two hours, longer than sixteen, or crossing noon returns `nil`: the
export's `Sleep onset` is unreliable on some rows, and this is a prior rather than something the app
measures. **The age prior never overrides a personal consistency score**; it fills the gap before
four priors exist, which is why `Score.timingSource` records which model produced the term.

**The UI shape did not move.** The ring keeps its `SLEEP PERFORMANCE` label and the breakdown card
keeps its four rows; the composite does not add a row, a caption or a timing-source label. The sleep
page's weekly chart plots the composite so it cannot disagree with the ring, while the Recovery
page's chart and `SLEEP PERFORMANCE` row stay the ratio. The same four words therefore mean the
composite on the sleep page and the sufficiency component on the Recovery page; the difference is
recorded here rather than papered over with a rename.

Calibrated over the bundled export's 910 classified nights, the composite has p25 **76**, p50 **81**
and p75 **85**. The 60/85 band pair files **12** nights Poor, **637** Sufficient and **261** Optimal;
the ratio's 70/95 would leave almost nothing in the middle.

### Sleep bands, and the rows that take no band

The Sleep detail screen draws **up to four rows, and they are two kinds of thing**: three banded
readings, and one unbanded one that is absent more often than it is present.

| Row | Source | Rendered |
| :--- | :--- | :--- |
| Hours vs. Needed | `SleepSession.sleepSufficiencyPercentage` | banded |
| Sleep Consistency | `sleeps.sleep_consistency`, else `SleepConsistencyMath` | banded |
| Sleep Efficiency | `SleepSession.sleepEfficiencyPercentage` | banded |
| Nap | `naps`, when the day holds one | plain, and the row is **absent** when it does not |

**Three readings this table does not carry are still produced, and each reaches a screen by another
route.** `RespiratoryRateMath` and `SleepDebtMath` write their figures on the strap path and the
import writes them verbatim, but neither is a row on this page: the respiratory rate reaches a
screen because `CalculateRecoveryUseCase` copies it onto the `recoveries` row the Recovery detail
page draws, and the debt reaches one as the bottom card's breakdown box, which is the two-part split
§"Splitting a stored need into its parts" describes. `High Sleep Stress` has no producer anywhere
and is discussed below. `docs/TODO.md` §1 records the readers against both columns.

The three banded rows take their colours from one rule, `SleepBand.band(for:metric:)`.
Thresholds are this app's own calibration, anchored on WHOOP's published numbers where they exist:

| Band | Hours vs. Needed | Consistency | Efficiency | Sleep Score |
| :--- | :--- | :--- | :--- | :--- |
| Poor | $< 70$ | $< 60$ | $< 80$ | $< 60$ |
| Sufficient | $70$–$94$ | $60$–$89$ | $80$–$89$ | $60$–$84$ |
| Optimal | $\geq 95$ | $\geq 90$ | $\geq 90$ | $\geq 85$ |

Hours vs. Needed's anchors are WHOOP's: the metric is $(\text{Actual Sleep} / \text{Sleep Need})
\times 100$, with "95–100% fully met" and "below 70% significant deficits". Consistency's are
WHOOP's too: "90% or higher indicates a highly consistent schedule, while scores below 60% suggest
significant drift". **Efficiency's 80/90 has no published anchor and is this app's own**, like every
constant in §5's stress model. **The Sleep Score pair is this app's own too** — the ring's composite,
not a card row — and its 60/85 is the distribution calibrated in "The composite sleep score". The
three rows of the reference screen's card — 55, 73, 94 — fall poor / sufficient / optimal under it,
which is a validation rather than a coincidence and is why one rule covers all three rather than three
tuned per row.

One calibration note belongs with the table rather than being discovered later: over the export's
**892 scored nights the anchors put 62 in Poor, 805 in Sufficient and 25 in Optimal**. The bands are
heavily lopsided, because WHOOP's own "90%+ is highly consistent" is genuinely rare. That is a
property of the anchors rather than a fault to tune away, though a rule that places 90% of nights in
one band discriminates weakly.

**The three unbanded rows are readings.** Respiratory rate is a *reading* — the
same column `RecoveryDetailView` draws, at one decimal in `rpm` — and WHOOP publishes no anchor for
it, so any threshold would be this app's invention dressed as a scale. It is also not monotone in the
direction the three banded rows share: hours, consistency and efficiency are all better high, while a
respiratory rate has a normal range and both its extremes are notable. Sleep debt is not
monotone at all — it is a *running* deficit, the one quantity on this card that is about more than
the night that carries it, and it therefore has no per-night band to take. Both render as plain
figures in `Theme.textPrimary`, which is why the card needed a two-case `Figure` rather than one
optional: an unbanded value drawn in `Theme.textMuted` would be indistinguishable from the dash
below it.

**Both of those rows are now two-producer columns**, which is the same arrangement
`sleeps.sleep_consistency` already has and is worth stating where the card is described rather than
only in the sections that own the models. An imported night's figure is WHOOP's own, stored verbatim;
a strap night's is `RespiratoryRateMath`'s or `SleepDebtMath`'s, computed by `AnalyzeSleepUseCase` and
stored beside it. **Nothing but the `source` column tells them apart** — they are the same `Double?`
in the same nullable column, and a strap night that produced no figure is `nil` exactly as an imported
fragment is. That is the same bargain `Sleep Need` strikes a few paragraphs above, and it is the
reason neither model is ever allowed to run over an imported row: a recomputed value would be
indistinguishable from the one WHOOP supplied, and the screen would have no way to say so.

**The nap row is absent rather than a dash when the day holds no nap**, which is a different
rendering from every other row on the card. Not napping is an ordinary answer about a day, not an
unmeasured one, and the two are exactly what this app's dash convention exists to keep apart. A nap
itself is drawn as its asleep duration and nothing else, for the reason §4's nap paragraph gives: a
nap's own `Sleep performance %` is 6–43 on WHOOP's own rows, because its denominator is a night's
need, so printing it as a performance would file a deliberate 33-minute nap as a 6% night.

**Sleep stress is not measured, and no screen draws it.** WHOOP reads it from heart rate, HRV and
respiratory rate sampled *during* the night against a personal baseline, and this app has no
producer for it — so the finding below is recorded here and nowhere on a screen. The rejection that
follows is unaffected: no row is needed for a model not to be built.

Two candidates were examined and both were rejected, on measurement rather than taste. The export
carries HRV, resting heart rate and respiratory rate per night and all three are stored, so a 14-day
z-composite is buildable — but it is not independent information. Z-scored against a strictly-before
14-day window and summed with HRV negative and the other two positive, over the export's **905
scorable days it correlates with WHOOP's own `Recovery score %` at $r = -0.747$ ($r^2 = 55.8\%$)**;
the magnitude is insensitive to the window variant, a 13-day inclusive window giving $r = -0.760$.
More to the point, §3's recovery score is $50 + 24 z_{\text{HRV}} - 18 z_{\text{RHR}} +
20(\text{sleepPerformance} - 0.70)$, so such a composite is *the same two z-scores that already carry
42 of the recovery score's weight*, sign-flipped. A fourth row built from them would restate the
Recovery screen's HRV and RHR rows under a third name, on a screen whose premise is that its four
rows are four different things.

`satayutata/geniemax-core`, examined as a reference, does not implement sleep stress either: none of
the 61 files under `Sources/GenieMax/`, its 55 test files or its JSON fixtures contain a sleep-path
occurrence of "stress". What it has is `Monitors.stressHRHRV` — a windowless live 0–3 reading scored
against *daytime* resting baselines, which is the same shape as §5's model and not a within-night
quantity at all. Its own source notes that the daytime baselines are kept separate from the sleeping
ones because "awake-resting HR ≠ sleeping RHR".

WHOOP's real quantity is a within-night measure, and this app has never captured a beat-to-beat
series to build one from: `biometric_samples.rrIntervalsMs` exists as of `v8`; until the link was first run it was empty in every database
here because the app had never run against a strap, and on the owner's 5.0 it has now been filled by
both producers (live `0x2A37` and a drained `R18` record). **This paragraph's warning still stands**:
one strap's beats are not a validation corpus, and nothing here has been checked against a
within-night ground truth. This is the second WHOOP-named quantity this app declines to reconstruct,
beside §6's VO₂ max.

### The typical range, and why the chart above it is deferred rather than impossible

Below the band legend, the same screen draws a fourth block: the night's four stages as shares of the
sleep period, each over a bar that marks the band that share is normally in. It is
`SleepStageRangeScoring.summary(for:priorNights:)` drawn by `SleepTypicalRangeCard`, and it is the
second calibration in this document's sleep half — the same bargain §5's stress model and
`SleepNeedMath` each record, stated here so it is not mistaken for a recovery of WHOOP's function.

**WHOOP publishes no stage boundaries at all.** What it publishes is a *comparison*: its charts quote
a stage's duration as a mean with a 25th–75th percentile range. So the band's **shape** follows that
and every number in it is this app's own.

| Element | Definition | Basis |
| :--- | :--- | :--- |
| Window | the last 30 days **that have nights**, strictly before the day, capped after the filter | `RecoveryScoring.baselineWindowDays` |
| Minimum | 3 usable nights, or no band is drawn | `RecoveryScoring.minimumBaselineDays` |
| Lower bound | 25th percentile of prior nights' shares for that stage | type-7 interpolation |
| Upper bound | 75th percentile of the same | type-7 interpolation |
| Restorative | mean of prior nights' (SWS + REM), **not** a band | — |

Two of those rows are *reused* rather than invented, and that is the point of naming them: they are the
identical constants the Recovery screen's baselines are built from, so the two screens cannot come to
disagree about how much history a baseline needs. Everything else is a choice made here.

**The band is in percentage points of the night, and WHOOP quotes its own REM range in minutes.**
That is forced rather than chosen: the bar's track is a 0–100% scale so that the four rows are
comparable with each other, which means the band drawn on that track has to be on the same scale. A
reader comparing this app's figure with the WHOOP app's should expect a different unit.

**Restorative sleep is a mean and not a band**, which is why its footer row carries a number and no
bar. It is a *sum of two stages* — a different quantity on a different denominator — and a band of a
sum drawn on the same scale as four bands of shares would be a second kind of mark on one card, which
is how a reader comes to compare two things that are not comparable. It is compared with
`MetricChange` at `higherIsBetter: true`, the one judgement this card makes about direction: SWS and
REM are the stages the sleep literature associates with restoration, which is why WHOOP groups them
and why the same marker is deliberately **not** put on the four rows above, where a larger share of any
one stage is not better news.

**One identity the whole card rests on, and the suite re-verifies it against the real file**: the
four shares are of `sleepPeriodSeconds`, which is awake + light + deep + REM — the same four fields
the rows print. Over the bundled export, 910 of 910 nights have a four-percent column summing to
exactly 100 and a `DURATION` equal to their own sleep period. The column needs largest-remainder
rounding to get there, because the export stores whole minutes and the exact shares land on
fractions: the eight-hour night this app fabricated — `4.2 / 1.8 / 1.6 / 0.4` hours, rows of which
are still in `sleeps` — is $52.5 / 22.5 / 20 / 5$, which naive rounding prints as $53 + 23 + 20 + 5
= 101$, a column contradicting the total printed above it.

**The heart-rate-during-sleep line chart the reference puts above this block is built, and it draws
no data on every night this app can currently show.** `HoursOfSleepChartSeries` reads
`biometric_samples` over the night's own in-bed window and `HoursOfSleepChartView` draws it inside the
`HOURS OF SLEEP` card, gated on nothing but the presence of samples — so the chart appears on exactly
the nights the app was running with the strap connected. It draws no line because of *where this app's
data comes from* rather than because of the mathematics: the export carries no HR series (only a
per-cycle `Average HR (bpm)` / `Max HR (bpm)`, one figure for a whole day), so all 910 imported nights
have none and no model can give them one — that is a property of the file. The chart's `No Data` state
sits in the chart's slot and speaks for the chart alone, because the card's headline above it is a real
reading on every imported night and gating that on the trace would hide a measurement behind an
absence. The obvious substitute is dead for the same class of reason: a hypnogram would at least put a
shape on the axis, but an imported night has no per-epoch timeline to draw — `WhoopExportImporter`
stores `sleepStages: []`, because the export reports stage totals and no timeline. `v12` stores one for
a strap night, so the column exists; the producer still does not.

The card's own types are named for the card and not for the quantity, and the quantity was not renamed
with them: the series and its axis are `HoursOfSleepChart*` because they are drawn inside the
`HOURS OF SLEEP` card and nowhere else, while their points stay `Point.bpm` and their labels stay
`30/50/70/90`. A `bpm` payload under a name that says hours is a name that lies about a quantity.

**A strap does have a producer — two of them.** The live `0x2A37` path is implemented end to end
(`WhoopBLEManager` → `BiometricSample` → `StreamBiometricsUseCase`) and needs no sampling rate at
all: the intervals are their own time base, so beat times come from their cumulative sum and
instantaneous heart rate is `60000 / rr` at each beat. It runs only for nights the app was running
and connected; the 5.0 strap path has stored such a night, while the 4.0's live half is implemented and
has no captured record. The second producer is the flash record itself, and **both generations' walks
are implemented**: the 4.0's is one type-24 record per second of wear
carrying an absolute unix time of its own at `[7:11]`, and the 5.0/MG's is `R18`. Both are decoded by
`HeartRatePayloadDecoder` and driven by `HistoricalDrainSession`'s ACK loop, so a drained night is
placeable on a timeline and **needs no app at all** (`docs/BLE_PROTOCOL.md` §5, which calls this "the
finding that changes the feasibility question"). The 5.0 `R18` walk has run against real drained
records; the 4.0 type-24 walk has not. What remains between the strap's cache and this chart is
therefore a 4.0 capture rather than a decoder, plus the `RTC_LOST` trap that files a night under a
*wrong* day rather than under no day. `docs/TODO.md` §5 carries the gap.

### Respiratory Rate (RSA)

Respiration modulates the R-R interval — inhalation shortens it, exhalation lengthens it — so a
tachogram carries the breathing waveform as a slow modulation, and a peak in its 0.1–0.4 Hz band
**is** the breathing rate. This is WHOOP's own documented mechanism (they derive the figure from PPG
during the main sleep period) and the standard ECG-derived-respiration family.

`RespiratoryRateMath.respiratoryRate(from:asleepIntervals:)` produces it, `AnalyzeSleepUseCase`
calls it once per night beside the staging it already does, and the result is **stored** on
`sleeps.respiratory_rate` rather than recomputed on read — the same precedent `SleepNeedMath` sets.
An imported night's value is WHOOP's own and the model is never run over one; the two are told apart
only by `source`. **`SleepDetailView` does not draw the row**, but this value still reaches a
screen: `CalculateRecoveryUseCase` copies it onto the `recoveries` row, which `RecoveryDetailView`'s
breakdown and `WeekLineSeries(respiratoryRateWeek:)` both read. The sleep debt has no such second
reader.

**The contiguity problem is the whole of the difficulty.** `BiometricSample.rrIntervalsMs` holds one
notification's beats — adjacent, in order, by definition — and **across** notifications they are not,
because `timestamp` is when the app decoded the packet rather than when the beats happened. One
notification is also far shorter than the 32 s a window needs, so packets must be chained, and chained
only where the beats really are continuous. The test uses the only two quantities that exist. The SIG
Heart Rate Measurement characteristic's R-R field carries the intervals *since the previous
notification*, so packet $i+1$'s intervals span from packet $i$'s last beat to its own last beat:

$$\text{span} = \frac{\sum \text{rr of packet } i+1}{1000} \qquad dt = t_{i+1} - t_i
\qquad \text{seam} = dt - \text{span}$$

Contiguous iff $|\text{seam}| \leq$ `seamToleranceSeconds` (= 0.20 s). **Pairing the seam against the
later packet's span is not arbitrary**, and the earlier packet's span is the tempting wrong answer:
the two agree whenever the heart rate is steady and differ by exactly one beat otherwise. The 0.20 s
is derived rather than tuned — R-R quantization at 1/1024 s over a 60-beat packet is 58.6 ms, BLE and
decode latency is budgeted at 100 ms, and the total is ~0.16 s — and it is a *test* rather than a
tolerance because it sits well under `minValidRRMs` (300 ms), so one dropped beat can never hide
inside it.

**Rejection is at packet granularity, and deliberately not `filterRRIntervals`.** That function
deletes intervals, which costs its RMSSD callers nothing because they read only the surviving values;
a tachogram is a series in time, so a deleted interval removes real elapsed time and draws the beats
either side of it as adjacent. A packet carrying any interval outside `minValidRRMs`/`maxValidRRMs`
is dropped whole instead — one definition of a plausible interval, failing in the safe direction,
since a dropped packet breaks the run at the seam test.

| Constant | Value | Basis |
| :--- | :--- | :--- |
| `bandLowHz` / `bandHighHz` | 0.1 / 0.4 | 6–24 bpm, the standard adult respiratory band |
| `windowSeconds` / `windowStepSeconds` | 32 / 5 | Charlton 2016 validates adjacent 32 s windows; 60 s is better and below ~20 s is indefensible |
| `minimumRunSeconds` | 32 | one window's worth of chained beats |
| `minimumWindows` | 3 | two values have no middle |
| `resampleHz` | 4.0 | well above twice the band's top edge |
| `frequencyStepHz` | 0.005 | 0.3 bpm, refined below the bin by parabolic interpolation |
| `nyquistMargin` / `bandTopHeartRateBpm` | 0.9 / 48 | the band's top edge needs 48 bpm of beats to exist at all; below it the ceiling narrows rather than the night failing |
| `minimumPeakToMeanRatio` | 5.5 | see below |
| `edgeGuardBins` | 2 | see below |
| `awakeBeatRatioCeiling` | 0.5 | WHOOP's figure is a sleep-period figure |

Per window the tachogram is reconstructed onto the uniform grid by **cubic** Lagrange, detrended,
Hann-tapered, and swept with a naive DFT over the band. The window is accepted only if its peak bin
holds `minimumPeakToMeanRatio` times the band's **mean** power, and only if it is at least
`edgeGuardBins` from either end; the night's answer is the median over the accepted windows, at one
decimal, or `nil` below `minimumWindows`.

**The flatness statistic is against the mean, not a share of the total.** A share of the summed band
power reads as a property of the signal and is not one: the probe grid is six times finer than a 32
s window can resolve, so refining `frequencyStepHz` moves the figure without changing the tachogram
— the ratio is proportional to the probe spacing. Dividing by the mean removes the dependence. The
floor is then arithmetic: the band holds about ten independent resolution cells (0.3 Hz against the
1/32 s a 32 s window resolves), so the largest of ten noise bins sits at $H_{10} \approx 2.93$ times
the mean, and the measured noise floor is 2.88. What matters is the **night**-level rate, not the
per-window one, because a night is scored if `minimumWindows` of its windows clear the bar and a 400
s run holds ~74 of them. Measured over 40 synthetic noise-only nights per model (white at 40 ms and
60 ms, and a pink series of four AR(1) processes), the fraction of nights reported at all is **0.80
at 4.5, 0.03 at 5.0, and 0 of 120 at 5.5**.

The cost is sensitivity and it is real: at 5.5 a 40 ms modulation on 25 ms of broadband variability is
still reported in every night, but a 30 ms modulation on 40 ms is reported in one night in five and a
20 ms modulation on 50 ms never. Those nights draw `—`. That is the deliberate direction of the
trade — a narrow estimator that dashes beats a wide one that invents a rate — and every figure in this
paragraph is synthetic, because the export carries no R-R series.

**`edgeGuardBins` is two, and the measurement is the reason.** The in-band
maximum of an out-of-band modulation sits *near* the edge, not necessarily *on* it: a 30 bpm (0.5 Hz)
modulation at a 100 bpm heart rate peaks on bin 59 of 61 — one inside the top — at 5.61× the mean,
which clears the flatness gate and was reported as a confident **23.6 bpm** for a signal with no
in-band component at all. The guard is symmetric because a below-band modulation leaks downward just
as far: a 34 bpm (0.567 Hz) modulation peaks on bin 1 at 8.81× the mean. With the guard, 30 bpm is
declined in all 40 seeds and nothing else in the sweep moves. The cost is the top of the band — the
effective range becomes 6.4–23.4 bpm at a normal heart rate rather than 6.3–23.7 — which is 0.3 bpm
off each end of a range the export's own column shows no night occupying (p05 14.5, p95 17.1).

**Cubic reconstruction rather than linear, as an aliasing fix.** A tachogram is sampled at the beat
rate, under 2 Hz asleep, and linear interpolation of a series sampled that coarsely does not merely
attenuate a component near the beat rate — it **generates harmonics** of it, and a harmonic above
the beat-rate Nyquist folds back **into the band**. Worked: a 30 bpm modulation (0.5 Hz)
reconstructed linearly puts its third harmonic at 1.5 Hz, which folds to $1.667 - 1.5 = 0.167$ Hz
and is reported as roughly 10 bpm. Cubic moves that peak up out of the band's interior. The defect
is invisible in a plot of the ideal waveform, and it is the band-edge assertions that expose it.

**There is no harmonic rule, and its absence is a measurement.** The second harmonic of a 0.1–0.2 Hz
fundamental lands inside the same band, so a waveform whose harmonic outweighs its fundamental would
report twice the true rate. A rule promoting a peak whose sub-harmonic is comparable cannot fire,
and that is why there is none: admitting a window requires the peak to clear
`minimumPeakToMeanRatio`, and a comparable second tone raises the band's mean as much as the peak —
a two-tone 9 bpm-plus-18 bpm tachogram scores **3.38** where the same 18 bpm tone alone scores
**6.51**. Any threshold that rejects noise has therefore already declined every window such a rule
could act on. A doubling is not corrected, it is **declined**: a slow sleeper whose waveform carries
two comparable in-band components draws `—`, the same answer this model gives any window with no
dominant period.

**What this cannot do, and what it cannot be validated against.**

The export carries **no R-R series at all**, and the live stream filled that column for the first
time on one night — one strap, no simultaneous reference — so this estimator **cannot be
validated against any ground truth for this user's data**. It is a calibration in the same bargain
§5's stress model and `SleepNeedMath` document. Charlton's published ±4.7 bpm 95% limits of agreement
apply *if* the implementation is faithful, and one older-adult cohort saw 6 of 10 subjects err by
6–17 bpm; the suite's assertions validate the plumbing (a known modulation is recovered, a gapped
series is refused), **not** the accuracy.

One residual is worth stating because no rule above reaches it: **folding**. A 40 bpm modulation
(0.667 Hz) puts its second harmonic at 1.333 Hz, which the beat-rate sampling folds to 0.333 Hz and
reports as **~20 bpm** at 6.52× the mean. The peak is nowhere near a band edge, so `edgeGuardBins`
cannot see it, and it is a property of the tachogram's own sampling rather than of the band. Out-of-
band respiratory rates that high are not physiological at rest, but the mechanism is general and the
figure here is measured rather than bounded.

### Sleep Debt

WHOOP publishes the *shape* of this term and none of its constants: its API shows
`need_from_sleep_debt_milli` as one additive component of `sleep_needed`, and patent US20250288255A1
describes it as "scaled and capped at a maximum". Its own `Sleep debt (min)` column is therefore **not
accumulated minutes**: it runs 0–127 (mean 78.9, sd 33.9) while a plain sum of nightly shortfalls runs
352–1939 minutes. It is a scaled, bounded quantity at roughly a sixth of the accumulated shortfall,
and `SleepDebtMath` is fitted to reproduce *that* quantity so a strap night and an imported night
print on one scale.

**The lag is measured, and it is the whole design.** On the export's 910 labelled nights,
$\text{corr}(\text{debt}_n, \text{shortfall}_n) = 0.506$ against
$\text{corr}(\text{debt}_n, \text{shortfall}_{n-1}) = 0.891$, and the regression
$\text{debt}_n = 15.85 + 0.068\,\text{shortfall}_n + 0.352\,\text{shortfall}_{n-1}$ puts a **5.2×**
larger coefficient on the prior night. The shortfalls are only 0.42 autocorrelated, so this is not
collinearity — it is what the quantity is. A night's debt therefore accumulates the shortfalls
**strictly before** it:

$$\text{shortfall}_k = \max(0, \text{need}_k - \text{asleep}_k) \qquad
D_n = \sum_{k=1}^{W} \text{carryover}^{\,k-1} \cdot \text{shortfall}_{n-k} \qquad
\text{debt}_n = \min(C,\; s \cdot D_n)$$

| Constant | Value | Basis |
| :--- | :--- | :--- |
| `carryover` | 0.15 | argmin of a 0.00–1.00 sweep at 0.05 steps; 0.00 scores 8.72 and 0.30 scores 9.26, so the basin 0.10–0.25 sits within 0.08 of the minimum |
| `debtPerAccumulatedMinute` | 0.4293 | through-origin least squares, so zero accumulation is exactly zero debt |
| `priorNightCount` | 5 | the truncation tail is worth at most **0.02 minutes** against the export's largest shortfall, and the error is identical at 5, 7, 10, 14 and 20 |
| `maximumDebtMinutes` | 127 | the export's column maxes at exactly 127 with **105 of 910 rows** on that single value; load-bearing, since **8.5%** of the model's own predictions exceed it uncapped, reaching 254 |
| `historyLookbackDays` | 30 | the window is calendar days and the model consumes records, so a gap makes the span far longer than the night count; only 15 of 910 nights have fewer than five priors inside 30 days |

The fit, on the export's 910 labelled nights:

| Model | MAE (min) | corr | R² |
| :--- | ---: | ---: | ---: |
| **lagged, carryover 0.15 — shipped** | **8.31** | 0.900 | **0.767** |
| lagged, carryover 0.00 (prior night only) | 8.72 | 0.891 | 0.705 |
| same-night, carryover 0.70 | 16.03 | 0.785 | 0.611 |
| weighted mean, 14 nights (Oura's taper) | 19.61 | 0.670 | 0.450 |
| predicting the mean | 27.70 | — | — |

Three things belong in the reader's head beside it. The alignment is **not a free parameter**: a
same-night model scores 16.03 deployed, but the larger point is that it would put a differently-
defined number on the column the importer fills, which is the inconsistency this model exists to
remove. The model is **written as a closed form over an explicit sort, never as a walk**, because a
recurrence has loop-carried state and reading the export in its own newest-first file order moves MAE
from 8.31 to **22.69**. And the ceiling is modest — MAE 8.3 against a column whose own standard
deviation is 33.9 — so this reproduces the shape and scale of WHOOP's quantity, not its value.

**The gate is one prior record, not a fixed count**, and that follows from the lagged form: the
accumulation is a strictly-earlier-only quantity, so a night with one predecessor has a complete, if
short-memoried, answer, and the terms it cannot see are worth at most 0.02 minutes.
`SleepConsistencyMath` gates at four because its quantity *is* a mean over four and has no partial
rendering; this one has a base case. With nothing before it there is genuinely nothing to accumulate
and the row draws `—`. **A negative result is also recorded**: a repayment term
$D \leftarrow \text{carryover} \cdot D + \text{shortfall} - \rho \cdot \text{surplus}$ was swept from
$\rho = 0$ to a full minute-for-minute repayment of every surplus, and moves deployed MAE from 8.31 to
8.24 — four seconds. "Sleeping more pays the debt off" is the first thing a reader will want to add;
this is the measurement that says not to.

**`0` is a legitimate answer here, uniquely among the numbers this app computes.** WHOOP's own column
bottoms out at 0, and "no accumulated deficit" is a measurement rather than an absence. It is `nil`
that means *not scored*, which is the distinction `sleeps.sleep_debt`'s nullable column already
draws and the reason a writer uses `map` and never `?? 0`.

**Sleep debt is not an input to `Sleep Need`.** §4's need model deliberately omits the accumulated
term WHOOP names, and that decision is unchanged: a fitted 7-night deficit was measured at 0.35 of a
point on the need, for a second fitted constant and seven nights of history. This section gives the
debt a **reader**, not a new role.

### 4.z A stored night records its rule and its input

**A night is a decision rather than a reading**, so a row that cannot say which rule made it cannot be
trusted to be current — and the app's answer used to be to re-decide on every open. Since `v37` a
classified night carries `algorithm` (`SleepAlgorithm.current`, `stager-v2`) and `scored_through`, the
newest epoch end or sample instant the classification actually read. **`stager-v2` changed one thing and
it is not the staging: the night's data-edge verdict.** A night recorded *ended at the data edge* only
when no epoch at all followed it, so a run overlapping a drain saw a few live epochs past the end,
stamped *trimmed at a wake*, and froze the row at a fragment for the rest of its life. The verdict is now
a **hole** test — evidence resuming within `SleepReclassification.extensionGraceSeconds` is the same
night continuing, evidence resuming later means the night ended at a coverage edge and may still grow —
which is self-healing where a grace window would churn, because filling the hole stops the answer being
`true`. The page re-classifies only when
the rule changed, the input grew past that watermark, or the row predates the columns; otherwise it
reads the row. An inconclusive re-classification — no motion yet, fewer samples than an epoch, the
drain still arriving — **keeps** the stored night, because a short read is not a verdict. The one case
that removes a row is a classification made by a version this build no longer has, where today's rule
is entitled to deny it. The rule is `SleepReclassification`; §15 pins both halves.

---

## 5. Stress Monitor (0.0 – 3.0 Scale)

WHOOP's Stress Monitor estimates **daytime physiological activation** from heart rate variability,
heart rate and motion, and reports it on a 0–3 scale:

| Band | Range | WHOOP's description |
| :--- | :--- | :--- |
| **Low** | 0 – 1 | calm, relaxed |
| **Medium** | 1 – 2 | alert, focused |
| **High** | 2 – 3 | highly activated, stressed |

High stress is what invites the guided breathwork protocols (the physiological sigh, developed with
Dr. Andrew Huberman). Implemented in `Core/Math/StressMath.swift` and driven by
`Domain/UseCases/AnalyzeStressUseCase.swift`.

### This is a calibration, not a recovery of WHOOP's function

WHOOP publishes this model's **shape** and none of its constants. The published shape is: the three
inputs above; a comparison against a personal baseline drawn from the previous **14 days**; that
comparison being what separates physical exertion from mental or emotional stress; and the 0–3 output
with its three bands. Nothing else is published — not the window length, not the weights, not the
exact band edges.

Every constant below is therefore **this app's own**, chosen to reproduce the behaviour that is
described. **This app's number will not agree with the WHOOP app's.** That is the same bargain §4
records for `SleepNeedMath`, and it is stated in `StressMath`'s own doc comment so the caveat travels
with the code rather than living only here.

### Eligibility: motion is the discriminator

Samples are bucketed into consecutive **300-second windows**, anchored on the first sample's
timestamp rather than on the clock. A window is scored only if:

1. it holds at least **20 R-R intervals**, and
2. the mean accelerometer magnitude over it is **≤ 1.25 G**, and
3. at least one of its samples carries a heart rate above zero.

The second gate is the whole distinction between this model and §2's Strain model. A raised heart
rate with the arm moving is work; a raised heart rate with the arm still is activation. Gravity is
inside the accelerometer magnitude, so a motionless strap reads ~1.0 G rather than 0 — which is why
the line sits just above 1 instead of near zero, and it is the same line `AnalyzeSleepUseCase` already
draws between an awake and a sleeping epoch, reused rather than re-derived.

**Stillness here must be shown, not assumed, so a window whose samples carry no accelerometer at all
is refused.** `StressMath.isResting(magnitudes:)` takes the optionals and answers `false` for a
window in which none of them is present, which is every window the live `0x2A37` path produces — so
that path yields no eligible window and the tile is `—`. §4 answers the same absence the other way
round, and the difference is the whole reason there are two entry points: this gate's purpose is to
assert stillness, so unmeasured cannot pass it, while sleep's motion tests sit beside a heart-rate
band that can decide alone. Exertion is the one thing this model separates from stress, and without
motion it cannot tell a workout from an argument.

The first gate is load-bearing rather than tidy. `HeartRateVariabilityMath.calculateRMSSD` returns
**0.0** when it has fewer than two usable intervals, and a zero RMSSD is not "no reading" — it
describes a perfectly metronomic heart, which this model scores as **maximum stress**. A window
without enough beats must never reach the scorer, and `StressMath.minimumRRIntervals` is the only
thing standing between a missing measurement and a fabricated worst case.

### Activation and score

Each eligible window contributes two z-scores against the personal baseline. HRV is **negated**,
because it falls under stress; heart rate is taken as-is, because it rises:

$$a = \frac{-\left(\dfrac{\text{RMSSD} - \overline{\text{RMSSD}}}{\sigma_{\text{RMSSD}}}\right) + \left(\dfrac{\text{HR} - \overline{\text{HR}}}{\sigma_{\text{HR}}}\right)}{2}$$

$$\text{score} = \text{clamp}(1.0 + a,\ 0,\ 3)$$

Negating HRV is what makes the average of the two terms meaningful rather than a cancellation: both
now point the same way, and up means *more activated*.

The `1.0` offset is what gives the scale its meaning. It puts sitting at your own baseline **exactly
on the low/medium edge**, one standard deviation above it on medium/high, and anything below it in
the low band. Both terms are clamped to ±4σ by `BaselineStatisticsMath.zScore`, so the outer clamp at
3.0 is a defence rather than an everyday occurrence.

`StressScore.averageScore` is the mean across the day's eligible windows and is what the band derives
from. `peakScore` is the day's highest-scoring window and is kept separately, because the product
behaviour WHOOP describes keys off the high-stress *moment*, not the day's average — the two answer
different questions and neither is derived from the other.

### The live monitor scores the same grid against the same baseline

`StressLiveViewModel` extends a day already scored by `AnalyzeStressUseCase`, and it is the *same*
measurement only because of two constraints. **The grid**: the analyzer anchors its buckets on the first
sample inside the day's waking window and steps by `windowSeconds`, so the view model takes a stored
window's start as its anchor and steps from there rather than cutting a window out of the current clock —
a live window cut from `Date()` would fold five different minutes and plot points that are not the day's.
**The baseline**: a window's score is relative to a reference, so the live window is scored against the
four numbers the day was scored against, carried on `StressDay.baseline`; re-deriving them would mean
re-reading a fortnight of samples on every tick. Only *completed* buckets are scored, a
refused bucket is skipped (a gap on the line, not a guess), and no stored window is rescaled or replaced.
A day with no stored window has no baseline to carry, so the live half cannot open a day — that stays the
analyzer's job.

**With no personal baseline the carried value is `nil`, and the live tick rebuilds each window's
reference itself** from the features the scored windows carry — the same `recentBaseline` helper, over
the same 6-hour span, so a window scored while the page is open and the same window scored by a later
full evaluation come out the same.

### Constants

| Constant | Value | Site |
| :--- | :--- | :--- |
| Baseline window | 14 days | `StressMath.baselineDays` |
| Minimum baseline days | 3 | `StressMath.minimumBaselineDays` |
| Recent-baseline span | 6 h | `StressMath.recentBaselineSpan` |
| Recent-baseline floor | 12 windows | `StressMath.minimumRecentWindows` |
| Scored window length | 300 s | `StressMath.windowSeconds` |
| Minimum R-R intervals per window | 20 | `StressMath.minimumRRIntervals` |
| Motion ceiling | 1.25 G | `StressMath.motionCeiling` |
| Score at zero activation | 1.0 | `StressMath.activationOffset` |
| Scale ceiling | 3.0 | `StressMath.maximumScore` |
| Waking window | 06:00 – 22:00 local | `StressMath.wakingWindowStartHour` / `.wakingWindowEndHour` |
| Band edges | 1.0, 2.0 | `StressMath.lowMediumBandEdge` / `.mediumHighBandEdge` (named so the chart's colour gradient is stopped on the same two numbers `band(forScore:)` branches at) |

Two of these are conventions rather than measurements, and are marked as such in the code. The **14
days** is WHOOP's own published figure, but it is deliberately *not* `RecoveryScoring`'s 30 — these
are separate models with separate baselines, and a shared constant would invite one to be tuned for
the other's reasons. The **waking window** is a product decision: the Stress Monitor is a daytime
metric, and scoring the whole day would fold sleep in — where HRV is high and heart rate low,
correctly scoring as calm — and drag the day's average down with it. A night-shift wearer gets a
window that does not match their day.

### The baseline is built from days, not windows

`AnalyzeStressUseCase` reads one range — the waking hours of the preceding 14 days — and reduces
**each baseline day to a single point** (the mean of its eligible windows) before building the
baseline. Weighting by windows instead would let one heavily-worn day outvote a fortnight.

The day being scored is never part of the baseline it is scored against: the baseline range ends
where that day's waking window begins.

### With no personal baseline, each window is scored against the day's own preceding hours

The personal baseline is the model's definition, and it needs three days that carry still windows. That
gate used to gate the whole model — below three days there was no `StressDay` at all — and for a
**live** monitor that is the wrong answer: it reports the absence of *history* as an absence of stress,
and leaves the tile and the page empty for the first three days the strap is worn.

So a day with no personal baseline is scored relative to its own preceding hours. For each scored
window:

- the reference is the mean and spread of the window features inside `recentBaselineSpan` (6 h) before
  it, one point per **window** rather than per day (there is only one day in it, so a per-day collapse
  would leave a single point and no spread);
- the priors are strictly **before** the window, so a window never contributes to the reference it is
  scored against;
- the floor is `minimumRecentWindows` (12 — one hour at the five-minute cadence), because fewer priors
  describe the minutes being scored as much as the hours before them;
- the span is wall-clock, not a count, so the same day's data always reproduces the same scores and a
  later full evaluation agrees with what the live page drew.

The score then answers *"how does this five minutes compare with your last few hours?"*. **Its
limitation is stated rather than hidden**: a day that is uniformly elevated has no contrast within it
and reads as average, so a recent-relative day cannot say that the whole day was stressful. The page
names which reference it is showing, and the personal baseline takes over as soon as
`minimumBaselineDays` prior days carry still windows — at which point the whole day is re-scored
against it.

### Days with no measurement have no score

`AnalyzeStressUseCase.executeDay(for:)` returns `StressDay?`, and returns `nil` — computing nothing —
in two situations it cannot tell apart from the data it holds:

- the day has no samples at all (the common case on an imported day, and always on a strap-less
  install — see the coverage note below);
- its samples contain no still window with enough beats — and a window no sample of which carries an
  accelerometer is not still, it is unmeasured — or no window has enough of them behind it to build the
  recent reference.

Each is "no measurement", not a low score, so both report the same way. `StressScore` has no zero that
could be mistaken for one: a `0.0` would read as *perfectly calm*, which is a claim, and the absence
of a measurement is not one. The Home tile renders `—`.

Three baseline days is the floor for a **personal** baseline because it is the smallest number a sample
standard deviation exists for. It sits below the 14-day window on purpose: the window is what the
baseline is drawn *from*, and demanding fourteen consecutive days of strap data before showing anything
would leave the tile blank for a fortnight. Below it the day is recent-relative, above it personal —
never scored against a population default, which would be a different quantity wearing this one's name.

`execute(for:) -> StressScore?` is a **forwarder** to `executeDay(for:)`, not a second implementation:
it returns `executeDay(for:)?.score`. That is what keeps the aggregate's `nil` semantics identical to
the series' by construction, and what stops the two entry points from ever disagreeing about whether
a day has anything on it. One call reads the samples once and builds one baseline.

### The day's series, and the chart that draws it

The model's product surface is a *line*, so the day is returned as a pair: `StressDay` holds the
day's `StressScore` and the `[StressWindow]` behind it — each window carrying its `start` (the bucket's
anchor) and its score.

The aggregate is **computed inside `StressDay.init(date:windows:)`** rather than passed in beside the
series. That makes `windows.count == score.windowCount` structural instead of a convention: there is no
parameter a caller could put a foreign day's score into. A tile showing 1.4 above a chart of a
different day's windows would be one number describing one measurement and a line describing another,
with nothing on screen to say so.

Bucket anchors are the day's **first in-window sample** plus whole `windowSeconds` steps, so a day
whose samples begin at 09:03 has windows at :03, :08, :13. The plotted x is that anchor unrounded —
rounding to the hour would move a measurement to a time nobody took it.

`Presentation/Screens/Home/StressMonitorChartView.swift` draws it, under four rules:

- **A full-day x-axis, with the unscored hours shaded.** The model only scores 06:00–22:00, so on a
  24-hour axis the two ends are empty on *every* day, a fully-worn one included. Empty reads as
  *calm*, which is the opposite of the truth, so 00:00–06:00 and 22:00–24:00 are drawn in a faint
  `Theme.ringTrack`. This is the one addition beyond WHOOP's own rendering.
- **A fixed 0–3 y-axis, never auto-scaled.** Scaling to the data would draw a calm day and a wired day
  as the same picture, which is the one thing the chart exists to distinguish. The fill's gradient
  stops are the band edges divided by the scale, so it changes colour at exactly the score where
  `band(forScore:)` changes band. The bars are a mask over one full-height `Rectangle` filled with
  that gradient — a `LinearGradient` applied per bar is graded over that bar's own height, so two bars
  of different heights would put "high" at two different heights — which is also why the fill is a
  `Shape` receiving the frame rather than a `Path` laid out in a `ZStack`.
- **One bar per window, and a gap is no bar.** The mark is a bar rather than a line because a window
  is a five-minute measurement over a span: a polyline implies a value at every instant between two
  windows, including the ones nothing measured, and needs a dot at each peak to be legible. An
  ineligible window draws nothing — never a zero-height bar.
- **No windows ⇒ no chart at all.** Not an empty frame, not a row of zero bars. A zero row is the
  strongest possible claim of calm, and it is the one thing this model must never say about a day it
  did not measure. Since `executeDay` returns `nil` rather than an empty `StressDay`, "no series" and
  "no score" are the same condition, and the tile's caption carries the absence in words.

### The same model over a night: `AnalyzeSleepStressUseCase`

The sleep detail screen's **SLEEP STRESS** card scores the window this model throws away. The waking
window above exists to *exclude* sleep — where HRV is high and heart rate low, so a night scores as
calm and drags the day's average down — and the night card is what reads the excluded hours with the
same activation, the same three bands and the same scale, so the two are commensurable rather than two
scales wearing one set of colours. `Domain/UseCases/AnalyzeSleepStressUseCase.swift` is the driver and
`Domain/Entities/SleepStressNight.swift` the value; the entity is derived on read and stored nowhere,
on the same reasoning as `StressDay` below.

Four things differ from the daytime model, and each is a decision:

- **The span is the night's own in-bed bounds** (`session.startTime ..< session.endTime`), never
  `StressMath.wakingWindow`. That helper returns a range *within one calendar day*, and a sleep period
  crosses midnight, so it cannot express one at all. A span longer than
  `AnalyzeSleepStressUseCase.maximumNightSpanSeconds` (16 h) is **skipped, not clamped**: one export
  row's `Sleep onset` is literally `00:00:00`, which stretches a night by up to six hours past the
  sleep it contains, so the guard is a bound on the *read* (57,600 rows at the strap's ~1 Hz) rather
  than a view about long sleepers. Clamping would describe the first sixteen hours of something that
  is not a night and print the result as one.
- **The baseline is drawn from prior nights, not prior days.** For each of the previous
  `StressMath.baselineDays` nights, that night's own in-bed span is collapsed to one `(RMSSD, heart
  rate)` point, and the baseline is the mean of those points. Sleeping and awake-resting baselines are
  kept apart for this model's own reason: a night's beats are not a day's. It is **one bounded read
  per night** rather than one wide read over the whole span, both because a wide read pulls in fourteen
  days of *daytime* samples that are then discarded, and because it makes the night filtering a step
  that can be got wrong rather than a property of the query. The floor is `StressMath.minimumBaselineDays`
  (3) and is forwarded rather than restated, so this card and the Recovery screen cannot come to
  disagree about how much history a baseline needs.
- **Buckets are anchored on the span's start**, not on the first in-window sample as the day model
  anchors them. The span here *is* the night, so anchoring on it is what guarantees no bucket runs past
  `endTime` and scores time the session does not cover. Only whole buckets are scored, which is what
  makes `windowCount × windowSeconds` a true statement about the night.
- **The R-R series is read per run.** See §1's per-run RMSSD: the intervals are grouped one run per
  notification and never concatenated, and a window whose pooled RMSSD is `0` is refused even when its
  interval count clears `minimumRRIntervals`, because `calculateRMSSD` returns `0.0` when the cleaning
  leaves fewer than two beats and a zero scores as *maximum* stress.

`SleepStressNight` carries a `bands` array that is **always all three bands, including one the night
never entered**. That is the one place in this app where a `0` is a reading rather than a reserved
placeholder — a night with no high-stress window really did spend none of it high, and the card's
headline is that same figure. The absence rule bites one level up: a night with no scored window has no
`SleepStressNight` at all, so there is no card to draw three zeroes on. Shares are largest-remainder
whole percents (`WholePercentMath`), for the reason §4 gives for the typical-range card: a printed
column that sums to 101 is a column a reader can catch.

**No comparison is drawn under the headline.** A typical-night comparison would need each prior
night's own high-band share, and a night's share needs that night's score, which needs *its*
fourteen-night baseline — the recursion does not close. Scoring prior nights against tonight's
baseline instead would produce a plausible-looking number that means nothing. `baselineNightCount`
is printed in words at the foot of the card instead, so a reader can see how much history the figure
rests on.

**This card is unreachable on every imported night**, for the same reason the Stress Monitor's tile
is a dash: the export carries no R-R series at all, so all 910 imported nights have none permanently.
A strap night now can reach it — the first one did — and a score still needs the
three-night floor, which that one night did not have. It is also unreachable
for a *new* user with a strap, because a score is a z-score and a z-score needs the three-night floor —
unlike §4's typical-range card, which still draws shares on a thin window, there is nothing here to
draw below it. `ios/Tests/WhoopsyTestRunner` §15 drives the use case against synthetic tachograms for
exactly this reason, which is §4's RSA-block shape and carries its caveat: the assertions are the
model's plumbing and its rules, and **nothing in them is evidence that a real strap's beats produce a
meaningful figure.**

### What this model cannot do

**A still-armed activity reads as stress.** The motion gate is the only exertion filter, so cycling,
a rowing machine, or carrying something heavy with the arm still produces a raised heart rate that is
not distinguishable from activation using only HRV, heart rate and motion. This is a limitation of
the published input set, not of this implementation.

### Coverage: this tile is a dash more often than not

Samples are persisted only while the app is open with the strap connected (`StreamBiometricsUseCase`'s
batching write), plus whatever `requestHistoricalSync` backfills. The export carries **no R-R series
at all**, so every imported day has none.

In practice this means: on a strap-less install the tile renders `—` always; on a strap worn
inconsistently it renders `—` on most past days; and it only produces a number for a day the app was
running through. That is a data-coverage fact rather than a defect, and it is worth knowing before
reading anything into an empty tile.

### Why this is derived on read and not stored

`StressDay` — the score and the series alike — is a function of `biometric_samples` and nothing else.
Persisting it would create a second copy that can disagree with the samples it came from, and would
need invalidating every time a sample was backfilled. Nothing is written, which also makes this the
one Analyze use case that is safe to point at any date — the calculate use cases overwrite whatever a
day already holds.

---

## 6. VO₂ Max (mL/(kg·min)) — the one estimate this app computes

Home has a VO₂ MAX panel, so "where does that number come from" has to have an answer. The panel
carries an estimate this app derives itself rather than a HealthKit read, and this section is the
record of that model, its constant, its error bar, and why it is labelled as an estimate.

WHOOP's own three-tier model is still **not** implemented, for the reasons at the end of this
section. The panel therefore carries a figure for a user with three years of imported history and no
Apple Watch, where the alternatives are somebody else's number or nothing.

### What the panel shows

An estimate computed **on read, per day, and stored nowhere** — `Vo2MaxMath.heartRateRatioEstimate`,
applied inside `MetricWeek.makeDay` to that slot's own already-gated resting heart rate and the
profile's maximal heart rate. It is derived rather than read, so:

- **There is no column and no table.** Like `StressDay`, it is a function of what is already stored,
  so a persisted copy could only ever be a second number that disagrees with its own inputs.
- **It is `nil` — never `0` — whenever it cannot be computed.** That is a day with no measured resting
  heart rate, or a week built with no `maxHeartRate` because no profile could be read. Both arrive at
  the model as `nil` and leave as `nil`; the panel draws `—`.
- **It is the one figure on Home whose label says `(EST.)`.** The other three panels print
  measurements. This one prints a model's output, and the whole of the next two subsections is why
  that distinction is worth a label.

Because the estimate reads the slot's resting heart rate and nothing else, it **cannot disagree with
the RHR panel drawn beside it** — one day, one rate, one pair of figures. That is
structural, not a convention: `makeDay` hoists the gated rate into one local and both fields read it.

**This app does not read VO₂ max from HealthKit.** There is no `vo2MaxReadings(days:endingOn:)` on
`HealthKitSyncing` and no `HealthQuantityMetric.vo2Max`, which also keeps
`HKQuantityTypeIdentifierVO2Max` out of the consent prompt's `readTypes` — the app does not ask for
permission to read a quantity it does not use.

### The model: the Heart Rate Ratio Method

    VO₂max (mL·kg⁻¹·min⁻¹) = 15.3 × HRmax / HRrest

Uth, Sørensen, Overgaard & Pedersen (2004), *Estimation of V̇O₂max from the ratio between HRmax and
HRrest — the Heart Rate Ratio Method*, Eur J Appl Physiol 91(1):111–115,
[doi:10.1007/s00421-003-0988-y](https://doi.org/10.1007/s00421-003-0988-y) (erratum: 93:508–509).

The coefficient is **not fitted to anything this app can see**, which is the property that makes it
worth shipping. The paper derives it from the Fick equation as the product of the maximal-to-rest
ratios of stroke volume (≈1.3) and of the arterio-venous O₂ difference (≈3.4) — 1.3 × 3.4 × 3.4 ≈ 15
— and then measures it in a subgroup of 10 of its 46 subjects as **15.26 (0.72)**, which is where
`15.3` comes from.

**The error bar is the part that matters, and it is not the study's headline figure.** The paper quotes
its standard error of estimate twice, and the two differ by roughly a factor of two:

| `HRmax` used | SEE | as % |
| :--- | :--- | :--- |
| a **measured** maximal heart rate | 2.7 mL·kg⁻¹·min⁻¹ | ~4.5% |
| an **age-predicted** maximal heart rate | 4.7 mL·kg⁻¹·min⁻¹ | ~7.8% |

**This app is in the second row.** Nothing here performs a graded exercise test, so the anchor is
never a measured `HRmax` — it is a stored profile field. Anyone quoting the 4.5% figure for this
panel would be quoting the half of the paper that does not apply to it.

### The coefficient's two known limits, and why no newer equation replaces it

The 2004 paper is the current standard for this method rather than an ageing one — it is still cited
as the original plus its 2005 erratum, and no later study has re-validated the heart-rate ratio
directly. What does exist is a follow-up that qualifies the **constant**, and a body of newer methods
that this app cannot feed. Both are recorded here because both bound what the panel can claim.

**The coefficient is sex-specific and this app uses the male value for everyone.** Uth published a
second paper on the proportionality factor itself — *Gender difference in the proportionality factor
between the mass specific V̇O₂max and the ratio between HRmax and HRrest*, Int J Sports Med
2005;26(9):763–767, [doi:10.1055/s-2005-837443](https://doi.org/10.1055/s-2005-837443) — measuring
**PF = 14.5 mL·kg⁻¹·min⁻¹ in 27 trained women** against the 15.3 already established in men. The
difference disappears when **lean** body mass replaces body mass, which is the paper's own
explanation: the factor carries mass-specific resting oxygen uptake, and that differs by sex in a way
total mass does not. `UserProfile` has no sex field, so `heartRateRatioCoefficient` is a single
`15.3` and a female user's estimate is biased high by **15.3/14.5 ≈ 5.5%** — real, systematic, and
smaller than the 4.7 SEE, but a bias rather than scatter, so averaging does not remove it.

**The 4.7 is this method at its best, and the general population does worse.** The 2004 validation
was 46 well-trained men aged 21–51. Outside that group the ratio method's correlation with measured
V̇O₂max falls to roughly **r ≈ 0.50–0.70 with an SEE of 7–10 mL·kg⁻¹·min⁻¹** — two to four times the
error bar documented above, and comparable to the spread between individuals the panel is being read
as a ranking of. Nothing in this app's data says which of those two regimes a given user is in, so
the honest bar for a general user is the wider one, and the narrow 4.7 is quoted here as the model's
own figure rather than as a claim about this app's accuracy.

Neither limit is fixable with a newer equation, and that is the finding. The alternatives all need
inputs this app does not hold. The non-exercise equations — Polar OwnIndex, and the seismocardiography
and FRIEND/WASSERMAN regressions — each take **sex**, and several take a **self-rated activity level**
whose effect on the output is 5–10 mL·kg⁻¹·min⁻¹ on its own; the machine-learning approaches over
wearable data need **accelerometer-derived activity classification** and long-window HRV such as
**SDANN over 24 hours**, where this app has overnight RMSSD only. Replacing the equation would
therefore mean adding a profile field before it meant changing a formula. A `sex` field on
`UserProfile` is the prerequisite for the sex-specific factor *and* for any of those equations, and it
is a larger change than it looks — it is a persisted column, a migration, and an onboarding question —
so it is named here as the upgrade path rather than folded into this one.

### The anchor: why `HRmax` is never the day's observed peak

`HRmax` is `UserProfile.maxHeartRate` — the same field `CalculateStrainUseCase` builds its Karvonen
zones from, so this app has **one** definition of a maximal heart rate rather than one per model.

The obvious per-day alternative is the `Max HR (bpm)` that the strap or the export recorded for that
day, and it is rejected on a measurement rather than a preference. Over the bundled export's **909 days
carrying both a Max HR and a resting heart rate**, the per-day estimate spans **25.9 to 62.2
mL·kg⁻¹·min⁻¹** — a 2.4× spread, CV 12% — and correlates **+0.49 with that day's `Day Strain`**.

That correlation is the disqualifier. A day's peak heart rate records how hard the day was, not the
heart's ceiling, so an estimate anchored on it reports *effort* and calls it *fitness* — the panel
would read 62 on a hard training day and 42 on a rest day, which is not a thing VO₂ max does. The
section below already argues the panel must carry no day-to-day arrow because this quantity moves on a
scale of years; an anchor that swings it 2.4× with the day's training contradicts the quantity's own
definition. Anchoring on a stable `HRmax` leaves a day's estimate varying only with its resting heart
rate, which *is* the genuine fitness signal in this ratio.

Two further candidates were rejected for the same family of reasons. **The highest `Max HR` ever
observed** is 206 bpm on this export, and the ten days carrying the highest values all also carry
ordinary average heart rates (67–87 bpm against a dataset mean of 72.4) — the signature of an optical
artifact rather than a maximal effort. **The exported RHR spread** is real and is what the estimate
responds to, but it is a measurement, not an anchor, so it belongs in the denominator where it is.

### What the quantity is

VO₂ max is the maximum capacity to transport and utilise oxygen, and by the **Fick equation** it is
maximal cardiac output multiplied by the arterio-venous O₂ difference. That is the whole of the
definition this app relies on, and it is also why nothing a wearable measures *is* it: resting heart
rate, HRV, respiratory rate, sleep quality and time-in-zone are all **surrogates** for one of those
two factors, and none of them is either factor.

The reference measurement is **indirect calorimetry** during a graded exercise test — breath-by-breath
gas exchange, with maximality confirmed rather than assumed (a plateau in oxygen uptake, or two of:
heart rate above 90% of age-predicted maximum, RPE ≥ 18/20, RER ≥ 1.15). A number produced without a
mask and a maximal effort is an estimate of that quantity, whatever its precision suggests.

### WHOOP's model, and why none of it is implemented here

WHOOP states that its VO₂ max is a **proprietary three-tier algorithm**, validated against 248
laboratory tests using indirect calorimetry, updating **weekly** rather than per day. The three tiers
are:

| Tier | Inputs |
| :--- | :--- |
| **Passive** (default) | 24/7 resting heart rate, HRV, respiratory rate, sleep quality, time in specific heart-rate zones — plus age, biological sex, height and weight |
| **GPS-augmented** | The passive model plus pace and heart rate from outdoor runs tracked by phone |
| **Ground-truth calibrated** | Anchored to a known lab-measured value |

WHOOP states that **≥ 14 recoveries within the previous 21 days** are required before the passive
estimate unlocks, and quotes a mean absolute error of **3.3–3.7 mL/(kg·min)** and a mean absolute
percentage error under **8%**.

This app implements none of the three tiers, and the reasons are the ones §5 already gives for the
Stress Monitor, sharpened. WHOOP publishes the model's **input set and none of its constants** — so a
substitute would be this app's own fitted guess wearing WHOOP's name. Every input the passive tier
names is a quantity this app *does* hold for a strap day, which makes the temptation concrete and the
answer no clearer: fitting a VO₂ max to them would put a **fourth** estimate of one quantity on a
single screen (the lab's, WHOOP's, Apple's, and this app's) with nothing on any of them to say which
was which. And unlike Sleep Need — where a fitted coefficient was defensible because the fit could be
scored against 909 nights of WHOOP's own output (§4) — there is **no ground truth to fit against
here**: the export carries no VO₂ max column at all, so a fitted model could not be validated on the
only dataset this project has.

The choice this app makes is therefore **not** a substitute for WHOOP's model and must not be read
as one. It does not attempt WHOOP's input set, it is not fitted to anything, and it would not agree
with WHOOP's figure if both were shown side by side. It is a published, cited, independently-derived
estimate that this app can compute from two numbers it already stores, labelled on screen as an
estimate — which is a different thing from a reconstruction wearing WHOOP's name. **The panel
carries that estimate alone** — no HealthKit read-through stands beside it, because a panel holding
two different estimates on different days with nothing to say which was which is the outcome the
paragraph above rejects.

### Why the panel prints whole numbers and no direction

Two properties of the quantity, neither of them a drawing choice.

**It moves on a scale of years.** VO₂ max declines by roughly **10% per decade** after age 25 — about
15% between 50 and 75 — and the per-year decline quoted for the study behind this section is
**0.35–0.62 mL/(kg·min) per year** depending on training status. A day's reading against a 7-day mean
is comparing two points inside that noise, so an arrow on it would be reporting measurement scatter as
a physiological movement.

**Its mode of measurement moves it further than a year of ageing does.** In the same study, rowing
VO₂ max exceeded cycling VO₂ max by **10%** in older subjects and **16.7%** in younger ones — a single
change of exercise modality is several times the annual decline. A reading is therefore partly a
reading of *how* the oxygen was consumed, which is a second reason not to colour it as a verdict.

**So the panel deliberately has no change marker**, unlike the three beside it, and prints whole
numbers: the estimate's own error is quoted in whole mL/(kg·min) — this app's 4.7 from Uth, WHOOP's
3.3–3.7 — so a decimal place would claim a precision below the error bar. The `(EST.)` label and the
absent arrow are the same decision reached from two directions: the first says the number is a model's
output, the second declines to read a trend into it.

### What this section is not evidence for

The physiological figures here — the maximal-test criteria, the decadal and per-year decline, and the
cycling-versus-rowing difference — come from a single study of 11 older and 11 younger rowers
([PMC4968829](https://pmc.ncbi.nlm.nih.gov/articles/PMC4968829/)). It is not a normative reference:
it contains **no** age- or sex-stratified classification table and **no** error statistics for
estimated (as opposed to measured) VO₂ max, so nothing above should be read as either. WHOOP's figures
are WHOOP's own published claims, quoted and not independently verified. This app takes no position
on whether WHOOP's estimate is accurate — only on the fact that it is WHOOP's and not this app's.

Two limits on the model this app *does* now ship, stated here so they are not discovered later:

- **The validation population is not this app's users.** Uth et al. tested 46 **well-trained men aged
  21–51**, and the paper itself says applicability to other groups requires direct validation. That
  validation has not been done here, and this app has no ground truth to do it with — the export
  carries no VO₂ max column, which is the same absence that rules out fitting WHOOP's model.
- **`UserProfile.maxHeartRate` is not a calibrated value.** `GRDBUserProfileRepository` answers
  `190` when no profile row exists, and `UserProfile`'s own default is `195`; neither is derived from
  the user. So for anyone who has not edited their profile, the numerator is a constant this app wrote
  down, and the estimate inherits that. The honest reading is that this panel is an estimate of an
  estimate, which is the second reason it is labelled rather than presented as a measurement. Making
  that field a real calibrated input — a measured `HRmax`, or `UserProfile.estimatedMaxHeartRate(age:)`
  (Gellish), which exists and currently has no callers — is a separate change: it would move every
  Karvonen zone boundary and therefore every strain score, so it needs its own measurement and its own
  guard rather than being folded in here.
---

## 7. Steps: the strap's counter first, and a rhythm-gated detector where there is none

WHOOP publishes no step model — `docs/PATENTS.md` records no step algorithm among the filings, and the
export carries no step column either, so there is nothing here to recover and nothing to fit against.
**This is therefore a calibration, not a recovery of WHOOP's function**, in the same voice as §4's
sleep need and §5's stress thresholds: the shape follows the conventional pedometer literature, and
the two fitted constants are this app's own. **This app's step count will not agree with the WHOOP
app's**, and a disagreement is not evidence that either is wrong.

**There are two producers, and which one a day uses is not a preference — it is what the strap can
supply.** A 5.0/MG banks an `R18` record about once a second carrying the firmware's own cumulative
pedometer and its activity class; where a drain supplies those records, that counter is the day's
source. A 4.0 has no counter field, and a 5.0/MG that has never been drained has no history to read,
so a peak detector over the live 100 Hz motion remains for those cases. **The two never both count the
same window**: banked motion is refused by the step writer (see "Two sources over one day"), because a
drain's `R21` motion and its `R18` counter describe the same span.

### The counter path (5.0/MG, from the drain)

The field map is **the community reference's reverse-engineering, not this project's capture** — `R18` frame offset `57`
is a `u16` cumulative "selected step/motion counter", `63` the activity class (`0` still, `1` walk,
`2` run), `61` the hardware counter while a software override is active, and `64` is `0x10` when that
override is on. `docs/BLE_PROTOCOL.md` §6 carries the offsets and their provenance; no strap on this
machine has produced one yet, and §7 of that file is the capture that would settle it.

A count is the sum of **wrap-aware differences**, not the counter itself:

```
delta    = (current − previous) & 0xFFFF
counted  = delta   when 1 ≤ delta < 512, the source did not change,
                   and delta ≤ 4 × elapsedSeconds      (511 across a gap ≥ 128 s)
                    and the record's activity class is walk or run,
                        once any record in the process has carried a class
coverage = min(elapsedSeconds, 5)   for a trustworthy interval, otherwise 0
```

Five rules sit in that expression, and each is a different way a difference is not a step:

- **The class.** The counter climbs for movement that is not locomotion. Once a record carries a
  class, only walk and run deltas count; a stream that never carries one falls back to counting every
  plausible delta, which is the legacy firmware's rule.
- **The absolute guard.** `512` is the wrap/reboot boundary. A wrap is small (`65,535 → 2` is three
  ticks); a reboot is not. The community reference drops the delta rather than crediting a capped 511.
- **The rate.** Four steps a second is 240 a minute, above a sprint. A 598-tick jump is a
  discontinuity whatever the class says.
- **The source.** At `64 == 0x10` the value at `57` is the software count and the hardware pedometer
  has moved to `61`. Subtracting one from the other invents steps, so a switch contributes nothing.
- **Time.** A repeated or out-of-order record is dropped **without advancing the continuation**, so
  the next genuine delta is measured from the last good record.

**Coverage is a separate answer from ticks.** A still-classed interval with a delta of zero is a
measured day of no walking — a real `0`, not a dash — while a gap earns no coverage at all. That is
why the accumulator returns both figures and why `measuredSeconds` is the absence gate every reader
already uses.

**The counter is counted as one tick per step, with no divisor.** The community reference offers a per-user
`stepTicksPerStep` because its own comment calls `@57` a motion-tick counter; its default is `1.0` and
its changelog records the full-`u16` fix as the change that made the figure sane. This app has no
capture to fit a divisor against, so it takes the default and says so. A scale invented here would be
a fabricated constant; a walk on hardware is what would justify another.

### The fallback detector, and why it is not the raw magnitude

The strap gives three axes in g at 100 Hz (`docs/BLE_PROTOCOL.md` §6, layouts R10 and R21). A wrist at rest
reads **≈1.0 g on whichever axis gravity happens to point down** — so a threshold on `|a|` measures
posture rather than motion, and a strap worn on a still arm all day would read as continuously
"above zero". The detector therefore removes a **per-axis trailing mean** first and judges the
magnitude of what is left:

```
linear_k   = a_k − mean(a_k over the last gravityWindowSeconds)      for each axis
magnitude  = |linear|                                                 (the Euclidean norm)
```

That is the whole of the signal conditioning. There is no band-pass filter and no per-axis scaling:
the two generations carry **the same two scales** (`1/4096` g/LSB, `docs/BLE_PROTOCOL.md` §6), so one
threshold means the same thing on a 4.0 and a 5.0 MG, which is the fact that lets this be one model
rather than one per strap.

### The rule

The magnitude is smoothed first, then a step is a **local maximum** of the smoothed signal that clears
an adaptive level and belongs to a rhythm:

```
smoothed = mean(magnitude over smoothingWindowSeconds)
level    = max(minimumPeakAmplitudeG, mean(smoothed) + thresholdSigmas × sd(smoothed))
candidate = smoothed peak > the sample before and after it
          && peak > level
          && seconds − lastCandidateSeconds >= minimumStepIntervalSeconds
step      = a candidate counted once it belongs to a train of minimumRhythmicPeaks
            candidates within rhythmWindowSeconds whose consecutive intervals
            differ by no more than intervalRatioTolerance
```

Two properties of that level are the design rather than a detail:

- **It is adaptive, so a hard walk and a gentle one both count.** A fixed threshold would count every
  step of a run and none of a stroll. §16 asserts this directly: the same waveform at 20× the
  amplitude returns the same count.
- **It has a floor, so noise is not a step.** `mean + 1σ` scales with the signal, and a signal of
  noise has a mean and a spread of the same order — so a purely adaptive rule would accept the
  largest excursions of a resting wrist's sensor noise. `minimumPeakAmplitudeG` is what refuses them.

**The smoothing and the rhythm gate are the two rules that stop one stride counting several times.**
A one-sample peak test at 100 Hz sees the sensor's own ripple, and a stride's magnitude lobe can carry
several such maxima; a 0.1 s mean removes them. More importantly, a footfall and a wrist flick are the
same transient, and no amplitude threshold separates them — only their *sequence* differs. So a
candidate is not counted when it is found. It joins a train, and the train is counted when it is three
peaks with consistent intervals; a lone peak, or a pair, is a hand moving and counts zero. Once a train
is open, each subsequent candidate counts immediately, so a steady walk is not delayed after its first
two steps. A gap longer than `maximumIntervalSeconds`, or two intervals that differ by more than
`intervalRatioTolerance`, closes the train.

**The cost is stated rather than hidden**: a walk of fewer than three steps counts zero, and a cadence
below roughly 40 steps/minute cannot establish a train. That is the specificity every wrist-worn
pedometer trades for not counting its wearer's hands, and it is why the figure is an estimate.

### Constants

| Constant | Value | Basis |
| :--- | :--- | :--- |
| `cadenceBandHz` | `0.5...3.0` | Conventional walking and running cadence: 30–180 steps/min. Three others are derived from it |
| `minimumStepIntervalSeconds` | `1/3` s | `1 / cadenceBandHz.upperBound` — a **180 step-per-minute ceiling**. Derived rather than written beside it, so a cadence the band admits cannot be refused by an interval outside it |
| `thresholdWindowSeconds` | `2.0` s | `1 / cadenceBandHz.lowerBound` — one period of the slowest cadence the band admits, so the window always spans a complete stride |
| `maximumIntervalSeconds` | `2.0` s | The same lower edge, used as the longest interval a train may contain and the gap that closes it |
| `gravityWindowSeconds` | `1.0` s | Long enough to average out a stride, short enough to follow a turning arm |
| `smoothingWindowSeconds` | `0.1` s | A ten-sample low-pass at 100 Hz. Takes a σ = 0.04 s bump to ≈79 % of its peak, leaving the 0.1 g fixture 34 % above the floor |
| `minimumRhythmicPeaks` | `3` | Two transients are a wrist moved once and put down; three give two intervals a rhythm can be tested from |
| `rhythmWindowSeconds` | `3.0` s | Two periods of the band's lower edge plus a margin — a shuffle at the slowest admitted cadence can still establish a train |
| `intervalRatioTolerance` | `2.0` | `max/min ≤ 2`: a walk's cadence drifts, a hand moving to a task does not repeat |
| `thresholdSigmas` | `1.0` | **This app's own** — one of the two a capture would fit |
| `minimumPeakAmplitudeG` | `0.05` g | **This app's own** — the other. A bump train's peak is attenuated by roughly `0.85 ×` its amplitude by the gravity window, so 0.05 g admits a genuine ~0.06 g arm swing and refuses a resting wrist |

The two fitted constants are the ones a capture against a real wrist would move. The band and the
intervals derived from it are conventional figures, not measurements this app made.

### Two sources over one day

The counter arrives in a drain (historical, batched, possibly spanning days); the detector runs live.
They overlap in time, so the writer has one rule and a ledger:

- **Banked motion never reaches the detector.** `MotionPayloadDecoder` accepts a drained `R21` record
  as readily as a live one, and a drain's motion and its `R18` counter describe the same span.
  `TrackStepsUseCase.ingest` refuses any batch whose timestamp came off the strap, so the counter owns
  all history and the detector sees only live motion. `RecordMotionUseCase` still consumes the banked
  batch for sleep epochs — this is one consumer's rule, not the stream's.
- **The first counter record for a day replaces that day's detector total.** From that moment the day
  has a ledger — counter ticks, counter coverage, and a live tail — and the detector accumulator is
  dropped. The row is replaced, not added to, which is the double count this rule exists to prevent.
- **A counter record overtaking the live tail drops the tail.** The record says the strap has counted
  up to its instant; live steps the detector counted before that instant are about to be counted
  again. The few seconds of lag between the drain and the live edge cost their detector steps once and
  come back in the counter's next interval.
- **The ledger is persisted before the row.** `stepCounts` has no provenance column, so a stored total
  cannot be split into counter and detector contributions. `StepCounterStateStore` holds the split (and
  the counter continuation), and on a relaunch the ledger is the truth the row is recomputed from.
  Writing the row first would be a total nothing could reproduce.
- **A day's stored seed is dropped when its counter coverage begins.** Steps from earlier in the day
  that the drain does not cover are lost once, at the moment the counter takes over. That is the
  migration cost of a source change; the alternative is keeping a total that cannot be attributed.

### Why the count is accumulated and not computed on read

A full day at 100 Hz × 3 axes is **≈26 million samples**, so a detector run on read would re-walk a
day's motion to redraw one tile. `StepAccumulator` is therefore **incremental**: it holds only the
gravity ring, the last accepted peak instant and the running count, takes batches as they arrive, and
the count is **stored** in a day-keyed row (`v13`'s `stepCounts`). It carries the two things a
relaunch needs — `baselineStepCount` and `measuredSeconds` — so a process that starts at noon
continues the morning's count rather than restarting it, and reports only the coverage it actually
has.

**Filter state is per-process and is not persisted.** A relaunch starts the gravity and threshold
windows empty, so the first second of motion after a relaunch is judged against a partial window and
can miss a step that a continuous process would have counted. That is the honest cost of not
persisting filter state, and it is bounded by the two windows above. **The counter's continuation is
the exception and is persisted**, because a counter is meaningless without its previous value: losing
it would lose a real delta rather than one second of warm-up.

### Where the samples come from, and why the day key differs per transport

One `MotionBatch` type carries the motion from both generations and both transports, so the
accumulator and the detector have one input and no per-strap branch. The counter is a second stream,
`StepCounterStream`, decoded from R18:

| Frame | Generation | Layout | Transport | Feeds |
| :--- | :--- | :--- | :--- | :--- |
| `0x2B` / 43 | 4.0 | R10, 1910 bytes | **live only** | detector |
| 43 | 5.0 / MG | R21, payload 1229 (frame 1244) | live | detector |
| 47 | 5.0 / MG | R21, payload 1229 (frame 1244) | **banked** | dropped by the step writer; `RecordMotionUseCase` still uses it |
| 47 | 5.0 / MG | R18, payload 109 (frame 124) | **banked** | counter, activity class, source |

The layouts are in `docs/BLE_PROTOCOL.md` §6 and are **frame-absolute**; the decoder subtracts the
profile's payload origin. Only R21 carries the strap's own clock, which `MotionBatch.timestampIsFromStrap`
makes explicit: a **live** record is keyed on its arrival instant (for a 100 Hz stream, arrival *is*
the measurement instant), while a **banked** record is keyed on its own unix stamp and is refused
rather than filed under the day it was fetched. The wrong-day hazard is the same one `RTC_LOST` poses
to the heart-rate drain, and it is why the stamp is read rather than substituted.

**All three rows are wired, and none of them has been exercised.** `WhoopBLEManager` sends the motion
enable on connect — three frames for a 4.0, two for a 5.0/MG — so the live record arrives while the
app is connected and running. The banked row arrives through `docs/BLE_PROTOCOL.md` §4's drain, which asks
the strap for its flash history and acknowledges each batch; `HistoricalDrainSession` owns the batch
structure and `MotionPayloadDecoder` owns the payload, so a banked record produces **the same
`MotionBatch`** the live path does — which is the whole reason the accumulator and the detector have
no per-strap branch. What is identical between them is the type they produce; what differs is the day
key, per the paragraph above.

**The 4.0 is the generation whose step path is live-only**, and that is a fact about its flash rather
than about this app: its high-rate layout is live-stream only, and its flash holds the 1 Hz
accelerometer rollup that cannot carry a cadence. So a 4.0 counts steps while the app runs and is
connected, and a window it missed comes back coarser rather than absent. The 5.0/MG banks the full
100 Hz buffer, so its count survives the app not being there.

The implementation status of both legs is `docs/BLE_PROTOCOL.md` §3 and §6; what a green suite does and
does not prove about them is the paragraph below.

### What this model cannot do

It counts **steps**, and nothing else — there is no stride length, no distance and no cadence
estimate. The detector has been exercised against hardware **once**: a counted walk read within a few
percent and a resting wrist read 0 for two minutes, which is the first evidence the old peak rule is in
the right place — and it is one walk on one wrist, not a calibration. The export carries no motion at
all, the suite still asserts the arithmetic against synthetic waveforms with known counts, and **a
passing run is still not evidence that a real wrist's motion matches a pedometer**, so no screenshot
should be offered as such.

**The counter has never been read from a strap at all.** Its offsets are the community reference's finding, its two
semantics (a motion-tick counter, and an activity class that is the strap's own guess) are unverified
here, and its one-tick-per-step scale is the community reference's default rather than this app's fit. The one-shot
`step_counter` diagnostic records the first sample of a connection so a sideloaded run can show the
bytes before anyone trusts the number. Until that runs, the honest summary is: the counter is the
better source *if* the field is where the reference says it is, and the fallback detector is the one
with hardware evidence behind it.

## 8. The activity detail page: an activity's own history, and its five zone rows

Three quantities on that page are compared against the same activity's past rather than against the
user's whole record, and one of them is read out of WHOOP's file rather than computed. The three
belong together because they share a window and a floor, and because each one's absence rule is the
reason it can be drawn at all.

### The window is the last ten sessions of that activity, not a calendar window

`ActivityBaseline.window(for:in:)` takes the sessions of the **same activity name**, **strictly
before** the target's `startedAt`, the target excluded from its own baseline, and caps the result at
the last **ten** of them. The cap is applied **after** the two filters, which is the part that is easy
to get wrong: a `.prefix(10)` before the name filter takes the ten most recent sessions of *anything*
and then discards most of them.

`RecoveryScoring.baselineWindow` cannot serve here for a structural reason as well as a measured one.
All four of its overloads are **day-keyed** and snap both sides with `.startOfDay`, and a
`WorkoutSession` has `startedAt`/`endedAt` instants and no `date` keypath at all. So this is a second
window type rather than a call into that one, and the floor is not restated: `minimumBaselineDays` is
forwarded from `RecoveryScoring`, so the two cannot come to disagree about how much history a
comparison needs.

**A 30-day calendar window was measured against the alternative over the bundled export**, counting
prior sessions that reach the 3-session floor:

| Activity | n | ≥3 prior in 30 d | ≥3 prior in 365 d | ≥3 prior in last 10 |
| :--- | ---: | ---: | ---: | ---: |
| Walking | 222 | 193 | 219 | **219** |
| Yoga | 89 | 74 | 86 | **86** |
| Basketball | 28 | 8 | 25 | **25** |
| Hiking | 17 | 3 | 11 | **14** |
| American Football | 16 | 5 | 10 | **13** |
| Running | 10 | 0 | 2 | **7** |

The last ten sessions beat the calendar window on every row and tie it on the dense ones, and the
reason is simply that a person's activities are not evenly spread: a 30-day window draws a dash on 20
of 28 `Basketball` sessions, which is the case the page exists for. `SleepConsistencyMath`'s
four-record window is this repo's existing precedent for a sparse series — the same argument at a
different sample size.

Matching is `ActivityName.matches`, which trims and case-folds. **The abstention group is baselined
like any other name**: `Activity` and `Other` are words WHOOP writes on 208 of the export's 673 rows,
so they are a history rather than a hole, and there is no special case here to forget.

### The band is the middle half of the window, in minutes

`ActivityBaseline.summary(for:priorSessions:)` bands the window's durations at the **25th and 75th
percentiles** through `BaselineStatisticsMath.percentile`, which is R's `quantile(type = 7)` and
NumPy's default — the same helper `SleepStageRangeScoring` uses, so the two bands are the same
statistic rather than two that happen to look alike. `Typical` orders its own pair on construction, so
no caller can be handed an inverted band.

Everything is withheld below the floor, **including the session count**, and that is deliberate: the
count is what the card's footnote prints, so a window too thin to band must also be too thin to
describe. Duration and strain are banded over the window itself; **the step mean is taken over a
second population** — the window sessions that carry a count at all. Averaging `?? 0` over a window in
which eight of ten sessions have no stored count reports a mean step count near zero for a history
that is simply unstored, which is the fabrication every absence rule here excludes. So `meanSteps` and
`stepSessionCount` are computed over the sessions that carry one, and either can be absent while the
duration and the strain are not.

### The zone rows, and why `0% · 0:00:12` is unreachable here

Each of the five rows prints its BPM range, its whole percent and its time, and the percent and the
time are **one share of one duration**:

```
percent_i = hrZonePercents[i]                        (whoop's own figure, stored verbatim)
seconds_i = percent_i / 100 × durationSeconds        (this app's division, done once)
```

That single-source rule is what makes the reference's `ZONE 1 … 0% · 0:00:12` **impossible to
reproduce here**, and the reason is a measured property of the file rather than a choice: **every one
of the 3,365 `HR Zone n %` cells in `workouts.csv` is a whole number** — measured, zero fractional
values. The reference computes seconds from a finer internal share and rounds only the percent for
display. This app is handed the already-rounded percent, so `0%` implies exactly `0:00` and `1%` of a
958-second session implies `0:09`. The row can never contradict itself, which is a better property,
but it is quantised to 1% of the session and it will look different from the WHOOP app.

Two absences are distinguished, and the distinction is the whole reason `ActivityZoneRow` is a type:
a session with **no block** draws `—` on all five rows, while a stored block of five zeroes is a
**measurement** — 45 of the export's 673 rows are exactly that, workouts that never reached zone 1 —
and draws a real `0%` beside `0:00:00`. A fractional percent is refused outright rather than rounded,
because a fraction is a value from some other producer and rounding it would invent a reading instead
of losing one.

The five times sum to **at most** the session, never to it. The remainder is time below zone 1, which
WHOOP publishes no column for — the same fact §2 records about the strain page's two zone rows, and
the reason these are not derived through `WholePercentMath`, which would make the column sum to
exactly 100 and claim the five bands cover the session.

**The BPM boundaries are this app's and the shares are WHOOP's.** The edges come from
`StrainAccumulatorMath.computeZones(maxHR:restHR:)`, the same table `CalculateStrainUseCase` scores
with, so the page introduces no third definition of a zone. On a fresh install that table is built
from `GRDBUserProfileRepository`'s cold-start **190/60** pair, which is indistinguishable from a
user-supplied profile — so the card says on its face that the boundaries are this app's. Zone 5's top
end is printed open (`177+`) rather than as `177-190`, because its ceiling is the profile's nominal
maximum rather than a measured one and a strap reports a rate above it the moment a session is harder
than the profile assumes.

### What this section is not evidence for

The comparison is absent on most of what this app can show. The band and both badges need ten prior
sessions of that activity, and a fresh install has one session; `workouts.steps` is live-only, so the
step row is a dash on **all 673 imported sessions**; and the heart-rate trace is drawn from
`biometric_samples`, which holds rows only for a strap night — the export carries no heart-rate
series at all, so every imported night's trace is permanently empty. A passing suite here asserts the window, the percentile, the divisions, the
storage round trip and the page's own strings — **not** that a strap produces any of them.

---

## 9. A fast's page: the nights a fast covered

The activity detail page draws a second layout when the session is a fast — a duration, a recovery
figure, a chart of the nights the fast covered, and a sentence under it. **That is the whole page**: the
`TYPICAL RANGE` header and the five `HEART RATE ZONES` cards are dropped rather than dashed, on the
user's own instruction, so a fast's page ends at the sentence. Everything on it is derived on read:
**no migration, no new column, and no stored fasting state of any kind.** This section carries the one
substitution, the enclosure rule that decides which nights the page is about, and the rules that keep
one chart on one scale.

### There is no fasting score here, and `docs/PATENTS.md` is the reason there is nothing to substitute against

Every other model in this document has a WHOOP shape to substitute *for*. Fasting does not:
**`docs/PATENTS.md` has no fasting section**, and its one occurrence of the word is unrelated. WHOOP
ships no fasting feature, so there is no disclosed model, no claimed range and no anchor input for
this app to be measured against — **nothing is being claimed, so there is no gap.**

This is a stronger position than the other sections are in, and it is worth stating plainly rather
than leaving to look like an oversight. §6 substitutes a published equation for WHOOP's undisclosed
one, §5 substitutes this app's constants for WHOOP's undisclosed ones, and both must say which of
their numbers are whose. Here there is no counterpart to be whose.

**What that forbids is a "fast recovery score".** A fasting app can publish one because it also reads
glucose and ketones; this app has no sensor for either — `biodata.json`'s `glucose_data` holds zero
rows in every file on this machine — so such a figure would be a number with no ground truth anywhere
and no way to falsify it. The reference screenshot's `METABOLICALLY IMPROVED` is that claim, and no
element of this page makes it.

### The figure is the mean of the enclosed nights' own stored Recovery scores

The substitution, stated as one sentence: **the number above a fast's chart is the mean of the
Recovery scores of the nights the fast covered.**

It needs no new math, and that is the whole argument for it. `RecoveryMetric.score` is uniformly
`RecoveryScoring`'s output — `WhoopExportImporter` recomputes the score rather than storing WHOOP's
own column, and `CalculateRecoveryUseCase` writes the same function's answer — so every night in the
mean is the same quantity on the same scale as the ring on Home. There are no new weights, no new
scale and no constant that cannot be checked.

It is a **worse claim than the reference's**, deliberately: it says *your recovery while fasting*, not
*the fast worked*. It is documented as a substitution the way `SleepNeedMath` is.

Two properties follow from where the figure comes from:

- **A placeholder row is not a night.** Rows written before the no-placeholder change carry
  `hrvValueMs == 0` beside a reserved `score: 0`, and averaging one in would drag the mean toward zero
  and let `RecoveryState(score:)` colour it red — the trap `CLAUDE.md` records for the Home ring. The
  night list is filtered on `hasMeasurement` **before** the mean, and the same filtered count is what
  the badge under the figure states.
- **The mean is rounded before it is tiered, and which tier 66.5 lands on is a decision rather than
  arithmetic.** `Double.rounded()` is `.toNearestOrAwayFromZero`, so 66.5 is 67 — green — and 33.5 is
  34 — yellow. A mean is not a score `RecoveryScoring` produced, so this is pinned by assertion.

The badge reads `OVER N NIGHTS` — the basis, not a claim — which is the same provenance the page's
`comparisonBasis` note already prints under its stat columns.

### The enclosure rule, and why it is not `WorkoutSession.covers(_:)`

> A `recoveries` row dated `D` describes the night that ended on the morning of `D`. The fast covered
> it when the fast was **already running when `D` began**:
> `startedAt.startOfDay < D && D <= endedAt.startOfDay`.

Both sides are snapped to the calendar day and both halves are load-bearing. The right-hand side is
snapped because the fast's end instant is on a day that day's night belongs to — a fast ending 11:01
on 2024-10-10 covered the night that ended that morning. The left-hand side is snapped for the
opposite reason: a fast that began at 21:00 on 2024-10-06 did **not** cover the night that ended that
morning, since that night was over fifteen hours before it started.

**`covers(_:)` is the wrong predicate here and it is a one-line change away.** It is the half-open day
overlap and it is correct for Home's `ACTIVITIES` card, where the question is *which day was this
session underway on*. As an enclosure test it credits the fast with **the night before it started**:
`covers(2024-10-06)` is true for the flagship fast, so 10-06's row — from a night that had already
ended — would land in the score's mean. Measured over the bundled files in America/New_York, the two
predicates differ on **17** fasts, and `covers` reports **19** of the 170 enclosing at least one night
against this rule's 18, with a maximum of **5** nights against its 4. The extra night is always the one
before the start.

**Its error direction, stated so the shape of the failure is known.** A fast that starts in the small
hours of `D` and ends later the same day reads as covering nothing, though it ran through `D`'s
morning reading. **The app cannot do better**: a `RecoveryMetric` stores a snapped day key and no wake
instant — `WhoopExportImporter` writes `startOfDay(wakeOnset)` — so "the night's wake onset falls
inside the fast" is not expressible from what is on disk. Where a day key cannot distinguish, an
absence is the honest answer rather than a guess that would credit the fast with a night it may not
have covered.

**One consequence to know rather than discover:** two fasts on one day (a 04:00–08:00 and an
18:00–22:00) draw on the same single recovery row, so one night can be enclosed by two fasts and
neither page can say which of them it was about.

**And the counts are zone-dependent, like every other export measurement here.** `startOfDay` is
`Calendar.current`, so a fast near midnight encloses a different set of days in a different zone. Over
the bundled files, measured in **America/New_York**:

| | value |
| :--- | ---: |
| bundled fasts | 170 |
| enclose at least one recovery night | **18** |
| most nights any one fast encloses | **4** |
| fasts drawing the absence line | **152** |

At UTC the same files give 15, 3 and 155, and at Asia/Tokyo 8, 4 and 162. So **the chart is a
small-multiples chart of one to four columns, not a week** — the reference's seven is unreachable on
this file — and no count above belongs in an assertion without its zone.

**Why the other 152 are empty is a fixture artifact and not a limit.** The recovery record begins
2023-07-23 while 118 of the 170 fasts are from 2022 and 151 start before the record begins at all.
Every fast a live user takes while wearing the strap encloses its nights; measured on the fasts that do
have history, prior recovery days available within 30 days is 24–30, so `minimumBaselineDays` is always
satisfied.

### One baseline window, taken before the fast started

Every bar on the chart is a z-score, and all three quantities are scored against **the same window**:
`RecoveryScoring.baselineWindow(before: session.startedAt, in: history)`.

- **One window and not one per night.** It is a single stated reference — *your baseline as it stood
  before this fast* — so every column shares one denominator per metric. A window per night would let
  two columns of one chart be drawn against two different scales while looking identical.
- **Taken strictly before the fast started**, so the fast is never scored against itself.
- **Read over `baselineWindowLookbackDays` (180) back, not 30**, because that window is the last 30
  days *that have rows*: a caller fetching 30 calendar days can silently fill it from fewer days than
  the score above it used.
- **Each quantity is withheld below `RecoveryScoring.minimumBaselineDays` (3) days of its own**, and
  the three thresholds are separate because the three windows differ in size: a month of HRV readings
  routinely comes with four respiratory rates. `BaselineStatisticsMath.baseline` substitutes a
  **cold-start constant** when handed nothing — 65 ms RMSSD, 54 bpm — which is right for scoring a
  first day and wrong to draw, since a bar computed against a constant would be a confident statement
  about the user's physiology made from a number nobody measured.

### The never-mix rule narrows the plotted nights, not only the window

SDNN and RMSSD are different quantities on different scales, and pooling them computes a z-score
between two distributions and pins the answer to the clamp. **The failure is silent, because a wrong
z-score is still a number in range.** The metric in force is **the newest enclosed night's**
`hrvMetric` — `MetricWeek.hrvBaselineMetric`'s rule — and it narrows two things:

1. **The window.** Only days matching the metric in force contribute to the HRV baseline.
2. **The plotted nights.** A night whose own HRV is SDNN has **no reading on the scale every other bar
   of the chart is drawn against**, so it draws no HRV bar at all. This is the half that is easy to
   miss, and it is why the narrowing is at the `hrvZScore:` argument rather than only in the window.

Drawing such a night against the window would put one column of one fast on a quantity the chart does
not plot. It draws no bar instead — the same answer an absent reading gives, so the chart needs no
third state.

**Resting heart rate is deliberately not narrowed**, and that is not an oversight: it does not depend
on which HRV quantity was recorded, so it legitimately draws on the whole window.
`RecoveryScoring.baselines`' own reasoning, kept. The suite pins the two directions apart by sign: a
mis-pooled HRV night reads ≈ −0.52 where the correct answer is +1, while the RHR night reads 0.9129
against the pooled window and 0.0 against a wrongly narrowed one.

### The respiratory rate's count gate, and why there is no fallback

`BaselineStatisticsMath.baseline` requires a fallback mean and standard deviation, and **respiratory
rate has no cold-start pair anywhere in this app** — `HRVMetric` has `coldStartMeanMs`/`coldStartStdDevMs`
and `RecoveryScoring` has the resting-heart-rate pair, but RR has neither. So an ungated call would
compute a z from numbers this app invented.

The gate therefore is not `values.count >= minimumBaselineDays` as a quality floor; it is the only
thing standing between the chart and a fabricated baseline. A thin RR window **withholds the RR bar
entirely** rather than drawing one, and the fallbacks passed to `baseline` are `0`/`0` — the honest
placeholder for *a constant this call is not allowed to reach for*, so no call site looks like it
wants the cold start.

### The 5% coefficient-of-variation floor, with its measured binding rates

`BaselineStatisticsMath.baseline` returns `max(observedStdDev, |mean| × minimumCoefficientOfVariation)`,
where the constant is `0.05`. Measured over the bundled export, that floor **binds** on:

| quantity | windows where the floor is the denominator | median within-window CV |
| :--- | ---: | ---: |
| respiratory rate | **91%** | 3.1% |
| resting heart rate | 15% | — |
| HRV | 0.1% | — |

So RR's denominator is usually `0.05 × mean` rather than its own observed spread. **The direction is
the safe one and worth stating:** the floor *raises* the denominator, so a given respiratory-rate move
draws a **smaller** bar than its own raw spread would give. RR reads conservatively. The alternative —
dividing by the raw spread — would draw a 4σ bar off a three-breath difference on a thin window, which
is the fabrication class this app forbids. And because all three metrics share one window, the floor
cannot put two columns of one fast on two different scales.

The practical consequence for anyone writing a fixture against a pinned z-score: **pick a spread that
clears 5% of the mean first.** A window of 58/60/62 bpm has 3 as its denominator and not 2, and every
literal downstream moves with it.

### The σ axis is fixed, one-sided, and it is not `FittedAxis`

The chart plots z-scores against an axis whose foot **is** the baseline. `0...4` is the standard scale,
widening in whole units until it contains the tallest column the fast drew.

**It is one-sided because the drawing is: a fall shrinks a segment rather than hanging one below the
rule.** Every segment grows up from the baseline; a reading below its own mean draws a *shorter*
segment, and one exactly at its mean draws none at all. That is the user's own instruction — *"if they
go negative just shrink it"*, and *"the lower one goes the less it shows on the bar"* — and it is the
one decision on this page whose alternative was a different picture rather than a different style. A
diverging stack would have needed a lower bound, a second set of per-side offsets and the rule drawn
across the middle of the frame; shrinking needs none of the three, and it keeps the reader's eye on the
baseline as the single thing every column is measured from. `FastingRecoveryAxis` therefore stores **no
lower bound at all** — it would be a number nothing can reach.

**The cost is stated on the screen rather than left to be discovered.** A night whose readings all sat
at or below their baselines draws an empty column, and an empty column is otherwise this chart's word
for *nothing was measured*. Nothing in the drawing distinguishes the two, so the caption under the
section label says it once: *a reading that fell shows less of it rather than a block below the line.*
The sentence under the chart reads the same z-scores and is the other place a fall stays legible.

Three things about the scale are decisions:

- **It is not `FittedAxis`.** That type exists because HRV, RHR and RR have no definition to fix a
  scale to. **A z-score has that definition**: the unit is one σ of the user's own window, `0` is the
  baseline mean, and the quantity is already dimensionless. A fitted σ axis would also be the one thing
  the house rule forbids — it would draw a 2σ night identically whether it fitted to 2 or to 4, which is
  the same defect as an auto-scaled Stress Monitor.
- **What it is fitted to is the column's total, not an individual z.** The chart stacks one night's
  three quantities into one column, so a column reaches the *sum* of its excursions — up to `3 × 4σ`
  if every reading were pinned at the clamp. The scale follows what is drawn, which is the only honest
  thing for it to do: a segment's length is its own excursion read against this axis, so an axis too
  short for the tallest column would measure every segment in it against the wrong ruler.
- **The grid step is keyed to a *line count*, not to the bound.** `maximumLinesPerMargin` (9) is what
  the 132 pt margin can carry at 10 pt type, and the step doubles until the count is inside it — so a
  12σ night rules at `2/4/6/8/10`, five lines, rather than at every unit. Keying the step to the value
  instead would leave a five-unit margin drawing only four comfortable rules while a twelve-unit one
  doubled: the same rule expressed against the wrong quantity.
- **`0` is a gridline the axis would otherwise draw, and it is excluded from the furniture**, because
  it is the frame's own foot and the chart draws no rule there at all. The suite pins that the standard
  scale rules exactly `+1σ`, `+2σ` and `+3σ`, and that every line it lists is strictly above zero.

**Every z goes through `BaselineStatisticsMath.zScore` and never an inline division.** The clamp to
`±maximumAbsoluteZScore` (4.0) lives only in that function, and `RecoveryMetric.restingHeartRate` is a
non-optional `Int` carrying a reserved `0` on a placeholder row — an inline `(0 − 54) / 3.5` is `−15.4`.
The shrink rule hides that number from the drawing, but it would not hide it from the *axis*: a fit
reading a raw `−15.4` would widen the frame for a segment that is never drawn.

### The three segment colours are a ramp of one hue, not a verdict scale

**The user's own instruction** — *"make the bars 3 shades of blue"* — and the third palette this
drawing has had. The two it replaces were rejected for different reasons that come to the same one.
The first was the reference screen's own swatches, three unrelated tints borrowed from another app's
screen and related to nothing here. The second was this app's three verdict accents, `recoveryGreen` /
`recoveryYellow` / `recoveryRed`, which put the recovery **ring's** scale on a chart whose subject is
not a verdict: a z-score is a distance from the user's own mean, and an HRV that fell is not a red
night.

A ramp of one hue claims exactly one thing — *these are three quantities on one scale* — which is what
a stacked column is. **The ramp runs light at the top of the stack to deep at its foot**, which is the
order the legend lists the three in (HRV, then resting heart rate, then respiratory rate) and the order
the segments stack, so a reader holding the legend holds the key to the column as well. All three are
pale enough to read on `homeBackground`; the deepest is a solid mid blue rather than a navy, because a
segment is a filled area on a near-black ground and a shade that separates only from its two neighbours
separates from nothing at all.

Three tokens in `Theme.swift` (`fastingChartHRV` and its two siblings) and **one** mapping,
`FastingMetric+Extensions.swift` — the fourth of the app's value-into-a-colour mappings, beside
`RecoveryState.color`, `SleepStageType.color` and `FastingZone.color`, and the one rule they all
follow: a value becomes a colour in exactly one place, so two screens cannot come to draw the same
quantity two ways. Nothing in that mapping picks a hue; if the ramp is ever re-measured, `Theme` is the
one file that moves.

### The sentence under the chart

The reference composes a narrative sentence from the same numbers its bars are drawn from, and so does
this one — **from the same z-scores, so the sentence cannot describe a different set of nights than the
bars above it.**

Each metric gets one of three positions — **above**, **at** or **below** the baseline — read at a
threshold of **half a σ**, and the vocabulary depends on how many nights there are:

| nights | HRV, above the baseline |
| :--- | :--- |
| one | `HRV finished above your baseline` |
| two or more | `HRV climbed above your baseline` |

`finished` rather than `climbed` for a single night is not style: `climbed` and `fell` claim a
*direction* from a single reading, which is a trend this arithmetic never looked at. The three
positions are computed identically either way, which is what keeps the two vocabularies a change of
verb rather than a change of rule. The two-or-more form compares the **last** column against the
**first**.

This is a statement about arithmetic on the user's own window, not about physiology: *HRV climbed above
your baseline* means the newest night's z-score is more than half a σ above the mean of the window
taken before the fast began. The sentence is a `nonisolated static` on the series type for the reason
this page's other strings are statics — the runner has no renderer, so a sentence composed inside a
`body` is a sentence nothing can assert.

### The stop-fasting line, and the app's second band table

Under the trend sentence the page prints one more line, and it answers a different question: not *what
did these nights do* but **what should I do about it**. It bands the same figure the sentence above
bands, and it bands it differently.

| band | score | lead-in | live fast | ended fast |
| :--- | :--- | :--- | :--- | :--- |
| steady | ≥ 67 | `Recovery holding.` | *Your recovery is at 74% over the 4 nights so far. Nothing here says to stop.* | *Your recovery held at 74% across these 4 nights.* |
| caution | 51–66 | `Recovery slipping.` | *Your recovery has averaged 60% over the 3 nights so far — worth watching if you carry on.* | *Your recovery averaged 60% across these 3 nights — worth watching if you fast this long again.* |
| stop | ≤ 50 | `Stop signal.` | *Your recovery has averaged 28% over the 4 nights so far. This is the signal to end the fast.* | *Your recovery averaged 28% across these 4 nights — a fast that runs it this low is one to end earlier.* |

**Two band tables now exist for one number, and that is a decision rather than a drift.** `RecoveryState`
bands a recovery score 67 / 34 and is the one definition of the recovery tiers — Home's ring, the
Recovery tab, and the figure immediately above this sentence all read it. `FastingRecoveryGuidance.Band`
bands the *same* score 67 / **50**. The reason is that a fast is itself a stressor: a score that means
*make it a hard day, you are recovered* for an ordinary morning does not mean that on day four of not
eating, so the point at which the app says *stop* sits higher than the point at which it says *go easy*.

**The cost is stated on the screen rather than left to be found.** At a score of 45 the figure above the
line is **yellow** — it reads `RecoveryState` — and the words under it are a stop signal. The line is
therefore drawn in `Theme.textSecondary` and in **no band colour at all**, with the band carried by the
lead-in's own words. Two colour scales for one number on one screen is the fault this arrangement
exists to avoid, and the alternative — re-tiering the figure for the fasting page so the two agree —
would put a score that is green on Home and yellow here, which is worse.

The numbers have **no published source and are not fitted.** `docs/PATENTS.md` holds no fasting section
at all — WHOOP ships no fasting feature — so unlike the recovery tiers (WHOOP's own 66/33) there is no
disclosed shape to substitute against and nothing to fit a constant to. They are this app's authored
guidance, and they are asserted at all four edges plus the fallback, on the rule that a band table
nobody can see is a band table nobody can correct.

**The tense is the fast's own state and not the screen's.** A fast that has already ended cannot be
stopped, and the page is drawn almost entirely for fasts that have: all 170 bundled ones have ended, and
a fast only ever arrives from a Zero export. So the live arm is reachable only from a fixture, and the
retrospective arm is what a reader actually sees — which is why the ended-stop arm turns the
instruction to the *next* fast rather than printing *end the fast* under one that stopped three days
ago. The predicate is `ActivityFigure.isInProgress(_:now:)` and **not** `DayBarRules.isToday`; the day
test belongs to the row's `ACTIVE` label, and asking it here would make a fast's own tense depend on
which day the user is looking at.

**Nothing in the line claims the fast produced the number.** *Your recovery averaged 28%* is a statement
about the user's own nights; there is no glucose and no ketone sensor anywhere in this app, so *the fast
cost you recovery* would be the same fabrication this page's z-score sentence is forbidden. The named
action is a response to a measurement, not a diagnosis of one, and a §19 assertion sweeps all six arms
for causal wording so a future rewrite cannot quietly introduce one.

### What this section is not evidence for

**The page's own read is asserted, and the drawing is not.** `simctl` drops the synthetic drag that
would move a trim handle, so a screenshot of a trimmed fast proves nothing about whether the page
re-derived its nights; that is a database block's job, and it is the only place the fifth repository
parameter, the 180-day window and the enclosure filter are exercised in one path.

Three specific gaps:

- **The chart has no renderer in the suite.** Its geometry constants, the legend and the column
  arrangement are in `FastingRecoveryChartView`'s `body`, and what is asserted is the series they are
  drawn from. **One constant has since been pulled out of that gap and asserted, and the way it got
  there is the argument for pulling out the next one**: the date strip's height, which was `18`
  against a two-line label whose own line boxes are `12` and `14`. The label is centred in the strip,
  so a strip eight points too short spilled it out of *both* ends at once — the weekday's ascenders
  drawn through the baseline rule the columns stand on, the day number down into the legend — on every
  fast's page, through every green build and the whole of this suite. A screenshot caught it and
  nothing else could. The strip is now derived from its own text and its inset rather than picked, and
  §19 asserts that the label's top clears the rule and its foot stays inside the strip.
- **No fast on this machine is in progress.** All 170 bundled fasts have ended, so *two* live branches
  are reachable only from a fixture and a screenshot cannot show either: the row's `ACTIVE` label, and
  the stop-fasting line's live tense. The second is the one that matters more — it is the only arm that
  tells a user to stop, and it is the arm no user of the bundled data will ever see.
- **The baselines on the bundled fasts are real but thin.** 24–30 prior days is above the floor, so
  the page draws rather than withholds on every fast that has history at all — which means the
  withhold branch is fixture-only here too.

## 10. The cool-down session's Receptive Index

The `Cool-Down & Baseline Entry` receptive inactivity runs a session and scores it with one composite of
three shares, 0–100. **The composite is this app's calibration, not a published formula** — the protocol
describes what to observe and gives no arithmetic for combining it, which is the same distinction
`docs/PATENTS.md` records for every other model here. Implemented in `Core/Math/CoolDownMath.swift`.

```
index = 100 · (0.4 · depth + 0.3 · speed + 0.3 · parasympathetic)
```

### The live half: a heart-rate decay

The session's own trace, in beats per minute, about one value a second:

- **opening rate** — the mean of the **first minute**. A single high first reading would make every drop
  look larger, so the start is a window rather than a sample.
- **settled low** — the mean of the **last minute**, not the single lowest reading: one beat of sensor
  noise at the end would otherwise set a low nothing else agrees with, and the index would reward an
  artefact.
- **drop** — the difference, floored at zero. **depth** is `drop / 15`, saturated at 1. Fifteen beats is
  a large but ordinary parasympathetic response; making it the ceiling is what keeps a long session from
  outscoring a short one merely by lasting.
- **settled instant** — the first second at which the trace is within **2 bpm** of the settled low *and
  stays there*, found by walking the trace backwards so a dip that recovers does not count as arriving.
  **speed** is 1 when that instant is in the first two-fifths of the session, falling linearly to 0 at
  the end.
- A trace shorter than **300 s** yields no decay, because a start, a low and a hold is what the rule
  needs and five minutes is the shortest that supplies all three. A trace that never falls is not an
  error: the drop is zero and the depth share is zero.

### The second half: last night's lnRMSSD against its baseline

RMSSD is bounded below by zero and right-skewed, so a day-to-day comparison uses its natural log, which
is roughly normal and not dragged by one high night. `lnRMSSD(milliseconds)` answers the log, and `nil`
for an absent or non-positive reading — no substitute.

The baseline is the mean and spread of the stored nightly values over the most recent stored nights
(`CoolDownMath.baselineNights = 14`), with the recovery model's own floor: **fewer than three nights is
no baseline**, because two nights have a mean and calling it a baseline is the judgement rather than the
arithmetic. The spread is floored at **2% of the mean**, for `BaselineStatisticsMath`'s reason — a window
whose nights agree would otherwise make every later night an enormous z.

The share maps a z score of −2…+2 onto 0…1 and clamps there. **The night's HRV is not measured by the
session**: it is read from the stored `recoveries` row, because the live link cannot support an RMSSD
estimate (see `docs/GOTCHAS.md`, *"A live LF/HF split has no producer"*).

### The absence rule

`index` returns `nil` unless both halves exist, and the session draws `—` with the sentence saying which
half is missing. An index built from the decay alone would be a different metric wearing the same name.

## 11. Blood Pressure Insights: this app's cuff-calibrated estimate

The Health tab's Blood Pressure Insights card prints a systolic/diastolic pair marked `(EST.)`. **It is
this app's own model, not the strap maker's number and not a cuff reading.** Implemented in
`Core/Math/BloodPressureMath.swift`, paired with `recoveries` by `BloodPressureEstimateUseCase`, and
drawn by `BloodPressureViewModel` / `HealthTabView`.

### What the market's MG feature is, and what this app cannot read

The 5.0 MG's Blood Pressure Insights is a **server-side estimate**: overnight heart rate, HRV, PPG
pulse-wave patterns and demographics, anchored by three cuff readings at setup and refreshed about
monthly, computed in the vendor's cloud (its published validation reports MAE 5.03 / 3.64 mmHg). None
of that travels on this link. The decoded BLE records carry no blood-pressure value, the 5.0's flash
banks only layouts 18 and 26 — not the R20 optical record — and the vendor does not write its estimate
to Apple Health. Copying its number into this app would be a fabricated medical reading; computing a
population formula from resting rate alone would be a different fabrication.

### The calibration

The measured input is the owner's own cuff. Each reading is stored in `blood_pressure_readings`
(local-only, `v44`) with its exact instant; its **morning** is `startOfDay(measuredAt)`, and it pairs
with the `recoveries` row for that morning — the night that ended that day, never the day before or
after. A row pairs only when `hasMeasurement` and `restingHeartRate > 0`, so a placeholder row and an
imported day (the export carries no R-R series) contribute nothing.

One reading per morning is used: when several exist, the **later** one is the point. Three distinct
paired mornings are the floor; three readings in one sitting are one morning. The pairing is
recomputed on every read and stored nowhere, so a reading entered before its morning's recovery row
exists starts counting as soon as the row lands.

For each of SBP and DBP independently, with `n` paired mornings:

```
x̄ = mean(restingHeartRate)
ȳ = mean(cuff BP)
Sxx = Σ (x_i − x̄)²
Sxy = Σ (x_i − x̄)(y_i − ȳ)
λ = 4 · Sxx / (n − 1)
β = Sxy / (Sxx + λ)
BP̂ = ȳ + β · (RHR_today − x̄)
```

**The ridge prior is four pseudo-observations at the mean**, which keeps `1/(1 + 4/(n−1))` of the
unshrunk slope: a third at three pairs, 0.6 at seven, and nearly all of it as evidence accumulates.
Three points cannot support a free line, and the prior is what stops one noisy morning producing a
slope no physiology would recognise. It also refuses when `Sxx == 0`, because identical calibration
rates leave the slope undefined — drawing the mean every day would be a constant wearing a model's
name.

### The error bar

```
r_i = y_i − (ȳ + β(x_i − x̄))
SD = sqrt(Σ r_i² / (n − 2))
error = ceil(max(1.96 · SD, 10 / 6 mmHg))
```

The floor is `10 / 6`: the uncalibrated cuffless literature's mean absolute error (Zhang et al.,
*Physiological Measurement*, 2021). **It is an expected error band, not a 95% confidence interval.** A three-pair fit has one residual degree of freedom, and
`1.96 × SD` does not model the uncertainty in the slope or the mean; the floor exists because the
computed band cannot be trusted at that size, and `ceil` keeps the displayed figure from being
narrower than the computed one. The band is literature-anchored, not a validation of this model.

### The gates

- A stored reading and the displayed estimate must each satisfy `70 ≤ SBP ≤ 200`,
  `40 ≤ DBP ≤ 130`, and `SBP > DBP`. A value outside the band is refused, never clamped.
- The estimate is for **today's** `recoveries` row only. The card is titled `TODAY'S ESTIMATE`; using
  yesterday's resting rate would put a yesterday morning behind today's label. No measured row for
  today means `—` and a sentence saying which absence it is.
- A calibration whose newest paired morning is **more than 30 days** old is stale. It is still drawn,
  marked, with a prompt for a fresh morning reading — WHOOP's own refresh cadence, and the owner's
  physiology can move in a month.

### What this is not

It is not a measurement, not a diagnosis, and not the vendor's number. The inputs are an integer
overnight average and an owner-entered cuff value, both with their own measurement error; there is no
PPG waveform, no pulse-transit time, no posture context and no medication state. The card says `(EST.)`
and "This app's estimate, not a cuff reading", and never prints a band word (`normal`, `elevated`, …).
`docs/PATENTS.md` §6.3 records what the vendor's filings disclose and why none of it is implemented
here.

## 12. The Heart Screener: Apple's ECG, and the strap's beat-interval check

The Health tab's Heart Screener card has **two sources, and they make different claims**. An ECG is a
recorded waveform with a classification; a beat-interval check is a description of the intervals
between beats. The card never merges them: the ECG is preferred, the check is the fallback, and each
is labelled as itself. Implemented in `RhythmCheckMath`, `AnalyzeRhythmUseCase` and
`HeartScreenerViewModel`.

### Apple's ECG is read, never recomputed

`HealthKitElectrocardiogramRepository` reads the newest `HKElectrocardiogram` through
`HealthStoreClient.latestElectrocardiogram()` and hands its **own** classification to the card:
`sinusRhythm`, `atrialFibrillation`, the four inconclusive arms, `unrecognized` or `notSet`. The app
does not request the voltage samples, does not classify the waveform, and keeps no ECG table — the
record lives in HealthKit and is read on open. The ECG read scope is part of the app's HealthKit
consent because a reader exists; HealthKit never discloses whether the scope was granted, so an
absent ECG and a denied permission both arrive as `nil`.

The ECG's clearance, its sensitivity and specificity, and its limits are Apple's and the recording
device's, not this app's. The card names the source and, on an AFib result, says it is a
classification rather than a diagnosis.

### The beat-interval check

When no ECG exists, `AnalyzeRhythmUseCase` reads the strap's own `biometric_samples`:

- **Window.** The **last 30 minutes** of the newest stored night within **7 days** (its
  `sleeps.startTime...endTime`), or the last 30 minutes ending now when there is no night — because a
  still, low-rate night is the right *kind* of strip for a rhythm check, but the whole night is around
  28,800 rows and the card loads on the Health tab and on every foreground for four interval
  statistics. Thirty minutes is roughly 1,800 beats, far past the 60-interval floor, and the card
  prints the strip's length beside the count so it never claims more than was read. `nil` when
  neither window has enough beats.
- **A narrow read.** The intervals come from `BiometricRepository.getRRRuns(from:to:)`, whose GRDB
  implementation selects the two interval columns and the timestamp alone (`RRSeriesRow`) instead of
  rebuilding every channel of every sample. The scalar column is the pre-`v8` fallback.
- **Runs, never stitched.** Each `BiometricSample.rrIntervalsMs` is one BLE notification, and the gap
  between notifications is not a beat; `HeartRateVariabilityMath` carries the argument and this model
  pools the same way.
- **Gates.** At least **60 cleaned intervals** and at least `minimumRMSSDDifferences` (20) successive
  differences. Below either, the check is `nil` — an absence, never a zeroed summary.
- **Figures.**
  - `meanHeartRate = 60000 / mean(cleaned RR)`;
  - `rmssdMs` from `HeartRateVariabilityMath.calculateRMSSD(fromRuns:)`;
  - `pnn50Percentage`, pooled **within** cleaned runs (not across seams);
  - `irregularPercentage = 1 − cleaned / bounded`, where bounded is the physiological range
    `300…2000 ms` — a regularity descriptor, not an ectopic-beat classifier;
  - `longestIntervalMs` / `shortestIntervalMs` after cleaning;
  - `pauseCount`, intervals longer than **2,000 ms**, counted from the raw runs because the
    physiological bound removes them from the rest.

### What it is not, and why there is no strap ECG

**The check cannot name a rhythm or an arrhythmia.** It has no waveform, no classifier and no
validated threshold for AFib; a figure from it is a wellness description, and the card says so.

The strap's own ECG is not implemented. The community reference's `PROTOCOL_ECG.md` documents the
5.0/MG commands (123–127, 139), live and historical raw/filtered records (packet 43/47, layouts
16/17) and their offsets — and states that the workflow and physical waveform calibration are
**unverified on hardware**, the sample rate and voltage scale are **unresolved**, and the classifier
bytes at offsets 21–31 have **no established diagnostic interpretation**. Nothing else in this
repository's references documents an ECG at all. A verdict computed from those bytes would be this
app's invention, which is the line `docs/TODO.md` holds.
