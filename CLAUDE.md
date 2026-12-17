# How to use this repo

Two ways to show the user a Flutter app while you build it. The user is not technical: use short, plain words.

## A. Preview in the chat (default)

1. Once per workspace: `./cloud-setup.sh`, then put Flutter on PATH as it says.
2. Publish `build/live/` once, as a private artifact with `capabilities: {"db": {}}`:
   `dart live/preview.dart <app folder>` builds it and prints the folder. Publish every file in it, with the path inside that folder as `as`.
3. For each change:
   - set the document `live/status` to `{"state": "building", "text": "<what you are changing>", "at": <ms>}`
   - edit the code, then `flutter analyze` and `flutter test`
   - run `dart live/preview.dart <app folder>` again
   - republish only what changed: normally `app/main.dart.js`, plus any new files in `app/assets/`
   - set `live/status` to `{"state": "ready", "text": "<what changed>", "at": <ms>}`. On failure use `"state": "error"`.

Use the same artifact every time, so the user's open preview updates by itself.

Limits: a chat page cannot call other servers, so give the app sample data when it needs an API. Plugins without web support do not work. Say so, and use B.

## B. Real phone over USB

The user runs `start-live.bat` with their app and connects the app's folder to the chat. Edit the code in that folder directly. Saving a file in `lib/` or `assets/` hot reloads. Changing `pubspec.yaml` rebuilds.

Everything goes through `<app>/.live/`:

| File | Use |
| --- | --- |
| `status.json` | `waiting`, `building`, `ready` or `error`. Read it after every change |
| `log.txt` | App log and compile errors |
| `screen.png` | The phone's screen after the last change or command. Look at it before saying that something works |
| `do.txt` | Write commands, one per line: `tap x y`, `swipe x1 y1 x2 y2`, `text words`, `back`, `home`, `shot`, `reload`, `restart` |

`x` and `y` are pixels in `screen.png`. Use `restart` after changing `main()`, global variables or `initState`.

This is the user's own phone. Stay inside the app being built. Do not open other apps, messages or settings.

## Rules

- Never push to `main` without the user's clear yes.
- Files: `live/preview.dart` + `preview.html` are A. `live/phone.dart` + `phone.html` are B.
- No extra packages: the tools use only Dart's own libraries.
