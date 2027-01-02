# Particle systems

Status: **planned, nothing built**. Petals, snow, sparks, dust, confetti,
and pictures that burst into pieces: many copies of any art the app can
draw, each born, moved and gone on its own. It starts from the
[Pattern Designer](pattern-designer.md) and shares the
[render stage](3d-scenes.md#the-render-stage) of
[3d-scenes.md](3d-scenes.md).

Numbers marked *target* are goals to measure against, not measurements.
What Apple's frameworks do was read from Apple's documentation on
1 January 2027 and not tried.

## In short

- **A particle system is an item of the project**, a timeline with
  privileges, made in a designer that is a mode of the window and placed
  like footage: what a pattern is. A pattern says *where* copies of its
  art are; a particle system says where and *when*.
- **Any frame can be drawn by itself.** The viewer seeks, exports draw
  two frames at once and the cache holds stretches. So where it can be,
  a particle's place is **worked out** from its birth and its age, with
  no frame before needed. This is the decision the rest follows from.
- **What can't be worked out is simulated** (collisions, flocking), in
  order, with states kept on disk so that a seek starts from a near one.
  That is a later step and a switch the person sees.
- **Metal does the work, in the app's own code**, inside the Core Image
  graph. Apple's particle engines run forward in real time and can't be
  asked for frame 1,000.

## Why the Pattern Designer is a good start

| From patterns | For particles |
| --- | --- |
| A timeline with a setup (`Timeline.pattern`), fitted, trimmed, looped, pasted and nested as footage | The same, `Timeline.particles` |
| `WindowMode`, `TimelineLock`, `PatternDesignSession`, the card, live panels, Done and Cancel | The same, for a second kind |
| Starters, New … from Clips, one-click motion | The same habits, other contents |
| `PlacedInstance`: a transform, an opacity, a coloring | The same, with an age |
| Colorings and `ColorChange` | Color for each particle, and over its life |
| Ripples: a change by a strength that comes round | A force that waves through the system |
| A hash for randomness that is the same on every Mac (`KeyframeGenerators.hash`) | Every random choice |
| `PatternStage`, a stage in the Core Image graph | Its sister for triangles, `RenderStage` |
| Fading to an average when too small to see | A least size of a pixel, fading instead of shrinking |

What doesn't carry over:

- **The drawing.** `patternPicture` looks up, at each pixel, which
  instances reach it. That suits cells side by side: 10,000 take
  [43 to 61 ms at 1080p](pattern-designer.md#what-step-7-measured).
  Particles pile up and number more. They are drawn as triangles.
- **One moment for all.** Every instance of a pattern shows the same
  moment of the art, and instances at times of their own were left out of
  that plan. Particles are of different ages, so this has to be solved:
  [the sheet](#the-art-at-every-age).
- **No seams.** Particles overlap; nothing has to meet.

Patterns also become something to **emit from**: a particle born at each
cell, looking as that instance does. A pattern can then shatter, blow away
or assemble itself out of the air.

## Technologies

### Does the work

| Technology | Its part |
| --- | --- |
| **Metal** (compute) | Where each living particle is, every frame, from its birth and age; later the simulation's steps, its grid of neighbors, and sorting by depth |
| **Metal** (render) | One quad a particle, its corners made in the vertex shader from the computed states with no vertex buffer, blended into a half-float target. Ribbons and trails as strips. All on the Apple7 GPUs the app starts from |
| **Core Image** | The graph. Each sprite is a clip, and its look is its effect stack: the 83 packages, blurs, keys. `CIImageProcessorKernel` is where the system enters the graph, and after it any effect works on the whole: Glow on sparks is the Glow there is |
| **Core Graphics**, **Core Text** | Sprites that are shapes and letters, drawn at the size they are seen |
| **AVFoundation** | Footage as sprites; the one compositor, unchanged; ProRes for footage sprites kept at many ages |
| **Accelerate**, **simd** | The running sums [below](#worked-out), and a second solver on the processor that the GPU's is tested against |
| **Image I/O** | Sprites from pictures. Animated ones are videos already |
| **Vision**, and the app's optical flow | Emitting from a subject (Subject Mask) and being carried along by what moves in footage |
| **Beat maps and audio analysis**, the app's own | Bursts on beats, rates that follow a sound |
| **SwiftUI** | The designer, curves over life, handles on emitters and forces |
| **Core Animation** | The interface and the viewer's layers, as now |

### Looked at, and not used for the picture

| Technology | Why not |
| --- | --- |
| **Core Animation**, `CAEmitterLayer` | The quickest way to particles on a Mac, and it even has a [seed][emitter]. But its cells are a fixed list of numbers with no keyframes, forces beyond an acceleration, art with effects, or beats; nothing says frame 1,000 is the same arrived at by a seek; and bringing it into the compositor means drawing layers to textures beside the picture. Good for a flourish in an interface |
| **SpriteKit**, `SKEmitterNode` | `advanceSimulationTime` runs it forward and `resetSimulation` starts it again. [No seed is listed][skemitter], so two exports would differ |
| **RealityKit**, `ParticleEmitterComponent` | Plays, pauses and stops. [No seed, no time to go to][particleemitter] |
| **RealityKit**, `ComputeGraphComponent` | New in macOS 27 and the best of them: a graph of Metal work, [a fixed seed, `step` and `fastForward`][computegraph]. Still forward only, and drawn by RealityKit, whose renderer is main-actor only. Going back a frame means starting again. If it could be drawn from our threads it would suit the simulated kind; worth another look then |
| **Metal Performance Shaders** | Nothing for particles themselves. Its sorting would be tried before writing one |
| **Core ML** | Nothing to learn here |
| **ImageKit** | AppKit panels for showing and picking pictures ([what it has](3d-scenes.md#technologies)). It draws no particles, and the browser already picks sprites |

[emitter]: https://developer.apple.com/documentation/quartzcore/caemitterlayer
[skemitter]: https://developer.apple.com/documentation/spritekit/skemitternode
[particleemitter]: https://developer.apple.com/documentation/realitykit/particleemittercomponent
[computegraph]: https://developer.apple.com/documentation/realitykit/computegraphcomponent

## What the person sees

### A system

Listed in the browser's Assets tab under its own heading, and dragged to
any video layer. Inside:

- **A clip is an emitter, and what it shows is the sprite.** A shape,
  text, still, footage, nested timeline or pattern. The clip's place on
  the timeline is **when it emits**: particles already born live on past
  its end. Several sprites are several clips.
- **The stack is the sprite's life.** Its keyframes run by each
  particle's age, from birth. Fade the clip in and out, and every
  particle does, in its own time. Nothing new is learned for it.
- **Emitter**, pinned above the stack, is what the clip does as a whole,
  keyframed in the system's time.
- **Forces** are in the system's settings, a list as ripples are.
- **Emits** can be turned off: the clip is then drawn once, as itself, or
  is only a shape for others to come from or run into.

That gives two clocks, and mixing them up is the thing most likely to
confuse: the panel heads the one "Over Its Life" and the other "Over
Time", with differently colored keyframe lanes.

### Emitter

| Group | Controls |
| --- | --- |
| **Birth** | Rate (each second), Bursts (a list: when, how many), Most at Once, Begin Filled |
| **From** | Point, Line, Ellipse, Box, Path, a Layer (its alpha or brightness), a Pattern (its cells), Text (its letters); the area or the edge |
| **Life** | Length, and how much it varies |
| **Motion** | Direction, Spread, Speed, Spin, each with its variation; Carried Along (how much of the emitter's own motion is kept) |
| **Size**, **Opacity** | Variation, and a curve over life |
| **Color** | A gradient over life, or a pick from a palette, tinting the sprite |
| **Turned** | As born, or along its way |
| **Sprite Time** | By age, stretched to its life, one frame at random, or the system's time |
| **Drawn** | Over, newest or oldest on top; or Light, which adds |
| **Trail** | Length, width and fade over it |

The curves are the graph editor's, on a small graph of 0 to 100% of a
life.

### Forces

| Force | | How |
| --- | --- | --- |
| Gravity, Wind | Strength and direction, keyframed | Worked out |
| Drag | Slows, and lets wind carry light things more | Worked out |
| Flutter | Each sways and tips on its own, as petals and leaves do | Worked out |
| Turbulence | Pushed off its way by a field of curling noise | Worked out |
| Ripple | A wave through the system, as a pattern's | Worked out |
| Gather | Drawn to where a layer, pattern or text has it, by a given time | Worked out |
| Attract, Vortex | A pull to a point, or round it | Simulated |
| Flow | Carried by the motion in footage | Simulated |
| Collide | Bounces off or sticks to a clip's shape | Simulated |
| Flock | Keeps near, apart from and in step with others | Simulated |

A system is worked out until a force needs more. Adding one of the last
four says so, once: it has to be solved from the start, loops no longer
close exactly, and seeking may wait.

### The designer

`WindowMode.designingParticles`, with everything of the Pattern
Designer's window. Its own:

- **Handles** in the viewer: the emitter's shape, an arrow for direction
  and speed with the spread as a fan, forces as arrows. **Paths** shows
  the ways of 20 particles through the next seconds, which worked-out
  motion gives for nothing. It shows what a number does before it is
  played, which is what [a designer is for](designer-ideas.md).
- **One Particle**: one life, large, looping in the viewer, for editing
  the sprite's stack at its age.
- **Starters**, each ordinary and there to be changed: Sakura, Snow,
  Rain, Sparks, Embers, Dust, Confetti, Bubbles, Twinkle, Speed Lines,
  Smoke, Shatter.
- **On Beats**: bursts written into the list on the beats, every other
  or the downbeats of a layer's beat map. They are real entries, as
  [Beat Keys' keyframes are real](keyframing-effects.md), so they can be
  moved by hand after. Rate can take Audio Keys like any control.
- **Another**: a new seed. Every random choice comes from it, and it is a
  number that can be typed.
- **New Particle System from Clips**, and **Shatter** on a pattern clip:
  a system born filled from its cells, each particle that cell's art,
  held still until a moment set on the timeline.

### Loops

**Loop**, on for a new system, makes it end as it began, as a pattern's
one-click loop does. Births repeat every Duration with the same random
numbers, and a particle born late in one round is there at the start of
the next. Nothing is faded over, so there is no dip. Tried with 240
births and lives longer than the loop itself: the same particles at the
same ages on the first frame and the one after the last. Forces are
counted in whole waves, or have to end as they began, and Check names one
that doesn't.

## How it works

### Worked out

Particle *i* has its birth time from the running total of the rate, and
everything random from a hash of the seed, its number and which choice it
is. Most forces act alike on all, whatever changes over time, so with
acceleration *a(t)* and drag *k* its place at any time has a formula:

```
τ = t − born        e = exp(−k τ)
place = start + velocity (1 − e)/k + ( (S(t) − S(born)) − (I(t) − e I(born)) ) / k
```

*S* is the running sum of *a*, and *I* the same sum fading by *k*. They
are made once for the system, a megabyte or so for a minute, and then any
frame costs a few lookups a particle. With no drag it is
`start + velocity τ + P(t) − P(born) − τ S(born)`, *P* being the running
sum of *S*.

Tried on 1 January 2027 against a fine numerical solution, with gravity
and wind that both change over time and lives of 2.5 to 7.5 seconds: with
sums at 96 a second, four to a frame, the worst error was 0.009 pixels; at
24 a second, 0.14. A drag that differs between particles is rounded to
one of 16, each with its own sums.

Flutter, Turbulence and Ripple are moves added to that place, by age and
where it is, and not pushes that build up. So turbulence here is a
wander, and smoke that truly rolls wants the simulated kind. Gather mixes
the place worked out with the one to end at.

What it gives:

- Any frame, in any order, forwards or back, at the cost of that frame.
- Moments between frames, so motion blur, Blend, Echo, Trails and speed
  ramps work as they are.
- Edits seen at once: no run from the start.

### Simulated

Steps of a fixed length, half a frame, whatever the viewer's speed, from
the system's start:

- **Each particle has a slot** by its number, and sums go over neighbors
  in an order fixed by a stable sort. Letting the GPU hand out slots as
  they come is quicker and comes out differently each run.
- **States are kept** every 24 frames in `Cache/Simulations/`, by a key of
  all that moves particles and nothing that only colors them: a new
  gradient solves nothing again. 100,000 particles at 64 bytes are 6.4 MB
  a state, some 380 MB for a minute at 24 fps; the folder has a limit, as
  renders do.
- **A seek** starts from the state before. Where it would take longer than
  the viewer can wait, the last state is shown with a mark that it is
  being solved, and never kept or exported.
- **An export** solves it first, and then draws in any order.
- **On another Mac** a chaotic system may part from this one: GPUs may
  round differently, even with Metal's [safe math][mathmode]. On one Mac
  it is the same each time. **Keep with Project** stores the states in
  the package for handing on.

[mathmode]: https://developer.apple.com/documentation/metal/mtlcompileoptions/mathmode

### The art at every age

Drawing a stack for each of 10,000 particles is out of the question. So:

1. **What only moves or fades** at either end of the stack (Transform,
   Opacity) is taken out and given to each particle, exactly, as
   `StackFolding` folds it now. Most sprites have nothing left that
   changes with age, and are one picture.
2. **The rest is drawn at up to 64 ages** into the layers of a texture,
   the **sheet**, and a particle reads the nearest. At 256 pixels a side
   that is 43 MB with its mipmaps. Each layer is drawn by the compositor's
   own code at that age, and the sheet is kept until the sprite changes.
3. **Footage** is given by AVFoundation only at the frame being drawn, so
   at first every particle shows the same frame of it, as in a pattern.
   Later a sheet is read from its ProRes copy in the background, as
   Subject Mask's mattes are made.

### Drawing

States in, quads out: each frame, a compute pass fills the living
particles' places, sizes, turns, colors and sheet layers, and a render
pass draws them.

- **Order.** Particles are numbered by birth, so newest on top needs no
  sorting. Only depth does.
- **Over** lays them in the timeline's encoded values, as layers are.
  **Light** adds in linear light and makes its own alpha where there was
  nothing, as the [Light effects](effects-light.md) do, so sparks burn
  toward white in SDR and go past it in HDR.
- **Small ones** never go under a pixel: they fade instead, or snow far
  off would twinkle.
- **The viewer at Half** draws the same particles smaller, never fewer.
  A system that looked thinner while playing would be set too thick.
- **Large soft ones**, as smoke, cost by the pixels they cover and not
  their number. Warned about by what they cover together.

### In a scene

Every place, speed and force has three numbers inside from the start,
with depth hidden and zero until a system stands in a
[scene](3d-scenes.md) set to **Same Space**. There it gains depth in its
controls, and its particles face the camera, pass behind and in front of
cards, go out of focus and take the scene's shutter. Since the scene
orders its cards by splitting space, each particle falls in one of the
gaps between, and is drawn there, sorted within it. Models can be sprites
once scenes have them. In an ordinary timeline a system stays flat.

## The model

- `Timeline.particles: ParticleSetup?`, beside `pattern` and `scene`, one
  of them at most: seed, length, Loop, and the forces as `Effect`s of
  hidden kinds, as ripples are.
- `TimelineClip.emitter: Effect?`, of a pinned kind, only in a system,
  with its controls keyframed in the system's time. Bursts and curves
  over life are values of their own (`BurstList`, `LifeCurve`).
- A clip's stack there counts its keyframes by age. That is one
  substitution, where `ClipStack` works out the source time.
- `ParticleDraw` on `GroupDraw`, `@Boxed` as the pattern's is.
- `Model/Particles/` has births, the formula, loops and starters, with no
  drawing. `Rendering/Particles/` has the kernels, sheets and the
  simulation.
- Optional in the file, left out at their defaults; older apps refuse
  them by name. Scripts see `timeline.particles` and `clip.emitter`.
- **Render keys** hold the seed, emitters, forces and sprites. A system
  is never still, so nothing may hold one frame of it.

## Issues expected

- **Changing the rate renumbers** every particle born after, so they all
  become others at once while it is dragged. True of any such engine.
  Bursts are numbered apart, so that editing the rate leaves them be.
- **Retiming backwards** runs a worked-out system in reverse, as it
  should. A simulated one is solved forwards and read back.
- **A sprite that is itself a system**, or a pattern of systems, is
  allowed and multiplies. `NestingLimit` counts what is drawn: 200,000
  worked-out particles a system and 50,000 simulated (*targets*), past
  which it says so rather than grinding to a halt.
- **Waiting inside the compositor.** A simulation is solved on a queue of
  its own, never Swift's pool: a stage that waits on the pool's threads
  from within them is how [reads stalled for good](code-review-notes.md)
  (F159).
- **Random access has a price** in what motion is possible. The split
  into two kinds is honest about it, and most of the starters need only
  the first.
- **Flashing.** Sparks in bursts on beats can flash. The note other
  flashing looks have applies.

## Accessibility

Emitters and forces are elements with their settings read out, and
actions; direction, speed and spread move by keys. The curves over life
use the graph editor's keyboard path. Paths are described in words ("rises
120 pixels, falls out of the frame after 2 seconds"). With reduced motion
starters show a still, and the designer opens paused.

## Testing

- **Any order**: frame 200 drawn cold, after 0 to 199, backwards, and by
  two threads at once has the same bits. For both kinds.
- **The formula** against a numerical solution, as above, and the GPU's
  places against the processor's, within a hundredth of a pixel.
- **Loops**: the first frame and the one after the last have the same
  particles, at the same places within rounding.
- **Viewer and export** draw the same particles at every quality.
- **States**: a simulation solved through and one resumed from each kept
  state agree to the bit.
- **Color only** edits solve nothing again.
- **Budget**: `PARTICLE_BUDGET=1`, in release. *Target* on an M4 Pro at
  1080p: 10,000 sprites of 32 pixels in 3 ms, 100,000 in 8.

## Building it

Each step leaves the app working. Steps 1 to 5 are the first release.

1. **The render stage**, after its spike
   ([3d-scenes.md](3d-scenes.md#building-it), steps 0 and 1). The spike
   also draws 100,000 quads in both ways of blending.
2. **The model and the formula**, no drawing: births, life, motion,
   Gravity, Wind, Drag, loops, and their tests.
3. **Drawing**: sprites of one picture, over and light, in the viewer and
   exports, with the any-order tests and the budget. Nothing goes on
   until they pass.
4. **Systems in the project**: in the browser, placed, saved, pasted,
   edited as a plain timeline with settings in the inspector.
5. **The Particle Designer**: handles, Paths, One Particle, starters,
   Another, On Beats, Flutter and Turbulence.
6. **The sheet**: stacks that change with age; trails.
7. **Emitting from art**: paths, layers, text, patterns; Shatter and
   Gather.
8. **In a scene**, once scenes have cards and a camera.
9. **The simulated kind**: Attract, Vortex and Collide, then Flow and
   Flock.
10. **Footage at its own age.**

## To decide

Each has a proposal, taken unless the owner says otherwise:

1. **Is it an item of the project, or an effect on any clip?** An item,
   as a pattern is. Forces and emitters need to be shared and a designer
   needs a place. An effect would be quicker to reach, which New Particle
   System from Clips makes up for.
2. **Is the simulated kind wanted in the first release?** No. It brings
   the cache, the waiting and the differences between Macs, for four
   forces.
3. **Is Loop on for a new system?** Yes, as patterns loop.

## Not in this plan

- Fluids, cloth and ropes.
- Particles that strike one another, but for keeping apart in a flock.
- Python that moves particles: [it is never in the render
  path](python-scripting.md#the-idea-expressions-write-keyframes).
  Expressions drive emitters and forces through keyframes, as any
  control.
- A graph of nodes to wire up. Lists of emitters and forces first.
