# Plan: one-button main screen, compose screen with dials, AI holiday screening

Status: plan only, nothing built. Revised 2026-11-21 after Jason's review. Art is coming from ChatGPT; build with placeholders and do not polish layout yet.

## Rules for the implementer

- Upload to App Store Connect / TestFlight only when Jason requests it. Otherwise stop at a compiled local build.
- Never delete, overwrite or recreate `history.json`, the block list, or iCloud key-value data. New stored fields are optional Codable fields (pattern: `MixRequest.init(from:)`).
- Every user-facing error ends with a short code, e.g. `(E405)`. Next free: E412.
- Before adding a screen, tool, setting or code path, check whether one already does the job. If so, ask Jason; never add a second way.
- Code comments: 10 words max per block.
- `project.yml` is the source of truth; run `xcodegen generate` after adding files.
- Bash: one command per call, no pipes or `&&`.

## Decided by Jason

1. The mixtape list stays on the main screen under the RECORD key.
2. From Siri, behave exactly as today: listen straight away, build without a tap.
3. Exact Matches `0` means none of the named artists' own songs, only songs like theirs.
4. No gear on the Settings knob (no art exists for it).
5. No keyboard key: tapping the text field types, like any text field.
6. The compose screen's header may go if space is tight.

## Debug tools (decided)

- Delete Test Lab: `TestLabView`, `LabRunView`, `LabCaseEditor`, `TestLabStore`, `LabModels`, `StylePlanner`, the Settings link, and ContentView's `onTest` sheet. Leave the saved `test-lab-v1.json` file on disk untouched.
- Keep Quick Check as the only debug tool. Its default requests become Test Lab's requests (the 8 broad cases in `LabCase.fixtures` plus the 10 regression cases, de-duplicated), keeping today's six where not already covered, and the two holiday cases. Show each request's "listening goals" text under it when there is one.
- Delete `Ranker.order()` and `PlaylistOrder` (the unused AI ordering).

## Screens

### Main screen (`DeckScreen`)

- Header, one big RECORD key, then the mixtape list. Remove the text box, the BUILD & PLAY key and the status strip.
- **Swipe left on a mixtape** reveals Delete and Select.
  - Delete asks first: "Remove “<name>” from Mixtape? The playlist stays in Apple Music." Uses `MixHistory.shared.remove(_:)` (writes the iCloud tombstone).
  - Select enters multi-select with a Delete Selected key and the same confirmation.
  - Rows are custom-drawn, not a `List`: build the swipe with a drag gesture that commits to horizontal only after 12 pt of mostly sideways travel, so it never fights scrolling or the thumb wheel.

### Compose screen (replaces `DeckRecordingScreen`)

Opens when RECORD is tapped. Does not start listening by itself. Top to bottom:

- header (optional, see decision 6)
- VU meter where the cassette is today: face, rotating needle image, hub cap
- two dials: **Songs** and **Exact Matches**
- two sliders: **Indie ↔ Popular** and **My Library ↔ New**
- the request text field: typed, dictated, editable
- **Mic** key, which becomes **Stop** while listening
- bottom row: **Cancel** and **Build & Play**

Behaviour:

- Mic starts listening, Stop ends it. No pause timeout in this mode. Dictated text appends to the field and stays editable. (Closes two todo items.)
- Build & Play is enabled when the text is not empty. Tapping it while listening stops the mic first.
- Cancel discards the text and returns to the main screen. Dial positions are kept.
- Dials and sliders remember their positions across launches and sync through iCloud.
- A spoken count ("25 songs") beats the Songs dial for that tape.
- The "Quick question" sheet, the "You already have…" dialog, the E405 left-out message and the regenerate button keep working.

### Settings

Remove "Default songs", "From artists you name", "Artist reach" and "Personal familiarity"; the dials replace them.

## Controls

The four controls act in code after the request is understood; they are not sent to the AI, which keeps them exact and testable.

| Control | Values | Default | Effect |
|---|---|---|---|
| Songs | 10, 15, 20, 25, 30, 35, 40, 45, 50 | 30 | Tape length when the request states none. |
| Exact Matches | 0, 2, 4, 6, 8, 10, 12, 16, 30, All | 6 | Songs taken from exactly what was named. |
| Indie ↔ Popular | −1…+1 | 0 | Leans to deep cuts and smaller acts, or to hits. |
| My Library ↔ New | −1…+1 | 0 | Leans to songs you own, or songs you've never played. |

### Exact Matches (`Ranker`)

