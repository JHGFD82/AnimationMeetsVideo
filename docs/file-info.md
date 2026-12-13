# File info

Status: **built and tested** (seen in snapshots, not yet on screen).

A file in the browser's Clips tab can say where it falls in a series:
a **season** and an **episode** for a show, or a number in an **order**
for films in a series or anything else without episodes. The browser can
then list the files in that order.

## Editing it

- Beside each file's name in the Clips tab is an **info button** (ⓘ,
  `FileInfoButton`): on the title of a file shown as one clip, and on the
  heading of a video split into scenes. A scene has none; its info is its
  video's.
- It opens a popover (`MediaInfoEditor`) with the file's **Name**,
  **Season**, **Episode** and **Order**. Each number is whole and not
  negative; an empty field is none, and digits are read out of what is
  typed or pasted, so "Ep. 7" is 7.
- **Return** or **Done** keeps the changes, and so does clicking away;
  **Escape** or **Cancel** puts them back. Name and numbers change in one
  edit, so one undo, named "Edit Info of …" (a rename alone, made in
  place, stays "Rename …"). A blank name keeps the old one. Closing the
  popover with nothing changed makes no edit.
- **Edit Info…** in the file's menu (under Rename) opens the same
  popover, and VoiceOver has an **Edit Info** action on the file.

## Showing it

After the name, a short label in secondary ink: **S2 E5**, **E5**,
**S2**, **#3**, or **S2 E5 · #3** with both (`MediaInfo.label`); nothing
while none is set. VoiceOver reads it as "season 2, episode 5, number 3"
after the name.

## Sorting by it

**Episode**, under Sort by in the browser's view options
(`BrowserSort.episode`), lists files by season, then episode, then order,
a file missing one of those after those that have it; files with none set
come last. Ties go by name, then as imported. Like every order, it leaves
a video's scenes in source order under it.

## Saving it

Each asset in `project.json` has an optional `info` object with optional
integer `season`, `episode` and `order` fields, left out while none is
set, so the format stays at version 2 and older projects open unchanged.
A negative number written by hand is dropped on reading rather than
refusing the file. Replacing a file's media keeps its info, as it keeps
its name.
