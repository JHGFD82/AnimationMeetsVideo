# Accessibility

Status: **implemented (core)**: VoiceOver across the timeline, inspector,
viewer and browser; keyboard access to the playhead and clips; text
contrast to WCAG AA; reduced motion. What remains is listed at the end.

The editor is mostly custom drawing and drag gestures, which VoiceOver and
the keyboard can't reach on their own. This document says how each part is
made reachable, and the rules new UI should follow so it stays that way.

## Keyboard

### Where the keys go

The editor's panels (browser, viewer, inspector and effects, timeline,
Effects Library) take turns being the **active panel**: the one last
clicked in, whatever the click did (`ActivePanel`, watched by
`ActivePanelMonitor` without taking the click). It wears a light border,
and what is selected in it is outlined in the accent while selections in
the other panels turn grey, as the Mac draws a list that doesn't have the
keyboard (`selectedRow`, reading `isInActivePanel`). Tab going to a
control or list in another panel makes that one active, and so does
dropping something on the timeline or the effects panel. Hiding the active
panel makes the timeline active.

**The keys and the Edit menu are the active panel's**, so they never act
on a selection greyed out in another:

- **The timeline or the viewer**: every key in the table below.
- **The inspector and the effects panel**: their own, and those that ease
  the keyframes at the playhead. In the effects panel ↑ and ↓ go through
  the rows on screen (⇧ picks those between too), → opens the effect
  picked or goes into it, and ← goes out to it or closes it
  (`EffectsPanelState.step`); with keyframes picked in its lanes ← and →
  move those. The playhead stays where it is.
- **The browser**: its lists' own, the arrows among them. A click on its
  tabs or bars gives the keyboard to the list (`listFocus`). The list
  keeps SwiftUI's focus while another panel is worked in, so its handlers
  ask `ActivePanel.hasKeys` first.
- **The clip bin**, while its drawer is open: ←, →, Home and End, E, ⌫, ⌘A
  and Esc, on its clips ([clip-bin.md](clip-bin.md)).
- **The Effects Library**: none of its own yet.
- **Everywhere**: Space, J, K and L, which play, ⇧E, which shows and
  hides the effects panel, and the menus' ⌘ shortcuts, except the
  Clip and Playback menus' that edit or move the playhead (⌘B, ⇧⌘B, ⌥F,
  ⇧⌘M, and F9 where it isn't the panel's), which say to click the
  timeline first (`fromTimeline`).

`TimelineView.takes` and `EditCommands.parts` say which. A selected effect is
outlined whole, its controls with it, as that is what Delete and Copy
take; a selected control is outlined alone.

The timeline's keys are handled by `TimelineView.handleKey` and listed in
the menus, mostly **Playback**, **Clip** and **Timeline**
([menu-bar.md](menu-bar.md)). The menus show a key without Command but
don't take it (`MenuKey`), since a menu shortcut would take it from a text
field; ⌘B, ⇧⌘B and ⇧⌘M are real shortcuts. The keys are left alone while text is being typed, and the
arrow, Home and End keys also while a list or other control that uses
them has the keyboard in the active panel (a slider, a menu, which
opens on ↑ and ↓): a button or checkbox left with the keyboard passes
them on to the playhead (`TimelineView.keepsArrowKeys`). So the editor's
outer rails hold no menus that would keep them: the export's format and
sound are picked in a window of their own (`ExportWindow`, from the
header's Export… or ⌘E), which has the keys only while it is in front.

A one-line field that starts being edited has its whole value selected,
however editing starts (a click on the field, a click on a value or
name that opens one, Tab, Rename), so typing replaces the value as
renaming a file in the Finder does. The first click on a field still
being edited (focused when its sheet or panel opened, or by Tab)
selects its whole value too; later clicks in it place the caret, until
the field is left and come back to. A click that slips a few points
counts as a click, not a drag, and a double-click on a value that opens
a field selects all of it, its sign included. One observer installed at
launch does this for every field (`FieldTextSelection`); text views of
several lines are left alone.

A press anywhere outside the text being edited ends the edit before the
press is handled, so the field commits and the keys go back to the app,
even when what was clicked (the timeline, the viewer, a waveform, a
graph) doesn't take focus. This covers fields and text views alike, a
Text layer's words included, which keep their selection. One monitor
installed at launch does it for every window (`TextEditEnding`); no
field needs its own. A value (`NumericField`) also sees for itself that it
has the keyboard and is all selected once it has opened
(`OpenedFieldFocus`), and only one is open at a time (`OpenValueField`):
one the keyboard never went to had no focus to lose, and stayed open.
The I-beam goes with the field: one closing under the pointer left it over
the whole window, as the system keeps a cursor until another is set, so a
second monitor (`StrayCursor`) puts the arrow back wherever an I-beam is
over no text. A view with a cursor of its own uses `hoverCursor`, which
does the same as the view goes away, rather than setting one in `onHover`.

A drawn view that takes keys itself while focused (a tone graph's
arrows, Tab, Delete and +; Levels' sliders; an EQ graph's arrows and Tab) claims them
with `claimsKeys`, and every panel's key monitor (`KeyPressMonitor`, by
the rules all monitors share in `EventMonitorView`) leaves those keys to
it while it has the keyboard, so Delete removes the picked curve point
rather than the effect or the clip, and the arrows move it rather than
the playhead. Keys it doesn't claim, and any with Command, still reach
the panels, and a press anywhere outside the view lets its focus go. A
new focusable view that uses `onKeyPress` claims its keys the same way.

