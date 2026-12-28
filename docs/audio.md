# Audio levels

Status: **implemented**: keyframed volume and pan on clips and on Sound
and Music layers, sound effects (EQ, Compressor, Limiter, Voice
Isolation, Vocal Removal) on clips and on those layers, a switch that
takes the vocals out of a Music layer, fades and crossfades under
transitions, all applied in playback and export, scrubbing by grains
and like tape, a meter of the whole mix with its short-term loudness,
exports mastered to a loudness target with true peaks held under −1 dBTP, a
choice of output devices, and takes recorded from inputs and other apps.
Writing and placing a take are tested; capturing from a device or an
app needs the system's permission prompts, so it isn't, and has not yet
been tried in the running app. The
loudness measurement is tested against BS.1770's reference levels and
gates. The level and pan math, saving,
nesting, the mix's gain above unity, pan, fades and each sound effect in
the mix, the fades at joined cuts, and the meter's measurements and
movement are unit tested (the mix by reading a composition through its
audio mix). The
controls and the meter have not yet been driven on screen. What is not built is listed
under [Not implemented yet](#not-implemented-yet).

Showing a layer's channels apart is described with the waveforms in
[timeline.md](timeline.md#waveforms).

Music layers are kept only in Main and shared by every timeline; see
[project-music.md](project-music.md).

Volume lives on **clips** and on **Sound and Music layers** as a fader
over everything on them ([effects.md](effects.md#volume)). A clip's volume
is a row at the bottom of the effects panel (and in the inspector), and
while **L** is on each clip block draws it as a line across itself.

## Volume

Every clip with sound has a **volume** (`TimelineClip.volume`), and every
Sound and Music layer a layer volume (`TimelineLayer.volume`) applied after
the clips' own. Video layers have none, only their clips do. Both are in
decibels relative to the media (`AudioLevel`):

- **0 dB** plays the media as it is. That is the default.
- Up to **+6 dB**, twice as loud in amplitude. Louder sound can clip; the
  meter shows when it does.
- Down to **−60 dB**, which mutes. At or below it the field reads **−∞**.

A clip's volume applies to its audio file, the linked sound of a video
clip, or the sound of a nested timeline (multiplied by the volumes of the
clips and layers inside it); its keyframes count in the clip's source time,
so they move with the clip. A layer's volume applies to everything on it.
Detaching a video clip's sound gives the new sound clip the same clip
volume, so it plays as before.

It is keyframed like any other control (see
[layer-transforms.md](layer-transforms.md#keyframes)): the stopwatch turns
animation on, editing the level at the playhead then sets a keyframe there,
and the diamonds step between keyframes or add and remove one. Keyframes
blend in **decibels**, so a fade sounds even instead of dropping away at
its end, and take the same eases and graph editor as other controls.

### In the timeline

**Shift-L** shows volume (L alone plays forward, as J, K and L shuttle): each clip's as a line across its block, mute at the
bottom and +6 dB at the top with a faint line at 0 dB, and a Sound or Music
layer's as a row under it. It acts on the selected clip's layer, or on every
layer with sound when nothing is selected; pressing it again hides it. A
layer's disclosure arrow shows or hides its row. Video layers have no volume
row, only the lines.

The row's label column holds the stopwatch, the level (click it to type
decibels; arithmetic works), a fader, and the keyframe buttons. Its lane
draws the level as a line across the clips, mute at the bottom and +6 dB at
the top with a faint line at 0 dB, and the keyframes as diamonds to click,
drag in time or delete. The inspector shows the row under **Sound** for
the selected clip without the stopwatch or keyframe buttons, since the
effects panel keyframes a clip's sound: a fixed level is set there
outright, and an animated one shows its level at the playhead read-only
with a keyframe badge pointing to the effects panel. Under **Layer
sound**, for a Sound or Music layer, the row keeps its keyframe buttons:
the effects panel shows clips, not layers, so the inspector is the only
place a layer's pan is keyframed. Right-click the row to reset it to 0
dB (not in the inspector while it is animated).

## Pan

Clips with sound and Sound and Music layers also have a **pan**
(`TimelineClip.pan`, `TimelineLayer.pan`), from **L 100** through **C** to
**R 100**, keyframed like volume and stored as −100…100 (`AudioPan`). It is
a balance: moving toward one side turns the other channel down and leaves
the near one as it is, so a centered pan plays the media unchanged rather
than 3 dB down. A layer's pan applies after its clips' own, so a clip
panned left on a layer panned right comes out quieter on both sides.

Pan is a row under volume in the effects panel and in the inspector's
**Sound** and **Layer sound** groups, with its own graph editor. The
timeline shows volume only.

Sound with more than two channels is mixed down to stereo as ITU-R
BS.775 says: left and right whole, center into both and each surround
into its side at −3 dB (0.707), and the LFE channel left out. Measured
on a 5.1 file (L R C LFE Ls Rs) through a WAV Mix
(`SoundOutputTests.surroundIsMixedDownByAStatedRule`); AVFoundation
does it, so the viewer hears the same.

A mono file's composition track reaches the audio tap as one channel,
which the mix then plays on both sides, and a tap can't add a channel. So
mono sound played through any pan that is off center plays from a stereo
copy of its file instead (`StereoProxies`): the same sound on both
channels, 24-bit, with silence for a sound track that starts late so file
times mean the same. A copy is made the first time it is needed, on the
reading queue, and kept in the user's Caches folder, named for the file's
path, size and modification date, so a changed file gets a new one.
These and the decoded copies (`DecodedSoundCopies`) are kept to 10 GB
together, and fewer when the disk has under 2 GB free: after each new
copy the least recently used go, but none used since the app opened or
in the last day (`SoundCopyStore`). A run of the tests keeps its copies in
a temporary folder of its own (`StereoProxies.folder(for:)`), deleted as
it exits.
Whether each pan is centered is part of `CompositionKey`, so moving one
off center rebuilds the player onto the copy; moving it further doesn't.
A file whose copy can't be made plays centered in the viewer; an
export of it stops instead, naming the file, rather than be written
without the pan.

## Sound effects

A clip with sound has a second stack for its sound (`audioEffects`), shown
in the effects panel under its picture's stack and Shutter, above Volume
and Pan: the sound plays through its effects top to bottom, then its volume
and pan. The library's **Sound** category holds them; they are dragged onto
a clip or into the stack, or double-clicked, like picture effects, and
renamed, reordered, switched off, copied, pasted, saved in presets and
keyframed the same way. A sound effect dropped on a picture effect goes at
the end of the sound's stack, and an effect moves only within its own
stack. Audio-only clips have a sound stack and no picture stack. Detaching
a video clip's sound takes its sound effects with it.

- **EQ**: eight parametric bands (a low and high cut, two shelves and four
  bells), each off until switched on, edited on a graph over a live
  spectrum; see [equalizer.md](equalizer.md). At its defaults it changes
  nothing and is dimmed.
- **Compressor**: **Threshold** (−60 to 0 dB), **Headroom** (how far over
  the threshold sound may go before it is held down, 0.1 to 40 dB),
  **Attack** (1 to 300 ms), **Release** (10 ms to 3 s) and **Makeup** gain
  (−20 to +40 dB). It compresses at its defaults, so it is never dimmed.
- **Limiter**: **Drive** (0 to +24 dB into it) and **Release** (1 to
  40 ms); it holds the sound under full scale.
- **Voice Isolation**: **Isolation** (0 to 100%, how much of the isolated
  voice is heard against the original), Apple's machine-learning voice
  isolation, for dialogue under music or noise. It is never dimmed.
- **Vocal Removal**: **Removal** (0 to 100%, how much of the singing is
  taken out), for a song under a scene; see
  [Vocal Removal](#vocal-removal). It is never dimmed.

The EQ is the app's own filters (`EqualizerFilter`); the others are
Apple's Audio Units (`AUDynamicsProcessor`, `AUPeakLimiter`,
`AUSoundIsolation`, as `AudioEffectUnit`). Each is made by the track's
tap when it is prepared (`SoundEffects.processor`) and run in place on its
buffers. A track goes through its stages as a channel strip does: a
clip's effects, then its volume and pan, then its layer's effects and
the layer's volume and pan, then those of the nested clips and layers it
sits in. A clip with an enabled sound effect has its sound on a track of its
own, as one with a volume or pan does. Settings are read from `MixCurves`
as each buffer plays, at the buffer's start, so edits and keyframes are
heard without a rebuild. The store compiles them when it is made or
replaced, off the audio thread, into what a buffer reads without
allocating (`MixCurves.Compiled`: each curve's keyframes flat, each
effect's controls as a plan, `Export/SoundCurves.swift`), so a buffer
allocates nothing (F129, held by `AudioThreadAllocationTests`); which effects a track runs is part of
`CompositionKey`, so adding, removing, reordering, switching on or off
rebuilds the player. A jump in time (a seek or a loop) resets the units,
so a compressor doesn't carry what it heard before. A jump is a buffer
starting more than 20 ms from where the last one ended: the player stamps
its buffers loosely, a few milliseconds either way, though the sound runs
on unbroken, and resetting on that kept voice isolation, which needs
76 ms of sound before it says anything, at half its level. Effects on a nested
timeline's clip run on each track inside it separately, not on their sum.

### Vocal Removal

A Music layer's header has a microphone button that takes the vocals out
of everything on the layer, and **Remove Vocals** in its menu does the
same (`EditingProject.setVocalsRemoved`). It switches on a Vocal Removal
at the top of the layer's sound effects, adding one the first time, so it
hears the song before an EQ or compressor shapes it. Switched off, the
effect stays in the inspector's **Layer sound** with its settings. The
music is the project's, so it applies in every timeline.

The first press adds the effect, which builds the player's item again.
From then on the viewer runs it on the layer whether it is on or off
(`TimelineLayer.viewerAudioEffects`), taking nothing out when off, so
the switch is only a value: heard with the next buffer, which fades from
one to the other, with nothing rebuilt and the playhead playing on. It
costs the unit's work, and its delay is made up for, while it is off;
deleting the effect ends that. Exports leave it out when off. In a
project with a Waveform effect the switch still builds the item again,
as every change to the sound does there.

To take the vocals out for only part of a song, put the effect on the
song's clip instead, from the library's **Sound** category, and keyframe
its Removal in the effects panel, or cut the song and put it on one piece.

macOS has nothing that gives a song without its vocals (as of macOS 27;
its Music Understanding framework says when each instrument plays, which
[marks where songs are sung](project-music.md#where-the-singing-is), but
gives no sound). `AUSoundIsolation` gives the voice alone, so
`VocalRemover` subtracts that from the song, held back by the unit's
delay (about 93 ms) so that the two line up to the sample. It uses the
unit's better kind of voice (`HighQualityVoice`, where Voice Isolation
uses the plainer one), which is refused for stereo until some unit has
played, so each channel has a unit of its own.

It turns the singing well down rather than out. Measured by
`VocalRemovalBenchmark` on 2026-12-25 (macOS 27, 20 seven-second excerpts
of the MUSDB18 set, whose vocals are known):

| Subtracted | Vocals | The rest | Closer to the song without vocals by |
| --- | --- | --- | --- |
| Better voice, a unit a channel (as built) | −10.2 dB | −0.6 dB | 4.9 dB |
| Better voice of the middle, for both sides | −8.3 dB | −0.5 dB | 4.1 dB |
| Plainer voice | −3.1 dB | −0.2 dB | 2.1 dB |
| As built, twice over | −10.7 dB | −0.9 dB | 4.6 dB |
| The sides alone (the old karaoke trick) | −21.1 dB | −19.0 dB | −3.9 dB |

Songs differ widely, from −1.7 to −27.5 dB of the vocals. In a debug
build on the CI runner a stereo song took 6% of each buffer's time on
average, with single buffers over their time, on a machine that also
stalled the plainer voice; it hasn't been timed on a Mac someone uses.

The unit was once refused for one channel, and hasn't been since, so
each is asked for up to three times. An export stops, naming the effect,
rather than save sound without an effect that couldn't be made
(`TapFreeMix`); the viewer plays without it and logs it.

### On layers

Sound and Music layers have a sound stack of their own
(`TimelineLayer.audioEffects`) that everything on the layer plays
through, after each clip's own effects, volume and pan and before the
layer's volume and pan. It is edited in the inspector's **Layer sound**
group, under the layer's volume and pan, while a clip on the layer is
selected (`LayerSoundEffectsList`): **Add Sound Effect** adds one at the
end; each has an on switch, opens to show its settings (an EQ's graph and
band fields, the others' fields), and has a menu to move it up or down,
reset or delete it. Its keyframes count in the timeline's time, as the
layer's volume's do; values are set at the playhead, keying where a
setting is already animated, but the inspector can't animate one yet.
Saved as the layer's `audioEffects`, in the same shape as a clip's, only
while it has any.

Like effects on a nested timeline's clip, a layer's effects run on each
of the layer's tracks separately: the layer's own track, and each clip
with a mix of its own. For an EQ that is the same as running on their
sum; a compressor reacts to each track alone.

Some of these hold sound back: the compressor by about 5 ms, the limiter
by 2, voice isolation by about 76, two frames, and vocal removal by
about 93. That is made up for
where the composition is built: each audio track's sound is placed
earlier by the delay of the effects it plays through (each kind's delay
measured once from a unit made at 48 kHz, `AudioEffectUnit.latency(of:)`),
so the effects put it back where it was edited. Sound that would then
start before the timeline is cut off there. The track's tap goes by when
its sound is heard, its own time plus that delay, for its volume, pan,
fades, effects' keyframes and the meter.

## Under transitions

Sound fades under every transition of a clip that has sound, whatever the
transition does to the picture, following the transition's curve
(`AudioFade`). The fades are equal power (a sine rising, a cosine
falling), so two clips crossfading are as loud halfway through as either
alone, rather than 3 dB down.

- A way in fades the clip's sound in over the transition, and a way out
  fades it out. At an open end that is a fade from or to silence.
- At a joined cut each clip's sound carries on through the transition on
  its spare footage, as its picture does: the outgoing clip's past its
  out point and the incoming clip's before its in point, so they
  crossfade instead of one cutting off at the cut. A way in that joins
  the clip before fades that clip out over the same span; a way out at a
  cut fades the clip after in under it. Where there is no spare footage
  the sound stops at the cut, partway through its fade.
- At a joined cut the two fades have a shape of their own
  (`AudioCrossfade`), over the transition's time rather than its
  picture's curve: **S-Curve** (a raised cosine, the default), **Equal
  Power** or **Linear**. The project sets it for every joined cut
  (Project Settings > Transitions > Sound at cuts,
  `EditingProject.jointAudioCrossfade`), and a transition can choose its
  own (`ClipTransition.audioCrossfade`). The timing is always the
  transition's: lengthening or moving it moves the sound's crossfade with
  the picture's. This is for sound still attached to its picture.
- Sound on its own (an audio file, detached sound) takes the **Audio**
  transitions instead: Crossfade, Equal Power and Linear,
  each fading with its one shape (S-Curve, Equal Power,
  Linear) at an open end as at a joined cut, where the two sounds
  crossfade over their spare sound (see
  [transitions.md](transitions.md#sound)).

Each fade is a stage of the clip's track (`MixStage.fade`, in root time),
so a nested timeline's clip fades all the sound inside it, and a clip with
one has its sound on a track of its own. Fades come from the transitions,
which are part of `CompositionKey`, so changing one rebuilds the player;
so does the project's crossfade shape, which the key also holds.

### Playback and export

AVFoundation's own mix volume can't go above unity, so each composition
audio track gets a processing tap (`AudioLevelTap`) that multiplies its
samples by its layers' gain, and each channel by its side of the pans,
ramping across each buffer. Each track knows
the volumes it plays through, innermost first, with the time shift of each
(`MixStage`, for a clip or a layer); nested timelines add the stages of
the clips and layers they sit in. A clip with a volume or pan of its own
has its sound on a composition track of its own.

Exports don't read the mix through the taps. AudioToolbox crashes when
an offline tap's `process` runs late with two or more tapped tracks, and
with one ends the read early, silent, saying it completed (F131), which
the app can't fix. So every export's sound is read by `TapFreeMix`: one
reader with a track output for each composition audio track, at the
track's time-pitch algorithm, each track mixed by the taps' own code run
on the reading thread (`AudioLevelTap.Offline`), and the tracks summed,
to the composition's length. Nothing there has a deadline, so a slow
effect only makes an export slower; a track whose output stops short of
its sound's end fails the export rather than leave silence in it.
AVFoundation now and then never hands over a read's next buffer, and
cancelling such a read crashes (F249, F145), so the buffers are taken on
a thread of their own (`ReaderPull`): with none for 30 s the read is left
behind and started over with a new reader, twice at most before the
export fails, and Stop works meanwhile. Retimed sound that ends with the
timeline is read from a copy of the composition that goes on past it, so
its time-pitch stage drains (`RetimedSoundFlush.drainedPastEnd`). It
gives the taps' samples on the sound suites' projects
(`TapFreeMixProbe`), and every run holds playback's mix and the export's
to the same samples on a few quick projects (`PlaybackExportMixTests`). Playback and the
scrubbers keep the taps, so F131 stays open for them.

The curves themselves live in a shared store (`MixCurves`) that the
editor replaces whenever a volume or pan changes, compiled then for the
audio thread (see Sound effects). The taps read it as they
play, so an edit is heard at once: levels are left out of `CompositionKey`
and don't rebuild the player. Only whether a clip has a volume or pan of
its own is kept in the key, since that gives it a track of its own. Export
builds its own store from the project.

### Sound of a retimed clip

A clip that isn't at 100% speed has a **Sound** choice (in its menu and the
effects panel): **Keep Pitch** (the default) plays it at the new speed at its
own pitch, **Change Pitch** speeds it up and slows it down like tape, and
**Mute** silences it while the speed isn't 100%. They are AVFoundation's
time-pitch algorithms (`.spectral` and `.varispeed`) on the clip's audio mix
track, which is its own track, so they work in playback and export alike.
Its volume keyframes count in source time, so they follow the sound.
They are documented for 1/32 to 32 times the speed, so sound played
slower than 3.125% or faster than 3,200% is left out and silent
(`ClipTime.soundSpeeds`), the same in playback and export: a ramp
through a near-stop goes quiet over it and plays on either side, and a
timeline whose only sound is out of that range has nothing to export,
as one whose only clip is muted.

In an export (any read of the composition), the time-pitch stage holds
back the last 40 to 60 ms of the clip's source unless something follows
on its track, and a sped-up clip changing its pitch stalls the read for
good (F142, F143 in `code-review-notes.md`). So each retimed clip's track
goes on with up to a quarter of a second of silence, written in its
file's own format (a track that changes format partway breaks its read),
never past the end of the composition (`RetimedSoundFlush`). It is
written as CAF, or as MPEG-4 where CAF doesn't say the format as the
source does: CAF says Opus packets each hold 960 samples, where Ogg,
MPEG-4 and Matroska say they vary, and undrained, a slowed Opus clip
lost its last tenths of a second and at an eighth of its speed stalled
its export. Too near
the composition's end for the silence that drains the stage, a clip's
sound is cut short to make room: 40 ms changing pitch; keeping it, a tenth of a
second, and only slowed to about half speed or less, where the stage
would lose more. A clip not worth cutting is left undrained, and its tap
silences what its stage rings on with past its end (F204). Where silence can't be written in the file's format
(AC-3, E-AC-3, MP1 and MP2, AMR: codecs AVFoundation reads but can't
encode), the clip's own file goes on instead, at its own speed; the
track's tap silences everything after the clip's sound, so it isn't
heard. Undrained, such a clip slowed lost far more than its tail: its
read could end anywhere in its last stretch, all but 60 ms of a clip at
3.125% (F146). Playback loses nothing either way. Such a file is
compressed, so an export reads it from its decoded copy (below), which
is linear PCM; the clip's own file goes on only in the viewer, before
the copy is made. MP3 isn't imported
at all ([browser.md](browser.md#from-the-finder)).

Sound from a file that isn't linear PCM (AAC, ALAC, Opus, AC-3,
AMR...) plays from a **decoded copy** of the file (`DecodedSoundCopies`),
as footage plays from ProRes copies
([rendering.md](rendering.md#prores-clip-copies-implemented)): decoded
once, it isn't decoded again each time the timeline plays, scrubs or
exports, which keeps that time for effects and pictures. Measured
2026-12-12 (AVAssetReader, release build, generated files): on 10
minutes of 48 kHz stereo, AAC decodes in 0.5 to 0.7 s against 0.14 s
from the copy, and a read starting mid-file takes 3.8 ms against
1.7 ms. The copy is about 410 MB for a 24-minute episode, against
about 21 GB for its picture's ProRes copy.

- **An export** reads compressed sound only from its copy, made first
  if need be, at any speed. Without it, it stops and says why.
- **The viewer** reads the file until the copy is made, and has it made
  in the background (`DecodedSoundCopies.prepare`), so opening a
  project isn't held up decoding every file; its next build plays from
  the copy. Sound played faster than its source is the exception: the
  viewer waits for its copy, as read from the file it fails. An export
  of it stalled for good, from a speed that falls with the file's
  sample rate, about 5.5 times at 8 kHz and 25 times at 48 kHz,
  changing pitch or keeping it (F147 in `code-review-notes.md`), and
  played it goes silent after a buffer's worth from about 19 times at
  any rate, the playhead running on. Linear PCM never stalled or went
  silent, at any speed or rate tried. Made in the viewer, that copy can
  hold up the timeline's first build after the speed is set by as long
  as decoding the file takes; without it the viewer plays the file,
  silent past about 19 times.

The copy is the whole file's sound as 24-bit CAF at its own rate, with
its channels and their layout, kept beside the stereo copies (see
[Pan](#pan)) in the user's Caches folder, named for the file's path,
size and modification date, so a changed file gets a new one. A panned
mono clip plays from its stereo copy, which is linear PCM already. CAF
rather than AIFF: they read alike, and CAF has no 4 GB limit and keeps
any channel layout.

## Meter

The bar-chart button in the timeline's header shows a **meter** to the
right of the timeline (remembered in the app's defaults). It shows every
audio track together, left and right, in dBFS from −60 to 0: green up to
−18, yellow to −6, red above. The bar jumps up at once and falls back at
24 dB a second (`MeterBallistics`); a mark holds the recent peak for a
second and a half. The lamp over each channel lights once it reaches full
scale and stays lit until clicked. Mono sound reads the same on both
sides.

The taps that apply volume also measure what they let through
(`MixLevelMeter`): each track's mean square and peak per channel, in
1/50 s windows of timeline time. The meter reads the two windows at the
playhead, so it follows what is heard rather than what the player decoded
ahead. Tracks are combined by power, since taps may run at different
sample rates and their samples can't simply be added: the mix reads as the
square root of the sum of the tracks' squares. That is exact for unrelated
sounds and reads up to 3 dB low for the same sound on two tracks. A window
played again is averaged with itself, so replaying doesn't read louder.

### Loudness

Under the bars the meter shows the mix's **short-term loudness**: every
track over the last three seconds, in LUFS, as EBU R128 and ITU-R BS.1770
measure it (`Loudness`). Each tap K-weights what it lets through, after
volume and pan, with a filter per channel (`KWeighting`: a high shelf of
about +4 dB above 2 kHz and a high-pass below about 40 Hz), and the meter
keeps each window's weighted power beside its levels. Loudness is
−0.691 + 10·log10 of the weighted power summed over left and right, so a
full-scale 997 Hz sine on both channels reads 0 LUFS. A mono track plays
on both sides and counts twice. Tracks are added by power, with the same
caveat as the levels. It reads a dash while nothing plays, and windows
nothing was measured in (before playing started) are left out rather than
read as silence. The reading always has its decimal and a fixed width, so
the meter holds still as it changes.

`LoudnessMeasurement` measures a whole program the same way: its
integrated loudness, gated as R128 has it (400 ms blocks every 100 ms,
leaving out those under −70 LUFS and then those more than 10 LU under the
rest), its loudest momentary (400 ms) and short-term loudness, and its
loudest sample.

## Loudness on export

The **Loudness** menu in the Export window (`ExportView`, opened by the
header's Export… or File > Export…, ⌘E; remembered in the app's
defaults) sets how loud the export's sound is (`LoudnessTarget`):

- **As Mixed** (the default): the mix as it is, mixed by the export
  session through the taps as in playback.
- **−14 LUFS** for streaming services, **−16 LUFS** for podcasts and
  Apple's spec, **−23 LUFS** for EBU R128 broadcast.

Export… in the window starts the export at once. Clicked again while one
runs, it queues the timeline the editor shows then, asking where to save
it as usual: the menus stay open for it, and each export keeps the
format, loudness and movie tracks, and the project as it was, from when
it was asked for, its package effects fitted when it starts to any
effect package changed meanwhile. The name it suggests skips those of
the exports under way or waiting. A place one of them writes is
refused, a stem's file in a stems folder included, since each export
replaces what is at its destination once it has finished; so is a media
file the project or one of theirs reads, which an export would read
while it is being replaced, or after (`ExportDestinations`,
`ExportWindow.refusal`). Both are checked once the save panel closes,
and the exporter checks the project's media files again as it starts.
Places are compared without case, with links resolved in the folders
above them. The window lists the export under way with its
progress and those waiting, which run in turn and can be taken out with
their remove buttons; the toolbar's progress is the one under way. Each
export that ends adds a line saying how: saved (with Show in Finder),
failed, or stopped. When the last has ended the window comes back with
them, unless that last one was stopped, from the window or by closing
the project; one taken out of the queue never started and leaves no
line.

Stopping an export, or closing its project's window or quitting while it
runs, asks first, since what was exported so far is deleted. Stop Export…
asks about the one under way, naming the waiting export that would start
next, and stops it, and that one starts (`ExportWindow.confirmAndCancel`);
while exports wait, the question also offers Stop All, which stops the
queue too; closing the project or quitting asks once about all of them
(`ExportWindow.confirmStopping`), and stops them and the queue only once
every other question it asks (a draft panel's, saving changes) has let
the window or app go (`ExportWindow.stopExports`); a Cancel or Keep
Editing there leaves them running.

Every export writes a hidden partial file beside its destination and
puts it in place only when it has finished (`ExportFile`), so one
stopped or failed leaves the folder as it was. A failure says what to
do (`ErrorAdvice`): writers often give only "The operation could not be
completed" or a Core Audio status, so the destination is asked why
before the partial file goes (`ExportFile.failure`): its disk taken
away, read-only or all but full (under 32 MB free), or its folder
closed to the app. `ExportFaultProbe` tries each on a disk image. A
missing font or media file is said at Export…, and checked again when
the job's turn comes, before a movie's clip copies and mattes are made
(`ExportPreflight`), rather than after them.

With a target, the sound is mastered before the pictures are exported
(`LoudnessMastering`), taking the first tenth of the progress bar.
AVFoundation's audio mix has taps on its tracks but none on their sum,
so there is nowhere to put a limiter on the whole mix while the export
session mixes it. Instead the mix is read out through its audio mix
twice, in stereo float at 48 kHz, off the cooperative pool
(`SampleReading`):

1. Once to measure its integrated loudness (`LoudnessMeasurement`).
2. Once to render it to a temporary CAF file: gained by the difference
   from the target, through the app's true-peak limiter
   (`TruePeakLimiter`, `Export/TruePeak.swift`), which holds the sound's
   **true peak under −1 dBTP**: its peaks between samples too, read four
   times oversampled as ITU-R BS.1770 reads them, by a windowed sinc of
   12 taps each side. The ceiling is the one streaming services ask
   for, and it leaves room for what rebuilds the wave between samples:
   a platform's AAC or Opus encode, and an event's sample-rate
   converters and DACs, where a peak over full scale clips audibly on
   a large system (F179). It looks 2 ms ahead of each sample: the gain
   a sample needs is the least any sample in the window ahead needs,
   eased back up over 0.3 s after a peak, then averaged over the
   window, so it is fully down by each peak, from the very first
   sample, with no step. The sound is delayed by the look-ahead and
   the interpolation's 12 samples; that much is dropped from the start
   and flushed out at the end, so the sound stays in step with the
   picture.

The file's sound then replaces the composition's audio tracks and the
export runs without an audio mix. The render measures what it writes, and
the note the Export window shows when an export finishes (with Show in
Finder; the window comes back for it if it was closed, as closing it
leaves the export running) also says what mastering did: what the mix
measured, how far it was raised or lowered and to what, how far the
limiter held peaks down (with a warning past 6 dB, where it can be
heard), and the loudest true peak, in dBTP (`LoudnessMastering.Report`).
WAV Mix exports report the same. A mix with nothing in it, or nothing
above R128's −70 LUFS gate, is exported as mixed. Limiting takes
loudness away, so heavy limiting, when a quiet mix with sharp peaks is
raised a long way, leaves the result under the target; 0.5 LU short
or more, the note says how far, and that bringing the sharpest peaks
down in the mix would let it reach the target (`Report.shortfall`).
Measured on a worst case (2 ms bursts at a quarter of the sample rate,
each sample 45° from a crest, over a quiet bed, mastered to −14 LUFS):
true peak −1.05 dBTP, where holding only samples, as before, let it
reach +1.6 dBTP; and −21.3 LUFS, 7.3 LU short, which the note says
(`SoundOutputTests`, `TruePeakTests`). As Mixed is never limited.

## Scrubbing

The playhead is the master of the timeline: grabbing it, by dragging it,
clicking the ruler or stepping it, pauses playback at once, and what was
playing doesn't start again where the playhead lands. While it is held the
picture and the sound follow it alone.

While paused, moving the playhead (dragging it, clicking the ruler,
stepping with the arrow keys, jumping to a keyframe) plays a moment of the
mix where it lands: an 80 ms grain whose ends fade over 10 ms with a
raised cosine, out of the playback device (`ScrubAudio`). Skimming the
timeline (docs/timeline.md, "Skimming") plays the same grains where the
pointer is. Scrub Audio in the timeline's view options or the Timeline
menu, or the Settings window's Sound tab, turns them off. Skimming a clip in the browser plays grains
of the clip's own file, read from its sound tracks rather than a mix,
with a switch of its own (docs/browser.md, "Skimming").

A grain is never cut off, since a hard stop mid-waveform clicks, and a
drag makes dozens of them a second. Grains are paced (`GrainPacer`): the
first move plays at once; moves while a grain plays wait for the next
start, exactly 70 ms after the last, and only the newest of them plays,
from where the playhead is by then. Each grain goes to the other of two
players, so it fades in while the one before fades out, and the two
fades sum to a steady level across their 10 ms overlap. A drag is heard
as a smooth run of grains following the playhead, up to 70 ms behind it.

Each video frame is heard once. A grain plays from the start of the frame
the playhead is on, and a move to where the newest grain already plays,
or waits to, asks for nothing, so a drag across the many pixels of one
frame plays it once rather than over and over until the next.

The mix is read out through the composition's audio mix, as playback
hears it, a second before the playhead and three after, and kept, so
grains near each other cost nothing; moving outside it reads again. An
edit forgets what was read, since it may change the sound. All of it
(reading, the engine, scheduling) runs on one queue of its own, and
playing lets go of its engine.

Retimed sound the scrubbers read, and the Tape Scrubber's, is rendered
for the read rather than read through AVFoundation's time-pitch stage,
whose reads could block for good (F145, F166 in `code-review-notes.md`):
the clip's source is decoded at its own speed and played at the clip's,
Change Pitch by resampling, Keep Pitch through a time-pitch audio unit
in an offline engine, and put on a track of its own beside the clip's,
mixed through the same taps (`RetimedScrubSound`). So scrubbing hears
the speed and pitch playback does, by another algorithm. Where it can't
be rendered, which is logged, it is read through the stage as before.
A read that doesn't end within five seconds and its length is left
behind on a thread of its own, and its grain is silent, rather than
holding the scrubber's queue and every scrub after it (`MixReading`).
What a read gives past the timeline's end is dropped: where the timeline
ends in sped-up sound, it can be sound from before the end (F204).

## Tape scrubbing

The **Tape Scrubber** is one of the viewer's tools, beside Arrow and Pen
in its rail (`ViewerTool.tape`; **View > Viewer Tool** has it too).
Picked, it shows a slit in the rail, as tall as the rail's other
controls, with the ridged edge of a dial standing out of it
(`TapeScrubberView`). It is part of the editor window rather than a
window of its own, so sharing the window's screen shows it. The picture
takes the arrow's drags meanwhile. It
plays the Main timeline's sound the way tape sounds rocked by hand
across a playback head: without a break, at the speed and direction the
dial is turned, its pitch going up and down with the speed
(`TapeScrub`). The playhead and picture follow. While another timeline
is open the dial is dimmed and doesn't turn.

The speed comes from how far the dial has been dragged since it was
grabbed (`TapeScrub.rate(forDrag:)`): slow at first and faster the
further it goes, up to 8 times normal; to the left it plays backwards.
Dragging back past where it was grabbed reverses it. Letting go brings
the tape to rest, and the playhead onto the start of the frame it
stopped in. Holding the Left or Right Arrow key runs it at normal
speed that way, four times with Shift, while the dial has the keyboard
(it claims them from the viewer's and timeline's own arrows), until it
is let go or the window loses the keys (another window clicked, or the
app left); VoiceOver's adjust plays half a second either way.

Nothing waits on the dial. The engine starts when the dial shows and
runs until another tool is picked, so grabbing it doesn't wait for a device. The
speed asked for goes to the render thread through an atomic, and the
render thread moves its head over the mix one output frame at a time
(`TapeTransport`), so a turn is heard within one output buffer, about
10 ms. The head's speed glides toward the dial's with a 15 ms time
constant, too short to feel but enough that a jump in speed doesn't
click; it reads between samples with a cubic, and below 0.03 times
normal the sound fades away, as tape's does, rather than holding one
sample. It stops at either end of the timeline.

The mix is read out through the composition's audio mix, as playback
hears it, in two-second pieces: the one the tape is in, two ahead the
way it is going and one behind, read on a queue of its own, one at a
time so a move elsewhere is seen at once, and let go of further than
four away. Each piece reads a quarter second before it and throws that
away, so effects that need sound before they say anything (Voice
Isolation) are running by its start. A piece not read yet plays as
silence. Moving the playhead any other way cues the tape there and
reads around it, ready for the next grab; an edit forgets what was
read.

## Output devices

The Settings window's **Sound** tab picks where sound plays: **Playback**,
the timeline's sound (System Default, or any output device), and **Beat
tick** (Same as Playback, or its own), so the timeline can play on the
room's speakers with the tick only in headphones. Beat Match uses the
same two. Devices are listed from Core Audio's hardware layer
(`AudioDevices`), leaving out hidden ones the system makes for itself,
and stored by UID, which stays the same across launches and replugging.

The player is pointed at its device with `audioOutputDeviceUniqueID`, and
the tick's engine by setting its output unit's current device. A device
can take seconds to wake (a display's speakers, say), so the tick moves
on a queue of its own and leaves the engine alone on the main thread
until it is there. A chosen device that is unplugged plays out of the
system's default, and the sound moves back when it is plugged in again;
Settings keeps the choice, shown as an unplugged device.

## Exporting sound

Beside the ProRes formats, the export format menu offers the sound alone
(`ExportFormat`, `AudioExport`), as 24-bit WAV at 48 kHz in stereo:

- **WAV Mix**: the whole mix in one file, as playback hears it, mastered
  to the Loudness menu's target like a movie's sound (see
  [Loudness on export](#loudness-on-export)).
- **WAV Stems**: a file for each layer of the timeline that has sound,
  in a new folder with the name given, each named for the export and the
  layer ("Cut - Music 1.wav"). Each holds only that layer: its clips with
  their effects, volume, pan and fades, its own volume and pan, and the
  sound of timelines nested on it. Stems aren't mastered, whatever the
  Loudness menu says, so together they add up to the mix as mixed. Two
  layers whose names differ only in case get a number, as a repeated
  name does. When the folder already holds files under the stems'
  names, Export… names them and asks before replacing them; the export
  replaces those and no others, and stops with a message, before it
  writes or before it puts the stems in place, if another such file has
  appeared meanwhile. A stopped or failed export deletes the stems it
  wrote, and the folder too if it made it and nothing else is in it.

A movie's sound can be split the same way. The Export window's **Movie
tracks** menu (under the loudness target) picks the movie's sound
tracks: **Mix** (the default) or **Mix and Stems**, which gives the
movie a stereo track of the mix first and then one per layer with sound,
in layer order, for a mixer to rework (`CompositionExporter.addStems`).
The mix track is mastered when a target is set; the stems never are. A
movie's sound is always mixed to a file first, with **Mix** too, and put
in place of its audio tracks, so the export session never mixes it
through the taps (see [Playback and export](#playback-and-export)), and
keeps the tracks apart.

Both read the mix out the way mastering does, through the composition's
audio mix (`LoudnessMastering.render`, without its limiter unless a
target is set). Samples past full scale clip in the file, as they would
on any fixed-point delivery.

## Recording

The record button in the timeline's header records a **take** onto the
timeline. Its popover picks what to record from: an **input** (the
default input, or any microphone or interface) or an **app**'s sound
(any running app Core Audio knows, playing ones first). With **Play the
timeline while recording** on (the default), the timeline plays from the
playhead while the take records, for voice-over or for catching what a
DAW or browser plays in time with the picture; off, the take lands at the
playhead. **Stop** (or Return) ends it. The button stays red while a take
records, and the popover shows its length and level. While a take
records the pointer doesn't skim the timeline: a skim would move the
viewer from where the take lands and play grains of the mix into a
microphone. When no sound at all has come in 1.5 s into a take, the
popover says so, with what to do: macOS gives nothing, and no error, to
a build of the app whose microphone permission it holds for an earlier
copy, as each ad-hoc-signed build is (turning the app off and on in
Privacy & Security › Microphone, or `tccutil reset Microphone
com.jhgfd.animationmeetsvideo`, has it asked again). A take stopped
with nothing in it says the same. On a Mac running Cortex XDR, which
won't open the app signed with a certificate, `scripts/build-app.sh`
signs it ad hoc and turns recording from inputs off in that build
(`AMVMicrophoneOff` in its Info.plist, read by
`MicrophoneAvailability`): the inputs show but can't be picked, Record
stays off with one chosen, the popover says why, and an app's sound
still records. With `SIGN_IDENTITY` set the build signs as asked and
leaves inputs on. Closing the timeline's window or
its project, or quitting, while a take records asks first: **Keep
Recording**, or **Stop and Keep Take**, which stops it as Stop would and
puts it on its timeline before the save question, so it is saved with
the project; the take records into the temporary folder until then
(`TakesUnderWay`). While a stopped
take is saved it says **Saving take…** and Record waits; if saving
fails, the popover opens again to say why. Both choices are remembered
in the app's defaults.

The take goes into the timeline it was started in, even if another has
been opened since, on a new Sound layer at the top of its area, as a clip of a
new asset named for when it was recorded ("Recording 2026-10-17 at
22.05.09"). The file is a 32-bit float CAF at the source's own rate,
copied into the project's `Media/` folder, or for a project not saved yet
kept in `Music/Animation Meets Video/Recordings`.

- **Inputs** record through an audio engine's input node, pointed at the
  chosen device (`InputCapture`). macOS asks once for the microphone.
- **Apps** record through a Core Audio process tap on every process of
  the app (a browser plays from its helpers), read by a private aggregate
  device on the default output's clock (`AppCapture`). The app is still
  heard. macOS asks once whether other apps' sound may be recorded.
- Buffers are written as they arrive, off the main thread
  (`TakeWriter`). Each carries the host time it reached the computer; the
  first one that arrives once the timeline is moving is converted through
  the player item's timebase to timeline time, and the take is placed
  back from there by the frames that came before it. An input's own
  latency (its device's latency, safety offset and stream latency) is
  taken off first, so a voice lands where it was spoken against what was
  heard. Sound clips aren't held to frames, so the take keeps that time
  exactly.

## Saving

A clip's `volume`, and a Sound or Music layer's, is written only when it
isn't a steady 0 dB, as a property entry: `{"value": -6}` or
`{"keyframes": [{"time": "0s", "value": 0}, …]}`. Values outside −60…+6
are clamped on load. Its `pan` is written the same way while it isn't a
steady center, and values outside −100…100 are clamped on load. A clip's
sound effects are written as `audioEffects`, in the same shape as its
`effects` (see [effects.md](effects.md#saving)), only while it has any; a
picture effect in `audioEffects`, or a sound effect in `effects`, is
dropped on load.

## Not implemented yet

- Pan in the timeline's volume row and lines.
- Dragging the level line up and down in the lane; levels are set in the
  field or with the fader.
- A way to keep a clip's sound from fading under a transition.
- Animating a layer's sound effects from the inspector, and dragging
  them from the library onto a layer.
- A meter per layer, and a meter reading while scrubbing or paused.
- Integrated loudness of the timeline in the editor, and loudness range.
- Surround (5.1) sound: there is no surround panning to fill its channels.
- Names on a movie's stem tracks.
