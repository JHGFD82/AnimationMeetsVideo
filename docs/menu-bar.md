# The menu bar

Built. What is in each menu, which menus and items come and go, and how
keys are shown. The code is a file a menu in `UI/Editor/*Commands.swift`,
put together in `AnimationMeetsVideoApp.commands`.

## The menus

| Menu | Sections |
| --- | --- |
| **File** (`ProjectCommands`, `FileCommands`) | New, Open, Open Recent, Open Backup; New Effect Package; Save; Project Settings; Close; Import Media and Add Beat Matched Songs; Export |
| **Edit** (`EditCommands`) | Undo; Cut, Copy, Paste, Paste Effects, Paste as New Pattern; Duplicate, Delete, Select All |
| **View** (`ViewCommands`) | Handles, guides and the viewer's tools; the viewer's zoom; Timeline Zoom and Timeline Rows; the browser's tabs, inspector, Clip Bin, effects, Effects Library, Audio Meter, Reset Panel Layout |
| **Playback** (`PlaybackCommands`) | Play, backward, stop, forward; *Loop Region*; *Playhead* (Step, Go To, which has the clips out of view too); *While Moving* (Skimming, Scrub Audio, Follow Playhead) |
| **Clip** (`ClipCommands`) | *At Playhead*: the splits, Add Freeze Frame, Ease Keyframes. *Selection*: off or on, mute, color, move. *Time*: speed, frame blending, shutter, the loop. *Sound*. Put in New Timeline, Show in Assets |
| **Asset** (`AssetMenuItems`) | In Clip's place while the browser is the active panel with its Assets tab: what the right-click menu of the footage picked has |
| **Timeline** (`TimelineCommands`) | *Add at Playhead*: New Layer, Record Audio. *Markers*. *Editing*: the tools, Snapping. Render Now |
| **Design** (`DesignMenuItems`) | *Motion and Music*, *Picture* and *Patterns*: every designer, on what is selected |
| **Pattern** (`PatternMenuItems`) | In Design's place while the window in front has the Pattern Designer open: what its bar does |
| **Mask**, **Text**, **Motion**… (`DesignerMenuItems`) | In place of Clip, Timeline and Design while a designer's card is over the window in front, named for it: Loop Clip, Go to Clip Start and End, Show Beats, Done, Cancel. **Shape** has first *Arrange*, Hide, *Group*, *Combine* and *Path* (`ShapeMenuItems`) |
| **Scripts** (`ScriptCommands`) | *Project Scripts*; *Script Files*, with Run Recent; expressions and the console |

A related set of items has a heading (`Section` with a name). One choice
among several, and what is rarely used together, is a submenu. View has
dividers alone: a `Section` brings a separator before and after it, macOS
drew the doubled ones in that menu only, and the timeline's items are told
from the viewer's by their submenus' names.

## What comes and goes

- **Menus.** Playback, Clip, Timeline, Design and Scripts, and the
  editor's part of View, are there only while a project is open in some
  window (`EditorMenus`, `OpenProjects`): over the start sheet they would
  be menus of dimmed items. It goes by the whole app and not the window in
  front, so opening Settings over a project takes nothing away. Design
  gives way to Pattern, since no designer it lists opens while a pattern
  is being designed.
- **A designer's menu** (`OpenDesigner`) takes the place of Clip, Timeline
  and Design, or of Pattern, while its card is open: those act on the
  timeline behind the card and would all be dimmed. In the Shape Designer
  the Edit menu acts on its shapes (`designerEditActions`).
- **The active panel** decides between Clip and Asset, as it decides what
  the Edit menu acts on.
- **Items** that would do nothing just now are **dimmed**, so that they can
  be found and their help says what to select. `TimelineMenuState`,
  `ClipMenuState` and `DesignTargets` work that out.
- **Items** that can't apply to what is in front are **left out**: Record
  Audio and the Sound and Music rows in a pattern, the loop and sections
  rows for one picture, Break Apart Loop and Remove Loop without a loop,
  Remove Speed Ramp without a ramp, Paste as New Pattern without a pattern
  copied, Run Recent before a script file was run.

Publishing what a menu shows with `focusedSceneValue` rebuilds the menu bar
whenever it changes, so each set of actions compares equal to another that
shows the same (`TimelineActions`, `ClipActions`, `PatternActions`).

What an action holds from when it was made counts in that comparison, or is
read as it runs (`host.readProject()`, `liveProject`). A window appears with
an empty project and the real one comes after: an action equal to the first
would go on working on the empty one.

## Keys

Every key is in the menu's own column of shortcuts, never in a title.

- With **Command**, or a **function key**, it is a real shortcut of its item
  (`keyboardShortcut`).
- **Without Command** the menu only shows it (`menuKey`, in
  `UI/Components/MenuKey.swift`). A real one would be taken by the menu bar
  before a text field or a list heard it; these are heard by the timeline
  (`TimelineView.handleKey`) and the viewer, which leave typing alone. So
  the item is given a key that looks the same and that no keyboard sends: a
  letter with an invisible joiner after it, or the Mac's sign for the key.
  ⌥F, Add Freeze Frame, is the one exception, a real shortcut.
  The menu bar still matches the arrow keys to the items showing their
  signs, before any panel hears them, so every item with such a key runs
  through `MenuKey.unlessTyped`: reached by a key pressed without Command,
  an item hands the press to its window, where the active panel takes it,
  and acts only when chosen from the menu.

A new key goes in three places besides its handler: its menu item, the
**Help > Keyboard Shortcuts** window and the table in
[accessibility.md](accessibility.md).

The menu bar isn't what decides where a plain key goes. The panels hear
keys before the menus do (`KeyPressMonitor`), and a key goes to the active
panel first, so swapping menus changes what can be found and read there,
and which Command keys are taken, not which panel has the arrows.

## Checking it

`MenuItemsTests` builds the menus and checks that no key is in a title and
that none without Command is taken. The menu bar itself is only the running
app's: `MENU_BAR=1` for `MenuBarProbe`, run alone, launches the built app,
checks which menus are there with no project, a project, a clip selected and
a pattern open, and writes every menu, with pictures, to `build/test-logs`.
