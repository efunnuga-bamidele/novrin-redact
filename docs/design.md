# Novrin Redact for Mac: first version

Removes private things from PDFs and pictures for good. For somebody who is not technical: open the paper, mark what must go, look at the result, save a new file.

## What "gone" means

**The new file is made only from finished pictures.** Each page is drawn as dots, the marked areas are overwritten in those dots, and only then is anything written. Nothing is copied over from the old file: no text, no font, no picture, no list, no number. What was under a mark is not in the dots any more, and there is no second place where it could be.

Words that can be searched in the new PDF are read by text recognition **from the finished picture**, not taken from the old file. So they cannot say more than the picture shows.

This holds for **every** page, also those without a mark. A page that stayed as it was could carry invisible words, text under a picture, cut-off edges, or hidden layers. The price: words are a little less sharp and long files get larger.

## Safety rules

They come before every feature.

1. **The original is only read.** It is read once, into memory. The app never opens it for writing, and refuses to save onto it, also through a link or under a second name.
2. **Saving writes a new file under a passing name, opens it again, checks it, and only then gives it its name.** When a check fails, there is no file, and the app says why.
3. **"Checked" is only said after the check, with what was checked** and what was noticed.
4. **What cannot be done is said**: a page that cannot be drawn or read is named. A file with a page that cannot be drawn is not saved.
5. **Suggestions are called suggestions.** They miss things. Nothing is marked before the user says so.
6. **Everything can be undone.**
7. **Marks survive a crash, the document is not copied.** See below.
8. **No network, no scripts.** Nothing in a file is run.
9. **Files are from strangers.** They are unpacked in a second process that can be ended when it takes too long, too much memory, or crashes.
10. Replacing another file puts the old one in the Trash; where there is no Trash, it is refused.

## How a page is made

| Step | How |
|---|---|
| Draw | PDF: 150, 200 or 300 dots per inch, only what lies in the visible frame of the page, turned as it is shown. Filled-in fields, stamps and drawn notes are drawn as they look. Comment windows and note symbols are left out. Layers that are switched off are not drawn. Pictures: every dot of the original, upright, sRGB, on white |
| Areas | A mark is rounded outwards to whole dots and grows by 2 more, because drawing mixes neighbouring dots. In JPEG pictures it grows to the edge of the squares these are made of (8 to 32 dots, read from the file) and 2 dots further, because colour is smeared a little when it is unpacked. HEIC: 32 dots |
| Rim | Scans in a PDF, HEIC, and pictures that were a JPEG once have faint traces of a letter some dots beside it. In a rim around each area (PDF 4 points; with pictures on the page 18 to 30, more the coarser they are; pictures 40 dots) dots that are nearly the colour of the paper become the colour of the paper. That colour is taken from outside the rim and never from what is under a mark. Where most of the rim is not paper, as in a photo of a street or on a patterned card, nothing is changed |
| Overwrite | The area becomes black or white (white with a thin grey line, so that one sees something is missing) |
| Words on it | On request, for example "removed", when the box is large enough |
| Pack | JPEG without any extra parts, or PNG. After overwriting, never before |
| Read | On request: Apple's text recognition, without its guessing of likely words. A word that touches an area is left out |

What stays visible to anyone: how large a box is. **The length of a box can hint at a short name.** The app says so; making the box larger helps.

**Where the rim ends its work.** The removed dots themselves are always gone. But a packed picture (JPEG, HEIC, JPEG 2000) remembers a little of a letter in the dots around it, and some of that can stay:

- in real writing or a pattern that reaches into the rim (there a few dots can differ strongly, because some count as paper and others do not),
- anywhere in a HEIC picture and in a JPEG 2000 scan, because these guess each part from the ones before it: mostly a few steps of 256, up to about 35 at the edges of other writing,
- in scans coarser than about 50 dots per inch, and in pictures that were enlarged more than three times.

