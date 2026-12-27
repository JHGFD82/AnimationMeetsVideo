# File info

Status: **built and tested** (seen in snapshots, not yet on screen).

A file in the browser's Assets tab can say where it falls in a series:
the **series** it belongs to, a **season** and an **episode** for a
show, or a number in an **order** for films in a series or anything else
without episodes, and a **description** of the episode. The browser can
then list the files in that order, grouped by series and season.

## Editing one file

- Beside each file's name in the Assets tab is an **info button** (ⓘ,
  `FileInfoButton`): on the title of a file shown as one clip, and on the
  heading of a video split into scenes. A scene has none; its info is its
  video's.
- It opens a popover (`MediaInfoEditor`) with the file's **Name**,
  **Series**, **Season**, **Episode**, **Description** and **Order**.
  Each number is whole and not negative; an empty field is none, and
  digits are read out of what is typed or pasted, so "Ep. 7" is 7. Text
  is trimmed, its runs of spaces and line breaks made one space.
- Beside the Series field, a pull-down (`SeriesField`) lists the series
  already named in the project, each once, so a series is spelled one way
  and its files group together; None clears it.
- **Fill from Name** puts the season and episode the name carries
  (see *Reading names*) into their fields, and the series where the field
  is empty. It is off when the name has none.
- **Return** or **Done** keeps the changes, and so does clicking away;
  **Escape** or **Cancel** puts them back. Name and info change in one
  edit, so one undo, named "Edit Info of …" (a rename alone, made in
  place, stays "Rename …"). A blank name **clears** it: a file with no
  name is called by its episode ("Episode 5"), or **Untitled** with none
  (`MediaClip.name`, standing in for `givenName`, which is what is
  saved, empty), and the empty field says which. Renaming in place
  can't clear it; an empty name there keeps the old one. Closing the
  popover with nothing changed makes no edit.
- **Edit Info…** in the file's menu (under Rename) opens the same
  popover, and VoiceOver has an **Edit Info** action on the file.
- Pressing the info button never changes what is selected: the press
  is kept from the file's line, which would otherwise pick the file
  alone (`ClipRowActions.isOverRowButton`, set while the pointer is over
  the button).

## Editing several files

Select files as anywhere in the browser (Command- and Shift-click,
Command-A, or a click on a series' or season's heading, below).

The **info button** of a file that is selected with others opens its
popover on all of them (`ClipsTabModel.assetsForInfo(ofAsset:)`), titled
"Info for N Files", with every field: Name, Series, Season, Episode,
Description and Order (`MediaInfoTexts`). Each field shows what the
files share, or a grey **-** where they differ
(`MediaInfoBulkEdit.mixedMark`). A field left as it opened keeps each
file's own value; one typed in sets that value on every file; one
erased clears that field on every file, the name too (each is then
called by its episode, or Untitled). Fill from Name is left out,
since there are several names; Read Episodes from Names in the menu
reads them all. Done, Return or clicking away makes it one edit, named
"Edit Info of N Files".

With
clips of more than one file selected, the menu has **Edit Info of N
Files…** and **Read Episodes from Names**; VoiceOver's Edit Info on one
of them does the same as the first. A scene selected counts as its file.

**Edit Info of N Files…** opens a sheet (`BulkInfoEditor`):

- **Series**, with the same pull-down of the project's series, and
  **Season**. Each shows what the files share, or a grey **-** when they
  differ. A field left as it opened keeps each file's own; one changed
  sets it on every file, and one emptied (the "-" erased) clears it.
- **Number them in list order, from** *n*: gives the files episodes
  *n*, *n* + 1, … in the order the browser lists them.
- **Read from Names** reads each file's name at once (below), saying how
  many of the names have a season and episode.
- **Apply** makes it all one edit, so one undo, named "Edit Info of N
  Files"; **Cancel** or Escape changes nothing. The description is each
  episode's own, so it isn't here.

## Reading names

