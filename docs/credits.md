# Openings and endings

Status: **marking by hand built and tested (seen in a snapshot, not yet
tried on screen); finding them in other episodes by themselves is
planned.** Built in `Model/ClipCredits.swift` (the marks and the
sequences they make up), `UI/Browser/CreditsBlocks.swift` (where the
Clips tab lists them) and `UI/Browser/CreditsMenu.swift`.

Most episodes of a series repeat the same opening and ending credits.
Listed in every episode they are the same footage many times over, and
an edit ends up taking it from whichever episode was at hand. Marked, a
sequence is listed **once**, as **OP** or **ED**, and left out of every
episode's own scenes.

## Marking

1. Pick the credits in an episode: J, K and L play through it, I sets
   the first frame and O the last, the one before the frame on screen
   (see [browser.md](browser.md), "Selecting"). Scenes selected next to
   each other do as well.
2. **Mark as Opening** or **Mark as Ending**, in the clip's menu.
3. In the next episode, pick its credits and choose **Mark as Opening >
   Same as OP**. **New Opening** there begins another sequence, as when
   the opening changes partway through a season.

A mark is kept on the file (`MediaClip.credits`) as a stretch of its
original time and the sequence it shows, so finding, splitting or
merging scenes leaves it where it was. A file has a sequence once:
marking it again moves it, and a mark over another takes its place.
Marks are saved with the project (an asset's `credits`), and marking and
removing are undone as any edit. Clips already on a timeline are left as
they are.

Only videos can be marked. A sequence belongs to one series (see
[file-info.md](file-info.md)); files in no series count as one together.

## Where they are listed

- The scenes under OP or ED are those of the **first episode that has
  it**, whichever was marked first, and the far end of the heading says
  which. Taking that episode out of the project, or its mark off, gives
  the sequence to the next one.
- An opening goes before the first file that has it, an ending after the
  last, so they stand around the part of the season that uses them. One
  that files of **several seasons** have goes outside their season
  headings.
- The heading says which episodes have it ("OP · E01–E12", or
  "S01–S02"), and numbers them where a season has several ("OP 1",
  "OP 2").
- A mark that starts or ends inside a scene parts it there in the list.
  The scene itself isn't cut.

The tab finds the first and last in the order it is sorted by; the
footage is from the earliest episode in any order.

OP and ED fold like a video's scenes, and a click on one selects all of
it. Playing one stops at its end. Everything else (dragging, ranges,
keywords, the filter) works as on any scene, and a filter that hides the
episodes still lists an opening it matches.

## Seeing and undoing it in an episode

An episode whose credits are listed elsewhere says so under its name
("OP, ED hidden"). In its menu:

- **Show Opening and Ending Here** lists them among its scenes again,
  until it is chosen again or the tab closes;
- **Remove Opening Mark at 1:30** takes the mark off this file alone.

**Remove Opening Mark from 12 Files**, in the OP heading's menu, takes it
off all of them. Show in Clips Browser, for a timeline clip of a hidden
opening, shows that episode's again to select it.

A video listed whole, its scenes not found, stays whole: there are no
scenes to leave out. It can still be the one an opening is listed from.

## Planned

Marking an opening in one episode and having it found in the others,
from the sound's loudness and the cut scores already saved at import. It
is to be tried on a real season, and shown for confirming, before it
hides anything.