- `budget = min(total, value)`. `All` = only named artists and named songs supply the tape.
- Named songs go first and always make the tape, even past the budget.
- Then round-robin over named artists, one song each per round, until the budget is reached.
- After that, named artists' songs are not taken; other artists keep a cap of 2.
- Short tape: first raise the others' cap (existing `relax` loop), then allow named artists past the budget; log it.
- `0` with named artists: none of their own songs, only similar artists.
- No names in the request: no effect.
- Replaces `Ranker.seedShare` and `AppSettings.namedArtistSongs`.
- Keep `Ranker.group(_:)`: a named artist's duets count against that artist (fixed today; Alanis Morissette and Sara Bareilles had been counted as named).

### Indie ↔ Popular (simple version now)

Apple Music has no popularity number; use the order it gives:

- An artist's `topSongs` are most-popular first. Score slope per position becomes `0.25 × (1 + p)`: Popular 0.5 (hits win), centre 0.25 (today), Indie 0 (any top song equally likely). Below −0.5 also fetch album tracks for named artists so deep cuts exist.
- Similar artists come closest/biggest first. Toward Indie, add up to `1.5 × |p|` to those further down the list.
- Search word: p > 0.33 "hits", p < −0.33 "indie", otherwise "essentials". Replaces `AppSettings.ArtistReach`.
- Better version is in Up next.

### My Library ↔ New

Uses data `TasteProfile` already loads. Replaces `AppSettings.Familiarity`.

- f < 0: `score += 2.5 × |f|` for songs in the library, plus the existing play-count bonus.
- f > 0: `score −= 5 × f` for songs in the library, played or favorited.
- At ±1, filter strictly when at least `total` candidates remain; otherwise score and log that it could not be strict.

## Holiday music

Today `HolidayFilter` (in `GenreGate.swift`) drops seasonal songs by genre and title words unless the request asks for them. Keep it, and add an AI check for the songs it cannot tell from the name.

New `Services/HolidayScreen.swift`:

- After `Ranker.rank` picks the tape, send the picks plus the next 20 candidates (one call, so no second round trip) to the model. Skip entirely when `HolidayFilter.requested` is true.
- Drop every flagged song, refill from the unflagged reserve, and log `Left out N holiday songs (AI): artist – title, …`.
- Model order: Private Cloud Compute, then on-device. If both fail (the cloud model has refused harmless requests before), keep the word filter only and log `[WARN] Holiday check skipped`.
- Log the request and answer through `AILog` like the parser.

```swift
@Generable struct SeasonalFlags {
    @Guide(description: "Line numbers of holiday or seasonal songs. Empty if none.")
    var holiday: [Int]
}
```

Instructions:

> You screen songs for an everyday playlist. Mark every song that is holiday or seasonal music: Christmas, Hanukkah and other winter-holiday songs, New Year's songs, carols, songs about Santa, and tracks from holiday albums. Do not mark a song only because its title has a word like holiday, winter, snow, gift or bells when it is not seasonal music. Return only the line numbers you mark.

Prompt:

> Songs (line | artist | title | album | year):
> 0 | Tori Amos | Winter | Little Earthquakes | 1992
> 1 | …

Expected: line 0 not flagged ("Winter" is not a holiday song). Add both kinds to Quick Check's defaults: a request that pulls in a Christmas album track by an artist, and "Winter" by Tori Amos.

## Data model

New `Models/MixOptions.swift`:

```swift
struct MixOptions: Codable, Sendable, Equatable {
    var songCount = 30
    /// nil = All.
    var exactMatches: Int? = 6
    /// −1 indie … +1 popular.
    var popularity = 0.0
    /// −1 my library … +1 new.
    var freshness = 0.0
}
```

- Stored as one JSON value in `UserDefaults` under `mix.options.v1`; add the key to `CloudSync.settingKeys`.
- First-launch migration reads the old keys and leaves them in place: `mixtape.defaultSongCount` → nearest Songs value; `mixtape.namedArtistSongs` → nearest Exact Matches; `mixtape.artistReach` and `mixtape.familiarity` → −1 / 0 / +1.
- `PreparedMix.options`; `MixPipeline.prepare(text:options:autoPick:)` sets `request.songCount` only when the parsed count is 0.
- Pass options explicitly into `select`, `CandidateBuilder.gather` and `Ranker.rank`; remove their reads of the four old settings.
- `MixRecord.options: MixOptions? = nil`, so regenerate reuses the tape's own settings and old records still decode.
- One log line per build: `Options: 30 songs · 6 exact · popularity +0.0 · library/new +0.0`.

