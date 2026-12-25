# Beat detection

Status: **implemented**: detection, saving, and showing the beats of one
audio layer as markers on the timeline, with an optional click on each
beat during playback. It is unit tested, the tick's tone included, and
the view options popover (with no beats to pick) and the Settings
window's Beat tick section have UI snapshots; the picker, markers and
ticks have not been exercised on screen.
What is not built is listed under [Not implemented yet](#not-implemented-yet).

Only music is analyzed: an asset is analyzed for beats once a clip of it
sits on a **Music layer** (of any timeline). Audio files are placed on Sound
layers unless dropped on a Music one, and a video's sound only gets there
once it is detached and dragged from the Sound area into the Music area, so
dialogue and effects are never analyzed. The beats are shown
on the timeline for one audio layer at a time, chosen in the timeline's view
options.

## What is detected

`BeatDetector.detect(url:)` reads the file's first audio track and finds
its beats, following the tempo where it ramps or changes:

1. The audio is decoded in a stream to mono floats at 44,100 Hz and halved
   to 22,050 by a `Decimator`, so a long file is never held in memory. The
   asset reader isn't asked for 22,050 itself: from a video's 48 kHz sound
   it gives more samples than the sound lasts, stamped as if it didn't, and
   beats ran 60 to 180 ms late by the end of a 24-minute one. `TimedSamples` places each buffer at its
   presentation time rather than joining them end to end: a gap is filled
   with silence, audio overlapping what came before is dropped, and a
   difference of up to two samples counts as rounding. A jump further
   ahead than the asset is long (at least a minute) is damage.
2. `OnsetAnalyzer` takes a short Fourier transform (1024 samples, hop of
   256) and measures, frame by frame, how much louder each frequency has
   become (spectral flux, log compressed). DC and Nyquist, which the real
   FFT packs together into its first slot, are left out. The result is an
   onset curve: about 86 values per second saying how much new sound
   starts there.

   From the same transform it makes a second curve, `transients`, that
   hears hits rather than any new sound (after Böck and Widmer's
   SuperFlux). The spectrum is summed into bands, 12 to an octave from
   40 Hz to 10 kHz (below about 360 Hz each band is one bin), log
   compressed, and each band's growth is measured against the loudest of
   it and its two neighbours 512 samples (two hops) before, so energy
   that only slid to the next band, as vibrato and glides do, isn't new.
   Each band's growth counts by the octaves it spans, so every octave has
   the same say: summed over bins, or over bands alone, a hat's dozens of
   high bands outweigh a kick's handful of low ones. `body` is the same
   for the bands below 400 Hz only, where a kick and a snare's body sound
   and a hi-hat doesn't.
   Steps 3 to 7 run on each curve (`BeatTracker.track(flux:transients:body:)`):
   on the flux to decide whether there is a pulse at all, since the
   thresholds of step 7 were set on it from real recordings; on the
   transient curve to place the beats, which then follow the kick and
   snare rather than whatever is loudest across the spectrum. Where the
   two tempos are more than an octave apart (by 5%), the transient chain
   has found something else and the flux's beats are kept, which is
   logged.
3. `BeatTracker` measures the tempo locally: for each 8-second stretch,
   one second apart, it scores every period from 60 to 200 BPM by the
   curve's autocorrelation, weighted toward 120 BPM (which settles tempo
   versus double or half tempo). The curve is blurred slightly for this
   step only, so a period that falls between two whole frames isn't
   undercounted.