**Help > Keyboard Shortcuts** (⌘/, `KeyboardShortcutsView`) lists these
with the Clips list's keys and the File menu's shortcuts in one window;
keep it in step with this table. VoiceOver reads each row's keys by
name ("Shift Command B", "Equals, Minus"; `spokenKeys`), since it reads
the glyphs badly or not at all; a new glyph needs a name there.

| Keys | Does |
| --- | --- |
| Space | Play or pause |
| J / K / L | Play backward, stop, play forward, as in Final Cut Pro, Premiere and Resolve; J or L again while playing that way plays twice as fast, up to eight times, and the other way turns around at normal speed. Backward and faster than normal only where the timeline's player allows; backward play doesn't loop (also Playback > Play Backward, Stop and Play Forward). While the browser skims a clip, they play that instead, as Space does, and with the browser active they play the clip last clicked or stepped to there ([browser.md](browser.md), "Skimming") |
| ← / → | Step the playhead a frame; ten with Shift |
| ↑ / ↓ | Go to the previous or next edit (any clip's start or end, or the end of the timeline) |
| Home / End | Go to the start or the end |
| C | Loop playback over the loop region, on or off; with no region, make one over the selected clips, else the whole timeline (also Playback > Loop Playback) |
| [ / ] | Move the loop region's start or end to the playhead; with no region, make one from the playhead to the end, or from the start to the playhead (also Playback > Set Loop Start and End to Playhead). The Motion Designer and the graph panels take C, [ and ] too. With the Subject Mask brush picked and the viewer the active panel, they make the brush smaller or larger instead (`SubjectBrushOverlay.takesSizeKeys`); with any other panel active they stay the loop's. Trace takes them the same way for its reach (`TraceOverlay`) |
| ⌘B | Split the selected clip (or the clips picked together) at the playhead; with nothing selected, every clip the playhead is in |
| ⇧⌘B | Split every clip the playhead is in, on every layer |
| , / . | Nudge the selected clip or section, or all that are picked together, a frame earlier or later; ten with Shift |
| M | Put a marker at the playhead on the selected clips or section, or on the timeline with nothing selected; again to take it away |
| ⇧M / ⇧⌘M | Go to the next marker, or the one before |
| ⌥, / ⌥. | Move the marker at the playhead a frame, the playhead with it; ten with Shift (with the Trim, Retime and Loop tools these are the tool's) |
| ⌥↑ / ⌥↓ | Move the selected clips up or down a layer together, keeping their times, and past the last onto a new layer: the keyboard path for dragging clips across layers and past them. VoiceOver's actions on a clip do it too |
| , / . and ⌥, / ⌥. | With the retime tool, retime the selected clip instead: its end a frame earlier or later, with Option its start; ten with Shift. The keyboard path for the retime tool's drags |
| , / . and ⌥, / ⌥. | With the loop tool, repeat the selected clip further or less far instead: its end a frame earlier or later, with Option its start; ten with Shift. The keyboard path for the loop tool's drags |
| [ / ] / \\ | With the trim tool, pick the end of the clip before the cut nearest the playhead, the start of the one after it, or both (announced). Then , / . ripple or roll it a frame; ten with Shift |
| , / . and ⌥, / ⌥. | With the trim tool and no cut picked, slip the selected clip a frame, or with Option slide it; ten with Shift. With the row above, the keyboard path for the trim tool's drags; VoiceOver has them as actions on a clip while the tool is out |
| Delete | Delete the selected loop region, section, layer, transition, clip, or the clips picked together |
| Escape | Select nothing (no clip, layer, section, loop region or lasso); not during a value drag, a drag in the tracks (a clip, lasso, section, keyframe, transition side, music point, mark of singing or layer header), or a drag on an EQ or tone graph, a curve's edge slider or a Keyframing range handle, which it cancels |
| ⌘A | Pick every clip of the timeline together, for Cut, Copy, Duplicate, Delete, the nudge keys and Put Selection in New Timeline (a lasso, Command-click and Shift-click pick some with the pointer; a clip's VoiceOver actions Add to selection and Remove from selection do it one clip at a time, and Move selection one frame earlier or later moves them) |
| ⌘X / ⌘C / ⌘V / ⌘D | Cut, copy, paste at the playhead, or duplicate the selected clip, or all the clips picked together (or the selected effect in the effects panel); also in the Edit menu |
| A / B / T / R / O | Arrow, blade, trim, retime and loop tools; Y is trim too. Held, a key picks its tool only until it is let go |
| N | Snapping on or off |
| = / − / \\ | Zoom in, zoom out, fit the timeline to the window |
| ⇧L | Show or hide volume rows (position, scale, rotation and opacity are in the effects panel) |
| V | Turn the selected clips off, or on again |
| ⇧E | Show the selected clip's effects |
| ⇧F | Show the selected clip's footage in the browser's Assets tab |
| F9 | Easy ease the keyframes at the playhead; Shift for ease in, ⌘⇧ for ease out |
| ⌃⌥H | Hold the keyframes at the playhead |
| H | Show or hide handles in the viewer on the selected clip (also View > Show Handles) |
| ← → ↑ ↓, Delete | On a guide clicked in the viewer, or made in View > Guides: move it (10 pixels with ⇧, a tenth with ⌥), remove it |
| ⌘] / ⌘[ | In the Shape Designer, bring the shapes picked forward or send them backward; with ⇧ to the front or the back (Shape menu) |
| ⌘G / ⇧⌘G | In the Shape Designer, group the shapes picked, or ungroup them (Shape menu) |
| J K L, Home / End, ← / → | In a designer: play, go to the clip's ends, and with the viewer active step the playhead, within the clip (`DesignerKeys`) |
| ⌘+ / ⌘− / ⌘0 / ⇧⌘0 | Zoom the viewer in, out, to fit, or center its frame (View menu; ⌘= zooms in too) |
| P | Pick the pen in the viewer; P again picks the arrow (see [pen-tool.md](pen-tool.md)) |

The viewer's handles take keys of their own once the viewer is clicked
while they show (see [viewer-handles.md](viewer-handles.md#keys)): Tab
and ⇧Tab pick what the arrows change (Position, Scale, Rotation, Anchor,
Opacity), and the arrows nudge it, ten with Shift and a tenth with
Option. Escape gives the keys back to the timeline. They are claimed
(`claimsKeys`) only meanwhile, so the arrows step the playhead
everywhere else.

Scripts and expressions (see [python-scripting.md](python-scripting.md#accessibility))
have these, with every command in the Scripts menu or a labeled button:

| Keys | Does |
| --- | --- |
| ⌥⌘Y | Open the Python Console |
| Return / ↑ / ↓ | Console: run the line; an earlier or later line typed |
| ⌘Return | Expression editor: apply the code, which also allows it on this Mac |
| Escape | Expression editor: put back the applied code. A script running (its sheet) or a console line: stop it |
| ⌘. | Stop a script or console line running |

The console's output is a system text view, read by character, word or
line and selectable across entries, and what each line gave is
announced. Only errors are in the error tone, and a problem the app
reports starts with "Error:"; text printed to stderr is in the primary
tone, as red alone would call it an error; an expression's error is announced when it appears and is
the last line of its editor's value.

The motion designer has keys of its own for everything its drags do
(markers and clips a frame at a time, M, L, E, C, [ and ] for the loop,
Delete);
see
[motion-designer.md](motion-designer.md#the-panel).

The Tape Scrubber (a viewer tool, also in View > Viewer Tool) runs the sound like
tape, with its dial focused, while the Left or Right Arrow key is held,
at four times normal speed with Shift; its dial is one element whose
adjust action plays half a second either way.

Moving the playhead from the keyboard pauses playback, and scrolls the
playhead to the middle of the view when it lands out of view.

## VoiceOver

### Timeline

- **Layers.** Each layer's clip row is a group named as the timeline shows
  the layer, holding its clips in view or nearly (and the selected one,
  wherever it is): a row doesn't build the clips scrolled far out of view
  sideways, so scroll the timeline, or move the playhead, to reach those.
  Nor does it those of a layer scrolled far out of view up or down, except
  while VoiceOver is on.
- **Clips out of view.** The bars along an area's edges are one element an
  edge, saying how many clips are on layers out of view past it, with an
  action to go to each of the ten nearest. From the keyboard, Playback >
  Go To goes to the one at the playhead.
- **Clips** read as their name and kind ("Interview, video clip"), then
  where they start and how long they are in the timeline's timecode,
  their transitions, how many times a looped one plays, and whether they
  carry their own sound. Pressing a clip selects it, so Delete, ⌘B and
  the nudge keys act on it. Its actions move it a frame earlier or
  later, trim either end by a frame, retime either end by a frame (as
  the retime tool's drag does), loop it once more or fewer or by a frame
  at either end (as the loop tool's does), make a looped one's iterations
  a frame longer or shorter (as dragging a loop point does; the effects
  panel's Iteration field, in its Time rows, is the keyboard's way),
  break a loop apart or
  remove it, remove its transitions and
  detach its audio, by the same rules as dragging.
- **The ruler** is the playhead: its value is the playhead's timecode,
  and adjusting it (VO-Up and VO-Down) steps a frame.
- **Area titles** are headings ("Sound area, 2 layers").
- **Layer headers** are groups named "Layer 2, Music 1", holding their
  toggles. Pressing one selects the layer; its actions move it up or
  down, rename it and delete it.
- **Sections** read their name and span; pressing selects, and actions
  rename, choose a color (the Mac's color picker, which has its own
  swatches), use the default color, have it or all of them follow the
  music, add it to what is selected or take it out, and delete. The
  nudge keys move those selected. The value says when one follows the music. Clips and the loop
  region have Choose color… and Use default color too, rather than an
  action per swatch.
- **Layer headers** also have Choose color for its clips…, Use default
  color for its clips, and Clear layer. A masked layer's icon is a menu
  that reads what masks it and how ("Masked by Video 1, the layer above
  (Luma)"), a mask layer's what it masks; Mask by the layer above and
  Remove mask are among the header's actions.
- **Markers** on the ruler and in sections are elements, named by their
  name or "Marker", with their time as the value and actions to go to
  them, move them a frame, rename and delete them. A clip is one element,
  so its markers are read in its value and have the same actions among
  the clip's.
- **The loop bar** is a group named "Loop". The region in it reads "Loop
  region" and whether it is on, with its span ("On, from 00:00:04:00 to
  00:00:08:00"); pressing selects it, for Delete, and its actions turn
  it on or off, move either end or the whole region a frame earlier or
  later and delete it. C and the Playback menu turn it on or off
  without the bar, which is announced ("Loop on"). The header's "Loop
  row" toggle shows or hides the bar, turning the loop on or off with
  it.
- **Keyframes** read their time and ease; pressing moves the playhead to
  one, and actions apply an ease or delete it.
- **Double-clicks** that open designers ([timeline.md](timeline.md#double-clicking-a-clip))
  all have an action or a menu item that does the same.
- **Joined transitions** read their kind, length and curve; pressing
  selects, and actions open its designer or the footage, set a curve or remove it.
- **Property values** in the rows and the inspector read as what they are
  ("Position X") and their value; pressing one opens it for typing
  (`NumericField`'s `accessibilityName`).

### Viewer handles

- **The handles** are a group named "Handles of *clip name*", holding an
  adjustable element for each thing a drag changes: Position X, Position
  Y, Scale, Rotation, Anchor X, Anchor Y and Opacity, with the number as
  its value ("120 pixels", "150 percent"). Increment and decrement are
  the arrow keys' nudges; named actions take ten-fold steps (Move 10
  pixels left, Turn 15 degrees clockwise…) and Reset; the anchor's also
  move it to the box's center, corners and edge middles, keeping the
  picture still. With an effect selected that has point controls, the
  group holds each point's X and Y instead ("Center X, 120 pixels"),
  and Tab picks among the points. A Box or Ellipse Mask has Center X and
  Y and Anchor X and Y, in percent, the anchor with the same moves to the
  mask's corners, edge middles and center, keeping the mask still.
- **A pattern's ripple** open in the Pattern Designer has Ripple Point X
  and Y, Ripple Length and, for straight waves, Ripple Angle in the same
  group. The badge over a picture without its ripple has a Show Ripple
  button.
- **The loupe** a held press opens is decoration, as the readout is;
  the arrow keys' Option steps are the keyboard's way to the same
  fineness.
- **Scrolling** the group (VoiceOver's scroll actions) moves the picture
  half a well that way; ⌘+, ⌘−, ⌘0 and ⇧⌘0 zoom and center it.
- **Show Handles** in the viewer's rail is a toggle with an on or off
  value; the Center and Fit chips are buttons, Fit's value the zoom.
- **The external display**, synced, has the same canvas and elements
  over its picture, and the viewer's controls in its bar, which hides
  until the pointer is at its edge but stays while VoiceOver is on; the
  zoom keys and Space work there too, since the canvas takes them itself.

### The pen

See [pen-tool.md](pen-tool.md#accessibility). Once the viewer is
clicked with the pen picked, it takes Return (end the path; a mask is
closed), Escape (cancel the path being drawn, or with nothing drawn
put the arrow back), ⌘Return (add a point after the picked one, or the
first at the middle of the frame), ⌥Return (make the picked point
linear or ease), ⇧Return (in a pattern, place the match of a point on
the cell's edge on its other edge), ⌫ (remove the picked points, or the last while
drawing), ⌘A (pick every point), Tab and ⇧Tab (pick a point) and the
arrows (nudge the picked points). With the arrow and a Path or Path
Mask selected, ⌘A picks every point too, while the viewer has the
keys. Space
held is the hand and never plays while the pen is picked, except that a
control with the keyboard keeps Space to press it.

- **Each point** is an adjustable element ("Point 3, X, ease"), across
  and down, with actions Add Point After, Remove Point, Make Linear or
  Make Ease, and Close Path or Open Path; with the arrow, also Add to
  Picked Points (or Remove from Picked Points) and Pick All Points,
  VoiceOver's ⌘-click. A point joined to another also has Release Join,
  and Unlink Handles or Link Handles. The pen itself is a group named
  "Pen" with End Path, Cancel Path, Add Point and Pick All Points, and
  while a point on the cell's edge has none across from it, Add Matching
  Point on the Other Edge.
- **A Subject Mask's Fix Point** is an adjustable element like any
  point, with actions Remove Area, Add Area, Add Object, and
  Brush Out and Brush In at Fix Point: the keys' way to a click on its
  footage, and to the brush, as a dab its size there. The effect's
  section in the panel has the same as buttons, Paint in Viewer, and
  its hard frames as buttons named "Go to" and the frame's timecode,
  with whether it was repaired or is unsure (see
  [subject-mask.md](subject-mask.md#click-to-fix)).
- **The Mask Designer** opens from "Open in mask designer" on a clip, or
  the button in the Combined Mask's rows. Its stepping buttons say what
  they go to, and Redraw, Only Here and a step with no drawing left are
  announced. The strip under them is a group named "Drawings", each a
  button whose value says how long it is held and whether the picked part
  has a shape of its own there; the stepping buttons are the keys' way
  along it. Command-Return and Command-Period close it.
- **The Text Designer** opens from "Open in text designer" on a clip. In
  its chart Start, End and Pattern are adjustable elements, a letter at a
  time, whose values say the letter they are at; focused, it takes the
  arrows and Tab. The handles on the letters are the viewer's, with its
  arrow keys, and a motion's tile says what it does as its hint.
- **The Shape Designer** opens from "Open in shape designer" on a clip.
  Each shape in its list is an element whose value says how it is joined
  and whether it is hidden, with actions Add to Selection, the four that
  arrange it, Duplicate, Rename and Delete; focused, the list takes the
  arrows, with Option to reorder (the path for dragging a row). Its Combine
  choice and eye are controls of their own. The buttons for points, in the
  Points pop-over, act on those picked in the viewer, and
  Round All Corners on every one with none picked.
- **The Waveform Designer** opens from "Open in waveform designer" on a
  clip. On its charts Lowest Frequency, Highest Frequency, Floor, Attack,
  Release and Peak Hold are adjustable elements with their values; focused,
  each chart takes the arrows and Tab. A graph's tile says whether it is
  the one set, and every tile what it does as its hint.
- **The Color Designer** opens from "Open in color designer" on a clip. Its
  scope is an element whose value says how dark and bright the picture is
  and which color it leans to. Each wheel is an element whose value says
  which way it leans, with actions More Red, More Green, More Blue and No
  Lean; focused, it takes the arrows and Delete. The eyedropper takes the
  focus over the picture: the arrows move it, Return takes the color and
  Escape gives up.
- **The Transition Designer** opens from "Open in transition designer" on a
  clip or a joined transition. Each kind's tile is a button named after it,
  selected when it is the one there. The curve's points and handles are
  adjustable elements whose values say how far through they are and how
  much of the clip shows, with actions Earlier, Later, Add a point after it
  and Remove point; focused, the chart takes the arrows, Tab, Return and
  Delete. The center is an element over the picture with its place as its
  value and actions to move it. With reduced motion, tiles don't play.
- **Marquee** and **Lasso** are elements over the picture named after the
  tool, with a hint. Without a drag, Return or "Add Rectangle in the
  Middle" adds a marquee, moved and sized by the arrows through its
  handles; a lasso is the pen's keys (`MaskDrawingOverlay`).
- **The Shape tool** is an element named after the shape it draws, with a
  hint. Without a drag, Return or "Add Rectangle in the Middle" adds one,
  moved and sized by the arrows through its handles, and what was drawn is
  announced with its size (`ShapeDrawingOverlay`).
- **Trace** is an element named "Trace" over the picture that says
  whether an outline is waiting, with actions Use Outline, Let Outline
  Go, Snap Mask to Lines and Find on Next Drawing. Snap Mask to Lines is
  the way to a trace without a drag, from a mask drawn with the pen's
  keys, and is an action of the pen and a button in the Tool Options and
  the effects panel's menus too; what is found is announced, as is how
  much of a mask was snapped.
- **The brush** is an element named "Subject Mask Brush" over the
  picture, adjustable for its size (as [ and ]), with actions Brush Out
  and Brush In at Fix Point; the size slider beside the tools in the
  rail is labelled "Brush Size". With the arrow tool the arrow keys
  move the Fix Point, so a stroke's dabs can be laid from the keys
  (see [subject-mask.md](subject-mask.md#the-brush)).
- **The chip** saying a Path or Path Mask waits for its path is read
  once as it appears; a refusal ("Select a clip to mask.") is read too.
- **Show Matches** (the pen's Tool Options) has its drag on [ and ], and
  on each point the actions Match with Previous Point and Match with Next
  Point; the point's hint says where it comes from, and the words shown
  where there are no matches are read.
- **The tool picker** in the viewer's rail is labelled "Viewer Tool"
  with Arrow and Pen; beside it while the pen is picked, "New Path"
  (Shape or Mask) and the "Path Color" well with its color's name.
- **The Path row's** Draw with Pen or Edit with Pen button names the
  row it is on. The pen's lines, points and preview are decorative.

### Effects panel lanes

- **Keyframes** in the lanes read their time and ease, and whether they
  are picked and at the playhead. Pressing one picks it and moves the
  playhead to it; its actions add it to or remove it from what is picked,
  move it (with the others picked) a frame earlier or later, ease it and
  delete it. ⌘A picks every keyframe, ← → move the picked ones, Delete
  deletes them and Escape lets go (see [effects.md](effects.md#keyframes-in-the-panel)).
- **Effect and control rows** read as selected while picked and have Add
  to selection or Remove from selection, as Command-click.

### Keyframe graph editor

- **The graph** reads as its parameter and keyframe count, and holds an
  element per keyframe ("Keyframe at 00:00:02:00, X 400 px, Y 60 px").
  Pressing one selects it; adjusting it moves it a frame; its actions are
  Add to selection (or Remove from selection), the ease presets, a frame
  earlier or later, raise or lower its value, and Delete. The arrow keys
  then move every keyframe picked. The graph's own action adds a keyframe
  at the playhead.
- **The time row** over the graph reads as Playhead, with its timecode;
  adjusting it moves the playhead a frame. Clicked, ← → move the playhead
  a frame (ten with Shift), and it is outlined in the accent while it has
  the keys.
- **Add keyframe at playhead** and the ruler remain available before any
  keyframes exist. **Ease** offers presets; **Handles…** for a single
  keyframe opens native sliders for reach and text fields for speed,
  with a checkbox to add or remove each side independently. Held
  stretches and sides with no neighbor explain why no handle is available.
  **Templates…** opens the ease templates as buttons, which Tab and the
  arrow keys go between ([ease-templates.md](ease-templates.md)); on a
  lane's keyframe the action "Choose an ease template" opens them. A
  menu's **Ease Templates…** opens the same popover.
- **The loop bar** under the time row reads as the timeline's does
  (see Timeline above): its region is pressed to select it, and its
  actions turn it on or off, move either end or the whole region a
  frame and delete it; on an empty bar, Create loop region. C turns the
  loop on or off in a panel, [ and ] move its ends to the playhead, and
  Delete deletes the region while it is selected (Escape lets go of it).
- Its **keys** (arrows, Delete, Escape, C, [ and ]) are listed in
  [layer-transforms.md](layer-transforms.md#graph-editor).
- The component chips, zoom sliders and Fit button read as controls. In a
  linked panel each graph's name is a button that has the panel's presets
  act on that graph, and reads as selected while they do.

### Elsewhere

- The **viewer** reads as an image whose value is the playhead's timecode.
- The **audio meter** reads each channel's level in decibels, and its clip
  lamps as a button that clears them.
- **Browser scenes** read as one line each (number, whether a hand-set
  boundary starts it, start and length), without their thumbnails.
- **Browser headings** (a video's, a series', a season's) read as
  headings saying whether what is under them is shown or hidden, with an
  action for it; Left and Right do the same with the keyboard (see
  [browser.md](browser.md), "Keyboard and VoiceOver").
- **The clip bin** (see [clip-bin.md](clip-bin.md)): each clip reads its
  name, season, episode and length, and has Play (for the pointer resting
  on it), Add to Timeline, Remove from Clip Bin and Show in Assets.
  A browser clip's Add to Clip Bin is the path for dragging one in. The
  bar above the timeline is a button that opens and closes the bin, and
  adjusts the timeline's height; the bin's own grip adjusts its height, or
  takes ↑ and ↓ once focused.
- **File info** (see [file-info.md](file-info.md)): a browser file reads
  its season, episode and order after its name and has an Edit Info
  action, the keyboard path to its labelled info button; on a file
  selected with others of other files, it opens the editor for all of
  them. A series' or season's heading is one
  header button read with its file count ("Show, 3 files"), which
  selects its files, with an Edit Info action for them all. The series
  list beside the Series field is a labelled pull-down.
- **Keywords** (see [keywords.md](keywords.md)): a browser clip reads
  its keywords after its name and has an Edit Keywords action; the
  keyword list's rows read their name and count, filter when pressed,
  and have Add to Selected Clips (the keyboard path for dragging one
  onto a clip), Rename Keyword, Remove from All Clips and Delete Keyword
  as actions; ⌘K opens the keyword editor. A
  keyword's color is decoration: its name is always beside it.
- **A video's frame rate** is given to the open timeline by a Change Open
  Timeline action on its clips and heading; the menu offers the other
  timelines. A timeline already at the rate is said to be.
- **Openings and endings** (see [credits.md](credits.md)): a video's
  scenes have Mark as Opening and Mark as Ending actions, which join the
  last sequence the series has (the menu begins another). An OP or ED
  heading reads its kind, the episodes that have it and the one it is
  from, with Select All Scenes, Show or Hide Scenes, Add to Timeline,
  Find in Other Episodes and Remove Mark as actions; a scene under one
  has Not Part of Opening or Ending. The sheet of those found is a list
  with a checkbox for each, read with its episode, times and what
  differs, its frames being decoration; Space ticks the rows selected,
  and Tick All and Untick All are buttons. An episode's heading says
  which are listed apart.
- **Shapes in the Assets tab** are buttons, named and saying where each is
  used. Return adds the focused one to the timeline, or to the design while
  the Shape Designer is open, as a double-click does; adding is a VoiceOver
  action too, as are opening in the designer, Duplicate, Find All and
  Delete, which Delete does as well. **Patterns** there have the same, with
  Rename; each type's title is a heading.
- **Generators** (the browser's text and shape tiles) read their name;
  their default action makes one at the playhead and opens its designer
  (Shape offers which, and has an action for each), and an action adds
  one to the selected text or shape clip, as dragging would.
- **Group titles** in the inspector and in sheets are headings.
- **Icon-only buttons** have labels, and toggles say whether they are on.
  The keyframe buttons shared by property rows (`KeyframeControls.swift`)
  have 18-point targets.

## Contrast

Text tones keep at least 4.5:1 contrast (WCAG AA for small text) on every
surface from `well` to `overlay` (`Design.textPrimary`, `textSecondary`,
`textTertiary`). `textTertiary` falls a little short on the `floating`
sheet surface, so sheets use `textSecondary` for their notes. Colour never
carries meaning alone: clip kinds also differ by icon and name, and
render states by position on the ruler strip.

The art behind a designer ([designer-backdrops.md](designer-backdrops.md))
is dimmed so `textTertiary` keeps 4.5:1 on its brightest part, which
`DesignerBackdropTests` checks, and goes with "Increase contrast" on.

A bar with a color the person gave it (a clip, a section, the loop
region) has its name and glyphs in white or black, whichever stands out
more from its fill as drawn where the label sits (`Design.ink`): the
better of the two reaches 4.5:1 on any color, plain, selected or turned
off ([bar-colors.md](bar-colors.md#ink)). A bar without one keeps
`textOnColor`. A bar's color is never read out: it is decoration the
person chose, and the bar's label already says what it is.

## Reduced motion

With "Reduce motion" on, every animation the editor runs is skipped and
the change happens at once (`Design.Motion.respecting`,
`editorAnimation`), including the confirmation flash on edited clips and
the snap line's arrival.

So are the moves that show where something went
([interface-motion.md](interface-motion.md)), which can also be turned
off alone in Settings, under Layout. What moves is a picture: VoiceOver,
clicks and keys have the interface as it is after the change from the
moment it is made.

## Rules for new UI

- A view drawn with shapes or a `Canvas`, or operated by a gesture, needs
  an accessibility element: a label saying what it is, a value saying its
  state, and the gesture's result as its default action or a named one.
- Context menu commands on such a view are also its accessibility
  actions, since VoiceOver can't reach a menu on an element it ignores.
- Icon-only buttons get an `accessibilityLabel`; toggles an
  `accessibilityValue` of on or off.
- A control whose words don't say what it does gets `.help`, a sentence
  that says it and its key if it has one: a symbol always, and a button,
  switch or menu outside a sheet with a `SheetNote`. The help shows after
  0.35 s (`ToolTipDelay`), not AppKit's 1.5 s, unless the person has set a
  delay of their own.
- Anything a drag can do needs a keyboard or menu path too, at least one
  step at a time.
- Use `Design` text tones, not new greys, so contrast holds: 4.5:1 for
  text, checked against what is really under it. Text on a clip's fill is
  `textOnColor` at 90% or more (`Design.clipFill` is shaded when
  selected so it holds); a filled button takes `.tint(Design.accentFill)`,
  since white on the accent itself is 3.2:1.
- Decoration drawn over a control (a bevel, rim, groove or selection outline)
  is `.decorative()`: no hit testing, so an edge's clicks and drags reach
  the control, and hidden from VoiceOver. `Groove` already is.
- In a sheet, a `SheetRow`'s label is only seen. Each control in the row
  names itself (its own label, hidden with `.labelsHidden()`, or an
  `accessibilityLabel`) and a `SheetNote` it depends on is also its
  `accessibilityHint`. A `SheetCallout` reads as its severity and message
  ("Warning: …"); the sheet's title is a header.
- Animate through `editorAnimation` or check `Design.Motion.isReduced`.
- Don't refuse with a beep alone: say why with
  `RefusalNotice.shared.tell`, in a sentence that names what stood in the
  way and what to do instead. The note shows over the editor in front and
  VoiceOver reads it. Where an edit may already have been refused for a
  sharper reason (a clip open in the Motion Designer), use
  `tellUnlessJustTold`.
- Don't select a field's text by hand when it starts being edited;
  `FieldTextSelection` already selects all of it.

## Not implemented yet

- **Moving a clip to another layer** without a pointer. Layers can be
  reordered by their actions, but a clip can't change layers.
- **Applying transitions** from the panel without a pointer: tiles are
  dragged onto clips, with no action to apply one to the selected clip.
- **Sections' edges and volume-row keyframes** in the timeline can't be
  moved from the keyboard: a section can be nudged but not resized, and
  volume-row keyframes only eased and deleted.
  Keyframes in the effects panel's lanes and the graph editor can be
  moved a frame at a time.
- **Times read as timecode**, which can be wordy ("00:00:05:12"); a choice
  of seconds may read better.
- **Announcements**: VoiceOver isn't told when a timeline edit lands (a
  split, a nudge refused at a neighbor), so the result must be found by
  reading. Edits and commands refused outright are announced: their
  `RefusalNotice` note is read out as it appears.
- **Dialogs and alerts** use standard controls and should work, but have
  not been checked with VoiceOver.
- Nothing here has been tested with VoiceOver on a real machine yet; the
  labels and actions were written from the code.