Most episodes are named with their numbers: `MediaInfo.detected` reads
`Show.Name.S01E02.mkv`, `Show_Name_s1e2`, `Show Name - S01 E02`,
`Show Name [S01.E02]`, `Show Name 1x02` and `Show Name Season 1 Episode
2`, case aside. What comes before the numbers, dots and underscores read
as spaces and separators trimmed, is the series. Numbers inside a word or
a longer number don't count, so `1920x1080` isn't season 1920.

**Read Episode from Name** in a file's menu, Read Episodes from Names on
several, Read from Names in the sheet and Fill from Name in the popover
use it. Reading sets the season and episode of each file whose name has
them, and its series only when it has none, so a series picked by hand
stays; files whose names have none are left alone, and when no name has
them a note says so instead of making an edit. Several files read at
once are one edit.

## Showing it

After the name, a short label in secondary ink: **S02 E05**, **E05**,
**S02**, **#3**, or **S02 E05 · #3** with both (`MediaInfo.label`),
each season and episode at least two digits. The description goes at
the far end of the name's line, right-aligned just before the info
button, which is last on the line (`FileNameLine`): tertiary ink on one
line, cut short with an ellipsis when there isn't room (it gives way
before the name does; the whole of it shows as a tooltip).
Nothing while none is set. Under a season's heading (the list grouped
by series) the season is left out, since the heading shows it, so
**E05**; and on a file whose name is its episode, standing in for
none, the episode is left out too. VoiceOver reads the numbers in full,
as "season 2, episode 5, number 3", after the name, then the
description.

## Sorting and grouping by it

**Series**, under Sort by in the browser's view options
(`BrowserSort.episode`, saved under its earlier name "episode"), lists
files by series name, then season, then episode, then order, a file
missing one of those after those that have it; files in no series come
after every series, and files with nothing set last. Ties go by name,
then as imported. Like every order, it leaves a video's scenes in source
order under it. Series names match whatever their case and accents, so
"the office" and "The Office" are one series.

Whatever the order chosen, once any file is in a series, the list
gathers each series' files together at the top
(`ClipsTabModel.groupedBySeries`): the series by name, each one's files
in season, episode and order, ties in the order chosen. It puts a
heading over each series (its name, then how many files) and, under it,
over each of its seasons ("S01"); files in no series come last under
**Not in a Series**, in the order chosen, without season headings
(`ClipsTabModel.seriesGroups`). A series' openings and endings have
headings of their own beside its seasons ([credits.md](credits.md)).
Each heading is set in from the one it is under (`ClipsTabModel.depth`):
the seasons, Openings and Endings from the series, and the files and the
credits from those. Pictures line up with the name of what they are under
(`ClipsTabModel.pictureIndent`), past its triangle: a video, an opening or
an ending, or, for files side by side, their season or series. The sizes step down too: the series'
name largest (`Design.Typeface.seriesTitle`), its seasons a size under
in the same primary ink (`seasonTitle`), the files' names under those,
each season close under its series' name and over its first file.
Sorting by Series differs only in putting
the files in no series by name. With no file in a series there are no
headings, and only the scenes of a video are set in, under its name. A rule runs over each series'
heading, not between it and its first season, and parts the openings and
endings from the seasons. A triangle beside each
heading hides and shows what is under it, as a double-click on the
heading does; its menu closes or opens all of its level too. A click on
a heading
selects every file under it, shown or hidden, ready for the info sheet,
keywords or a timeline; its menu has Select, Edit Info of N Files… and
Read Episodes from Names.

## Saving it

Each asset in `project.json` has an optional `info` object with an
optional string `series`, optional integer `season`, `episode` and
`order`, and an optional string `description`, each left out while
unset and the object left out while all are, so the format stays at
version 2 and older projects open unchanged. A negative number written
by hand is dropped on reading rather than refusing the file, and blank
text reads as none. Replacing a file's media keeps its info, as it keeps
its name.
