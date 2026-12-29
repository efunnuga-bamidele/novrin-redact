# Novrin Redact

Removes private things from PDFs and pictures for good. For the Mac.

A black box drawn over a name in most apps only covers it: the name is still in the file and can be copied out. Here it is gone.

- **Open** a PDF, JPEG, PNG, HEIC or TIFF.
- **Mark** what must go: draw a box, pick words, or search. A search finds every place on all pages, also in scanned ones.
- **Suggestions** for email and web addresses, phone numbers, bank and card numbers, dates of birth, faces, and codes such as QR. You say yes to one, to a kind, or to all.
- **Black or white boxes**, with words such as "removed" on them if you like. The same place on every page with one click. Undo for everything.
- **Look** at every page as it will be.
- **Save** a new file. The app opens it again and checks it before it says so.

## Please note

- **Look at each page before you give the file away.** Suggestions and reading by machine miss things. Whether everything private was marked, only you can tell.
- **What is left can still tell who is meant**: a job, a place, a date.
- **The length of a box can hint at a short name.** Draw it larger.
- **Leave a little room around a word in a scan or photo.** Such pictures keep faint traces of a letter in the dots around it. The app cleans them away on plain paper, but not inside other writing or a pattern, and not everywhere in HEIC pictures. They cannot be read; but somebody with exactly the same picture without the box could test a guess with them.
- Very pale things close beside a box, such as light grey lines, can vanish with the traces. Look at the result.
- In a JPEG the box grows a little, up to the next square the picture is made of.
- **The original still holds everything.** Do not send that one.
- In a PDF every page becomes a picture, also those without marks. That is what makes it safe, but words are a little less sharp and long files get larger. Words that are searchable were read by machine from the finished picture and can have mistakes.

## What the app checks after saving

- Every byte of the new file is accounted for: pictures of the pages, and the words one can still see. No notes, forms, attachments, scripts, links, bookmarks, layers, title, author or earlier versions. In pictures no place, camera, date, preview or depth.
- The marked places hold only the box. No searchable word lies in them, and text recognition finds no removed word there.
- Whether a removed name or number can still be read somewhere else, or stands in the file's name. Then it tells you where. It does not look for words of one or two letters, nor for single small words or short numbers out of a longer marked text, and it can misread.

When a check fails, no file is made. Only if the disk itself does not keep what was checked can a file be there; then the app says not to use it.

## Your files are safe

- The original is only read. The app refuses to save onto it or a copy of it.
- Files are unpacked in a separate process, which is ended when it hangs or grows too large. Nothing in a file is run.
- Marks survive a crash. The app then keeps where the file is, what it looked like (a checksum) and the places you marked. Also the words you put on the boxes, but no words of your paper and no copy of it. This is deleted when you close the window.
- Replacing a file puts the old one in the Trash.
- If the Mac fails while saving, a hidden file ending in `.novrin-partial` can stay beside the new one. It holds only finished pages, and you can delete it.

All rules are in [docs/design.md](docs/design.md).

## Privacy

The app never uses the internet, and does not remember which files you opened.

## Keys

| Key | Does |
|---|---|
| ⌘F | find words |
| ⌘↩ | mark all that were found |
| ⌘B and ⌘T | draw boxes, pick words |
| ⌘E | the picked mark on every page |
| ⌫ | delete the picked mark |
| ⌘1 and ⌘2 | mark, result |
| Arrow keys | next and previous page |
| ⌘ + − 0 | larger, smaller, whole page |
| ⌘S | save a clean copy |

## Limits

- Files up to 300 MB and 1,000 pages. No files with a password.
- Boxes only, no other shapes.
- Arabic and Hebrew words in the new PDF may be copied in the wrong order.
- The first time, macOS prepares its text reading, which takes about a minute.
- It has been tried on one Mac with Apple silicon, with invented papers. It has not been tried with real papers or phone photos, on Intel or on other Macs yet.

## Install

Needs macOS 14 or later and Apple silicon. The app is not signed with a paid Apple account, so macOS blocks it the first time. Try to open it once, then choose **Open Anyway** in System Settings, Privacy & Security.

## Build

- `macos/Sources/RedactCore`: opening, finding, making pages, writing and checking, without the window.
- `macos/Sources/NovrinRedact`: the app. It uses `novrin-kit`, which must be in the folder next to this one.

```bash
cd macos && swift test
```

```bash
macos/package.sh
```

The app and the disk image are then in `macos/dist`. The tests work only with papers they draw themselves, in temporary folders.

For trying things out, in a debug build only:

| Setting | Does |
|---|---|
| `NOVRIN_DATA=<folder>` | keeps the marks of open files there |
| `NOVRIN_DEMO=1` | keeps everything in a temporary folder of its own |
| `NOVRIN_SNAPSHOT=<file.png>` | draws the window into a file and quits; `NOVRIN_SCENE` is `start`, `find`, `suggestions`, `marks`, `result`, `save`, `done`, `photo` or `problem`, `NOVRIN_SIZE` is `1240x780` or `smallest`, `NOVRIN_LOOK` is `light` or `dark` |
| `NOVRIN_SELFTEST=<empty folder>` | drives the app with invented papers through its keys, menu, mouse and files, crashes a second one, and ends with code 0 when all was right |