4. A Viterbi pass picks one tempo per stretch. Changing tempo between
   neighbouring stretches costs 40 per squared octave, capped at 2.5 (a
   stretch's best score is 1). A ramp's small steps are cheap to follow,
   while a sudden change, or a flip to double or half tempo, is taken only
   once a few seconds of music are better explained by it.
5. The period is interpolated between the stretches' centers. Across a
   jump of more than about 7% it isn't interpolated: for a second and a
   half either side of the jump, the next step may use either tempo, so
   the onsets decide where the change falls.
6. Beats are picked with dynamic programming (after Ellis, "Beat Tracking
   by Dynamic Programming"): each beat should land on a strong onset and
   about one local period after the previous one. Weak beats at the very
   start and end are trimmed. Each beat's time is the onset curve's peak
   found between its frames (the parabola through the frame and its
   neighbors), moved later by that curve's lead: 180 samples (8.2 ms)
   for the flux (`OnsetAnalyzer.detectionLead`), 96 (4.4 ms) for the
   transient curve (`transientLead`), since a curve peaks as a hit enters
   the window, before the hit: reported at frame centers, beats came a
   median 9 ms early. Each lead is that of a full-scale (0 dBFS) burst.
   How well it holds is under [Where beats land](#where-beats-land).

   A chain of at least 32 beats (eight bars) at 90 to 180 BPM whose
   every other beat has, median against median, at most 0.2 of the
   others' strength in `body` is a slow tempo taken at its double, the
   weak beats on hats alone, and keeps only the strong ones
   (`BeatTracker.undoubled`), down to 45 BPM, below the 60 the tracker
   looks for. Doubling a slow song puts every other cut on an offbeat,
   which shows, where halving a fast one only cuts on every other beat.
   A beat of kick on one and three and snare on two and four has body on
   every beat, so it isn't halved, even with 40% of its snares missing;
   nor is a slow kit with bass on every eighth, which has body on every
   beat of its double. A kit whose only low hit is a snare on 2 and 4,
   or a kick and snare on 3, is halved, its beats on that hit.
7. The chain lays a regular string of beats over any sound, so it is then
   checked for a real pulse (`BeatTracker.Confidence`), and rejected
   unless all of these hold:
   - **Periodicity contrast** of at least 0.25: for each stretch, how much
     more the onset curve correlates with itself one, two or four periods
     on (the best of the three; a bar repeats more exactly than a beat)
     than at a typical lag in the tempo range, the median over stretches
     that aren't silent. Speech and noise correlate about as much at any
     lag and score near 0; a pulse that repeats exactly scores about 1.
   - **Agreement** of at least 2, unless the periodicity contrast is 0.5
     or more: the onset strength at the beats over that at the same beats
     moved a quarter, half and three quarters of the way to the next.
     Noise, where the chain only finds local bumps, comes to about 1.5;
     so do steady sixteenth-note hi-hats, which is why a clearly periodic
     curve is let off.
   - **Support across intervals**: at least a quarter of the gaps between
     beats, and at least 4, have an onset of the curve's RMS or more
     within two frames of both ends.

   The thresholds come from whole files, as the app analyzes them (full
   mixes and the instrument, drum and vocal stems of several songs, a
   crowd track, a dither-only stem, a spoken recording, a feature film's
   dialogue), and from synthetic material (click tracks, drum patterns
   loud and quiet, white and wandering noise, speech-like syllables,
   isolated and random clicks). Speech, crowd, noise and dither scored a
   periodicity contrast of at most 0.15 and vocal stems up to 0.26, while
   every song and rhythmic stem scored at least 0.32, the lowest being a
   pop song whose busy vocal sits over a light rhythm section. So a vocal
   stem on its own may get beats; dialogue doesn't.
8. The tempo reported is that of the beats kept: 60 over the median gap
   between consecutive beats (the mean of the middle two for an even
   count). It matches the markers even where the chain took the period
   from the other side of a jump, ignores a few missed or doubled beats,
   and for a tempo that changes is the one held for the most beats.

Audio shorter than 4 seconds, with no usable onsets, or without a steady
pulse (noise, speech, a few isolated hits) gives an **empty result**. That is saved like any other result, so the file is not analyzed
again every time the project opens. An unreadable file is a failure and is
shown in the browser; it can be retried by reopening the project. So is
one whose decoded audio is damaged (a buffer that isn't the mono float
PCM asked for, has the wrong number of bytes for its samples, or can't
be copied) or whose read stops before the end: those are never saved as
an empty result. Cancelling (when the asset leaves the project or the
project closes) is checked before reading starts, before every buffer
(so also at the end of the audio), while a gap is filled, through the
tempo and beat passes, and before the result is returned; it always ends
in `CancellationError`, with the reader cancelled.

## Where beats land

`BeatPlacementTests` measures placement on synthetic music whose every
hit start is known to the sample (`BeatSignals`); `BEAT_REPORT=1 swift
test --filter BeatPlacementReport` prints the full tables. A cut snapped
to a beat takes the frame the beat falls in, or the next for one in its
last fifth (see [timeline.md](timeline.md#snapping)), so what matters is that a beat is
never more than a few milliseconds late.

- **The leads** (`OnsetAnalyzer.detectionLead` and `transientLead`, and
  `BeatFitting.onsetLead` for the beat match panel's finer curve) are
  measured again from the analyzer by the tests, on full-scale bursts at
  every phase against the hop, within 25 samples, so a change to the
  window, hop or a curve that leaves one stale fails.
- **Clicks** at 60 to 180 BPM land within 2 ms (median), 4 ms (5–95%).
- **Level** moves the lead: both curves are log compressed, so a loud
  hit's rise counts as a ratio of levels and a quiet one's as a
  difference, which peaks later. Hits at -40 dBFS land about 4 ms later
  than at 0 dBFS (the beat match curve, 6.6 ms). That is a sixth of a
  frame, and is left alone.
- **Slow attacks** never pull a beat late. A linear swell is found near
  its start (its first, relatively fastest growth counts most), an
  exponential one near the point its energy reaches half its peak.
- **Drums** (four on the floor, syncopated, backbeat, swung, drifting
  ±3%, two silent bars, which the tracker carries the beat through, and
  offbeat hats 6 dB louder than the kick), **bass** (40 to 80 Hz notes,
  808s) and drums 12 dB under a pad and a voice, limited or not, give
  F ≥ 0.95 at 20 ms and continuity (CMLt, after mir_eval) of at least
  0.9, the drum beats landing 2 to 6 ms after the hit's start (a kick's
  attack is 5 ms). Scored at the level they come out at: above 140 BPM a
  kit may be taken at half tempo, its beats on the kick or snare; from 50 to
  90 BPM none is taken at double. Kits with no kick, or one hit a bar,
  keep their phase on the hits, at full or half tempo. A sustained sub
  under a kit moves its beats under 2 ms.
- **Alone, pads, white noise and a singing voice get no beats**: notes at
  irregular times or one held note, with a singer's vibrato at 4 to 7 Hz
  (its rate wandering, its depth changing from note to note, setting in
  after each note starts).
- **AAC** songs get the same beats as their PCM: the priming samples
  are dropped on reading.

Known to go wrong, or not settled:

- **Vibrato that is a perfectly regular sine** is a pulse to the flux,
  periodicity 0.9 or more on a held note, so a voice with machine-steady
  vibrato on its own gets beats. A singer's is far less regular (the
  vocal stems the thresholds were set on scored at most 0.26). A voice
  whose notes change on the beat is a rhythm, and gets beats too.
  Flagging a "weak pulse" by how far periodicity clears its threshold
  wouldn't catch it: machine vibrato clears it by 0.6 or more. It passes
  every statistic tried, grid agreement included.
- **Two gates against vibrato** were tried and not used: how far a
  curve's peaks stand above its median (limited mixes with quiet drums
  score as low as voices, on either curve), and the width of its peaks
  at half height (on the transient curve a limited quiet-drum mix's are
  26 ms wide, 6 Hz vibrato's 28 and 8 Hz's 20; on the flux, 51 against
  42 to 94).
- **A one drop at 150 BPM** (hats at 300 a minute, one hit a bar at
  37.5) is found at about 100, neither. Hats every 200 ms support every
  multiple of it: over the whole song the transient curve scores 100 BPM
  1, 75 BPM 0.95 and 150 BPM 0.89 (the flux 1, 0.98, 0.91). Only the
  bar, 1.6 s, says the beat is 400 or 800 ms, since 600 doesn't divide
  it. Hearing the tempo on both curves (tried: each stretch's period
  scores summed over the two) didn't fix it, and took a kit with loud
  offbeat hats at 120 BPM to half tempo. Planned instead, once annotated
  music says how wide to make it: a **bar-divisibility tie-breaker**
  that fires only when other tempos score within a margin of the best,
  and then takes the best of them whose period divides the curve's
  strongest repetition at two to four times the best's lag; outside a
  near-tie the pull toward 120 BPM rules as now. On the one drop a
  margin of 5% would pick 75 BPM on the flux and miss on the transient
  curve; one of 6% would pick it on both.
- **The lead differs by hit**: on the transient curve a kick lands
  2.1 ms after a burst would, a snare 2.5, an 808 3.4, within the 4 ms
  that would call for defining it on the kick instead.
- **Kits slower than 45 BPM** can only be taken at double.
- The beat match panel's curve is still the flux; only detection uses
  the transient curve.

Behaviour, not issues:

- **Hits at random times** with gaps drawn evenly from a range (0.3 to
  1.5 s) can pass the pulse check, rumble included: such gaps bunch
  about a mean, as a slow, sloppy player's do, and the tracker follows
  them. Hits at Poisson times, with no period, never did (twelve tries
  of kicks and snares, at 10 s and a minute). Under a kit, 6 dB down,
  rumble moves its beats under a millisecond (F 0.97). Capping the
  lowest bands' weight against it gave the hats the beat back at 120
  BPM and didn't help.
- **Grid agreement** (`BeatTracker.gridAgreement`, the share of the
  transient curve's peaks within 20 ms of a beat or half beat) can't
  tell a pulse from none: the chain was fitted to the curve, so random
  hits that pass score 0.63 to 0.75, as correct kits at half tempo or
  swung do (0.62 to 0.76; `gridAgreementPopulations` in the report). It
  is logged, not shown: the one tempo found at 3:2, the one drop, scored
  0.33, so it may yet mark a wrong tempo, which annotated songs will
  say.

## Scoring against annotated music

The synthetic stage is done; what is left is calibration, which needs
annotated songs. `BEAT_CORPUS=<folder> swift test --filter BeatCorpus`
runs detection on every audio file in the folder that has a sidecar of
the same name ending `.beats` or `.txt` (one annotated beat a line, its
time in seconds first, as the Ballroom and SMC sets give them), and on
the song of every `.jams` file in it. `BEAT_CORPUS=library` runs it on
the person's [beat library](beat-library.md): each song where it was when
its beats were saved, refused if its file has changed, and scored only
over the sections confirmed. A song marked No Beat has `none` for its
annotated tempo: the pulse check should turn it away. Another program's
JAMS file needs audio of the same name beside it. It prints a tab-separated line a song, also written to `BEAT_CORPUS_OUT`
when that is set: the annotated and detected tempo and the level
between them (1, 1/2, 2, 3/2, 2/3…), the curve the beats were placed
on, the pulse check's periodicity, agreement and supported share on the
flux and whether it passed (measured even when it didn't), F at 70 ms
and CMLt as mir_eval scores them (from 5 s in), the
median offset from the annotations, every tempo within 15% of the
best's whole-song score with its score, the bar (the transient curve's
strongest repetition at two to four times the best tempo's period),
whether the annotated beat's period divides it, the best candidate
whose period does, grid agreement, and the median offset from the beats
put down by ear alone, with how many there were. That last is the one to
judge the beat lead by (F116): a beat the panel filled or snapped was
placed by analysis much like detection's, so it agrees with detection
whether or not both are late. These come from
`BeatDetector.detect(url:progress:diagnostics:)`, which the app calls
without diagnostics. One run answers the three open questions: where
the pulse check's 0.25 threshold sits among real songs, how often the
tie-breaker would fire, at what margin, and whether it would be right,
and whether grid agreement falls below about 0.5 for songs found at 3:2
or 2:3 and not for correct ones.

Read first, before changing anything:

1. **Where the annotated period sits among the candidates.** The one
   drop's 1, 0.95 and 0.89 spread is mostly the pull toward 120 BPM, not
   equal evidence, so a margin wide enough to catch it (about 12%) may
   fire on many songs. Count how often the annotated period isn't the
   top candidate and how far down it sits. If, where it isn't, it sits
   within a margin that the runner-up never comes within where it is,
   the tie-breaker gets that margin. If the two overlap, bar
   divisibility goes into the score itself and the pull toward 120 BPM
   is fitted again with it: a bigger change, but one the songs justify.
2. **The pulse scores of songs the check rejects**, beside those it
   passes: the new threshold goes between the two, not just above the
   worst of one (0.25 now sits 0.01 under the vocal stems' worst).

Grid agreement and bar divisibility are logged, not acted on.

### Beside Music Understanding

Apple's [Music Understanding](https://developer.apple.com/documentation/MusicUnderstanding)
framework (macOS 27) finds a song's beats, the start of each bar and one
tempo for the whole song. The app doesn't use it. The corpus run asks it
for each song's rhythm too (`MusicUnderstandingRhythm`, in the tests), to
say whether it should: on macOS 26 those columns are empty and `mu_error`
says so.

Its columns come last in the table, scored as detection's are:

- `mu_bpm` and `mu_level`, from the median gap of its beats, as
  detection's tempo is; `mu_song_bpm` is the one it reports.
- `mu_f70`, `mu_cmlt`, `mu_median_offset_ms` and `mu_ear_offset_ms`,
  beside `f70`, `cmlt`, `median_offset_ms` and `ear_offset_ms`.
- `mu_seconds`, how long it took, beside detection's `seconds`. The first
  song's may include the framework's getting ready.
- `mu_downbeat_f70`, its bars against the annotated downbeats, at 70 ms;
  empty for an annotation that doesn't number its beats. Detection has no
  downbeats to compare. `mu_bars_on_beats` is the share of its bars that
  fall on any annotated beat: high with a low `mu_downbeat_f70`, it hears
  the beat but counts the measure from the wrong one, or in the wrong
  number. `measure_set` is whether the person set the beats per measure
  in every section matched; where it says `no`, the 4 is the default and
  the downbeats may never have been checked.
- `mu_error`, why it gave nothing for a song. Detection's columns are
  still filled in.

After the table, and not in `BEAT_CORPUS_OUT`, a line for each of the two
sums up the songs both were run on: mean F and CMLt, songs at the
annotated tempo, songs marked No Beat left without beats, the median
offsets, and the time taken.

The beat library favours detection's kind of answer: beats the panel
filled or snapped were placed by the app's own onset curve. So a few
milliseconds' difference in `median_offset_ms` says little, and
`ear_offset_ms` is the one to compare; F and the tempo level, at 70 ms,
are hardly affected.

`MUSIC_UNDERSTANDING=1 swift test --filter BeatCorpus` tries the
framework on a made-up kit and prints the row, to see that it answers
before a corpus run. Run on CI's macOS 27 (2026-12-25), it did: at 120
BPM both found every beat (F and CMLt 1), a median 0.3 ms before the hit
for the framework and 2.3 ms after for detection. Its bars all fell on
beats but none on the kit's downbeats, which that kit hardly marks: beats
1 and 3 have the same hits, and only a kick after beat 2 tells them apart.
One easy kit says nothing about real songs, which the comparison hasn't
been run on yet.

## Beats are stored per asset, in the asset's time

A `BeatTrack` holds beat times (in samples at 22,050 Hz, from the
presentation time of the first buffer that held any samples) and the tempo. It belongs to the asset, not
to a clip or layer, so moving or trimming a clip, or using the same file
twice, needs no re-detection.

Beats are found in the asset's current file, so for a replaced asset they
are in that file's time, while trims stay in the original's time.
`AssetAnalysis` remembers which file (path and accepted file stamp) each
result came from. When the asset points at another file, including through
undo, or its accepted file changes, or it loses its sound, the beats are
dropped at once and found again from the new file. Beats read from the
package are taken to belong to the file the asset has when the project
opens.

Where beats fall on the timeline is **derived**, never stored:
`EditingProject.beatMarkers(in:tracks:)` takes each clip on a layer, maps its
trim range into file time with the asset's alignment offset, keeps the beats
inside it, and moves them to where the clip sits. The timeline view keeps
the result and works it out again only when the chosen layer, its beats or
its assets' offsets change, not on every playback tick or scroll.

## Choosing which layer's beats to show

More than one layer can have audio with beats, but showing all of them would
be unreadable. The view options popover (the sliders button on the timeline)
has a **Beat Markers** picker listing the Music layers whose clips have
beats, plus None.

The choice is a layer ID for each timeline, kept between launches in the
app's defaults (`BeatMarkerChoices`, under `Preferences.beatMarkerLayers`),
so markers turned on are still on when the app opens again. The choices are
the layers for which `EditingProject.layerHasBeats(_:tracks:)` holds,
checked every time (`beatLayers(in:tracks:)` gives the same list). It
holds when the layer would get at least one marker: it looks clips up the
same way `beatMarkers` does (the asset, its audio, the replacement offset,
the half-open trim range) and asks the track whether any beat lies in the
range with a binary search, without building the markers. So when a layer
is deleted, its clips lose their beats, or its trims leave out every beat,
it **drops out of the picker and its markers disappear**, with no cleanup
step. The choice is view state and is not saved with the project.

Markers are drawn as orange ticks in the ruler with faint lines down through
the layers, under the playhead and ignoring the mouse. Detected beats are
drawn dimmer and dashed, since nobody has confirmed them; once the song is
beat matched its confirmed beats replace them (see
[beat-matching.md](beat-matching.md#on-the-timeline)). When zoomed out so
far that detected beats would be closer than 10 points, only every 2nd,
4th, 8th… beat is drawn, counted from the track's first beat (see
[timeline.md](timeline.md)).

With snapping on (N), clip edges, the blade and the playhead snap to the
shown layer's beats (see [timeline.md](timeline.md#snapping)).

## Hearing the beats

Below the picker, **Tick on beats** plays a short tone on each marker of
the chosen layer while the timeline plays, so the markers can be checked
by ear. It can't be changed there while the picker is at None, when
there is nothing to tick.
When on, a **Pitch** slider (200–2000 Hz, 1000 by default) sets the tone
and a **Volume** slider (80% by default) its level; letting go of either
slider, or the speaker button beside them, plays one tone as a preview.
The settings are remembered across launches in user defaults, not saved
with the project, and are shared with the beat match panel
(`ClickToneControls`) and the Settings window's Timeline tab, under
**Beat tick**; all three places call the tone a tick. A beat marked as
a downbeat ticks an octave higher; detected beats have no measures, so
they all tick at the set pitch.

`BeatClickPlayer`, owned by `PlaybackModel` next to the shared `AVPlayer`,
does the playing. It does not fire tones from a time observer, which would
land wherever the main thread got to them. Instead it schedules them a
second ahead on an `AVAudioPlayerNode`, at host times converted from the
player item's timebase and moved earlier by the output device's latency
(AVPlayer delays its picture by the same amount). Every 0.25 s it adds the
next stretch. Play, pause, a seek, a rate change, a rebuilt player item or
new markers throw away everything scheduled and start again from now. The
tone is 50 ms of sine with a 2 ms fade in and a fast exponential decay, so
it sounds like a click with a pitch. Clicks play only during playback, not
while scrubbing, and are not part of the export.

## Saving

`Reference/<asset id>/beats.bin`, next to the change scores:

| Field | Type |
| --- | --- |
| magic `AMVB` | 4 bytes |
| version | UInt32 (2) |
| timescale | Int32 |
| beat count | UInt32 |
| tempo (from the median gap between beats) | Float32 bit pattern |
| beat times | Int64 each |

All integers are little endian. Version 1 files hold beats fitted to one
steady tempo; they are read as missing, so those beats are detected again
with the changing-tempo tracker. `AssetAnalysis` holds results in memory,
remembers which are unsaved, and `ProjectStore.save` writes only those.
Each saved beat file has a record in `provenance.json` (the file it was
found in, the analysis settings, an algorithm version, a digest of the beat
file), and beats are loaded only when it still applies, so a reopened
project never shows beats from an earlier file, and beats saved without a
record are found again rather than assumed current. Beats dropped because
the file changed are deleted at once when the project has a package, or at
the next save; if the file can't be deleted its record is marked
invalidated, and if that fails too the retirement stays pending and is
reported (see [scene-cuts.md](scene-cuts.md)). A
missing file means "not analyzed yet"; a damaged one is treated the same,
since beats can be recomputed. The file is recomputable, so a project
without it still opens.

## When it runs

`AssetAnalysis` queues one job per asset (reference data first, then scene
scores for video and reference pictures, then beats) on its serial
background queue. Beats are queued for assets whose `MediaClip.hasAudio` is
set (the importer fills it in from the file's audio tracks) and that have a
clip on a Music layer (`EditingProject.assetsOnMusicLayers`). Whether an
asset is on music is part of its analysis input, so moving its last music
clip away cancels beat detection under way; beats already found are kept,
for when it comes back. The browser
row names the stage running (reading the original, finding scenes, saving
pictures, finding beats) with that stage's progress, starting from zero for
each. Finding beats gives reading the audio the first 80% (by the buffers'
timestamps, clamped and never going back) and tracking the rest (it took
about a fifth of the time on a three-minute song); it reaches 100% only
with a result, never for a failed or cancelled run. Once done the row
shows the tempo: the median, or the range the beats
keep up for a few beats ("92–140 BPM") when it varies by more than 4%.

## Not implemented yet

- **Tempo changes faster than a few seconds.** The tempo is measured over
  8-second stretches, so rubato or a change that lasts only a bar or two
  is smoothed over. Only click tracks have been tested; tune the constants
  in `BeatTracker` against real music.
- **Editing detected markers** on the timeline. Beats are nudged, added
  and removed in the beat match panel instead, and its confirmed beats
  replace the detected ones (see [beat-matching.md](beat-matching.md)).
- **Re-detect** from the browser, or a choice of tempo range.
- Markers for audio inside **nested timelines**; only clips placed directly
  on a layer are considered.
- Analyzing audio other than the file's first audio track.