This is not writing one could see or sharpen. It matters only to somebody who has the very same picture without the box, dot for dot, except for the removed word: they could test a guess. With a photo or a real scan nobody has that, since no two are alike. With a page made by a computer it is possible. JPEG pictures and ordinary scans with room around the mark leave nothing (tested).

## Finding

Words come from two places, always both: the text in the PDF and text recognition of the drawn page. The text in the file can be missing (a scan) or wrong (a font with false letters); recognition can misread. A place found by either counts.

- Capital letters, accents, ligatures (ﬁ), soft hyphens and width do not matter. Words cut into pieces and words broken at the end of a line are found. In recognised text, 0/O, 1/l/I, 5/S and 8/B count as the same.
- A place inside a longer word counts too, unless "Whole words" is on. The whole word is marked, not a part.
- Boxes for words are widened where ink sticks out of them; recognised words are fitted to the gaps in the picture.

**Suggestions**: email, web addresses, phone numbers, IBAN and card numbers whose check digits are right, dates next to a word for birth, faces, and codes such as QR.

## The check after saving

On the file as it is on the disk:

1. **Every byte is accounted for.** Our PDF has one fixed form: pages, one JPEG and one list of words for each, one empty font. The check walks from the first to the last byte and stops at anything else. So there can be no notes, forms, attachments, scripts, links, bookmarks, layers, title, author, date, small preview or earlier version. JPEG and PNG likewise: only the parts that make the picture.
2. macOS opens it: the number of pages is right, no notes, bookmarks or title.
3. Each page looks like the finished one that was made, and the marked areas hold only the box.
4. No searchable word lies in a marked area.
5. Text recognition reads every page again. In a marked area it may find nothing that was removed.
6. Removed words are looked for in the rest of the file: what was searched, short marked texts as a whole, and every single marked word that has a capital letter or at least five digits. Not those of one or two letters, and at most 500; beyond that the app says so. A find is not a failure (the user may want it) but is said clearly: "‘Meier’ can still be read on page 3". Also when the file's name holds one.

Not checked, and said: whether everything private was marked; whether what is left tells who is meant.

## Marks that survive a crash

Two seconds after a change the app writes a small file into its own folder: where the original is, its SHA-256, and the marks as places. **No words, no picture, no copy of the document.** The words written on boxes are in it. After a crash the original is opened again and the marks are back. When the original has changed or is gone, the app says so. When the app stopped while opening it, it is not opened again without asking. The file is deleted when the window closes.

## Limits

A file up to 300 MB; 1,000 pages; a picture up to 120 million dots; a finished PDF page up to 70 million dots and 10,000 on a side (larger pages get fewer dots per inch); 5,000 marks; 20,000 words on a page. Drawing or reading one page may take 60 seconds and 6 GB. Reading a whole file pauses after 15 minutes and asks. What goes beyond is named.

## The window

One window for each file. **Mark** shows the page with see-through marks, **Result** shows it as it will be. On the right: finding, suggestions, and the list of marks. Marks can be put on every page, moved, pulled and deleted. A file can also be saved without any mark; then only what one does not see is left out. The app does not keep a list of opened files, and offers a name for the new file that has no removed word in it. It is not registered for any kind of file, so it never becomes the standard app.

## The second process

The app starts itself again with `--pages`, sends it the file through a pipe, and gets back dots and words. No path is handed over and nothing is written to a disk. It ends itself when a job takes too long, when it uses too much memory, or when the app is gone. A page at which it ended is not tried again; after five such pages the file is given up. Each window has two of them, so that looking at a page does not wait for reading.

## Parts

`RedactCore` (no window, tested) and `NovrinRedact` (the app, on NovrinKit and NovrinUI).

## Later

- Pages without marks that stay sharp text, cleaned of everything hidden.
- Files with a password. Turning pages. Marks that are not rectangles.
- Correcting read words. Copying Arabic and Hebrew words in the right order.
- Several files at once. Videos, Word and Excel files.
- Windows, Linux, Android.