## Parallel build (agents)

Run these as parallel agents; each owns its files and must not edit another track's files. The lead integrates.

| Track | Owns | Depends on |
|---|---|---|
| A. Options and song choice | `Models/MixOptions.swift`, `Services/MixPipeline.swift`, `Ranker.swift`, `CandidateBuilder.swift`, `MixHistory.swift` (options field), `AppSettings.swift`, `CloudSync.swift` | — |
| B. Controls | new `Views/Controls/DeckDial.swift`, `DeckSlider.swift`, `Views/RecordingVUMeter.swift`, `Views/Skin.swift` (new parts) | — |
| C. Main screen | `Views/DeckScreen.swift` (strip, swipe-left delete/select) | — |
| D. Holiday AI screen | new `Services/HolidayScreen.swift` (a function taking candidates and returning flagged IDs) | — |
| E. Mic manual mode | `Services/SpeechListener.swift` (manual start/stop, no pause timeout; keep the hands-free mode) | — |

Then, by the lead in order:

1. Wire D into `MixPipeline.select` (A's file, after A finishes).
2. `Views/ComposeScreen.swift` from B and E; replace `DeckRecordingScreen`.
3. `Views/ContentView.swift`: present compose screen, move text/build/voice wiring; Siri path unchanged.
4. `Views/SettingsView.swift`: remove the four settings and the Test Lab link. Delete the Test Lab files and move its requests into Quick Check.
5. `Views/QuickCheckView.swift`: option controls at the top, options line in the report, holiday test cases.
6. Adversarial reviewer agent told to refute "this works": build, harness the Ranker budget cases (1, 3, 5 named artists; 0; All; short tape; named songs past budget), trace every busy-state path, check saved-data decoding both ways. Fix, then report what was only reasoned.

## Art (placeholders until ChatGPT's PNGs arrive)

`SkinImage(part:)` draws nothing when a PNG is missing, so each new part gets a drawn fallback. Dropping a PNG into `Skins.xcassets/deck/<name>.imageset` replaces it with no code change. Placeholder look: flat shapes in black enamel, cream `#DCCFAD`, orange `#E69130`, 1 pt cream outline, Courier New Bold labels.

| Part | Pixels (@3x) | Background | Notes |
|---|---|---|---|
| `vu_face` | 1086 × 540 | opaque | Face only; scale arc around the bottom-centre pivot, −48° to +48°. |
| `vu_needle` | 24 × 360 | transparent | Pointing up; pivot is the bottom-centre pixel. |
| `vu_cap` | 150 × 150 | transparent | Hub over the pivot. |
| `dial_knob` | 300 × 300 | transparent | Pointer mark at 12 o'clock; even lighting because it rotates; no numbers. |
| `dial_plate` | 420 × 420 | transparent | Backing plate; ticks and numbers are drawn in code. |
| `slider_track` | 1020 × 132 | transparent | 60 px end caps; middle stretches; no labels. |
| `slider_thumb` | 96 × 156 | transparent | 1980s hi-fi fader cap. |
| `key_mic`, `key_mic_pressed` | 540 × 216 | transparent | |
| `key_stop`, `key_stop_pressed` | 540 × 216 | transparent | |
| `key_cancel`, `key_cancel_pressed` | 540 × 216 | transparent | |
| `key_build`, `key_build_pressed` | exist | — | Reuse. |

Today `RecordingVUMeter` asks for `recording_vu_face`, which is not in the project, so only the needle and the hub circle draw. `vu_face` fixes that.

## Checks before calling it done

- Compiles for the iOS Simulator and as a device archive (no upload).
- Simulator screenshots of both screens on iPhone SE, iPhone 18 Pro, iPad 13″ and the Duo outer screen; nothing clipped; bottom keys stay visible.
- An old `history.json` still loads; a record written by the new build still decodes with the previous `MixRecord` shape.
- Typed, mic, Siri, Quick question, existing-tape dialog, regenerate and swipe-delete each end with the busy state cleared.
- Only Jason's phone can check: real dictation, real Apple Music results, how Indie ↔ Popular sounds, how often the holiday AI flags correctly.

## Up next (not in this build)

- **Popularity, properly:** ask the AI to rank candidates. Send about twice the songs needed, as `line | artist | title | year`, and ask for `artistPopularity` and `songPopularity` on a 1–5 scale for each line; sort by those against the slider. Needs a test of how consistent the scores are, and the cloud model's refusal rate.
- Brandi Carlile share: confirm on the phone that the duet fix gives each named artist their full share (Quick Check request 1).
