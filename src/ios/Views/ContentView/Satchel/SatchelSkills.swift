import Foundation

/// The skills Satchel installs for itself, and the short messages that call
/// on them. The instructions live in the skills, where a model reads them
/// only when the job comes up, so they are not pasted into every chat.
enum SatchelSkills {
    /// (content, version) for each skill, installed and upgraded like the
    /// skill creator the app already ships.
    static let bundled: [(id: String, version: String, content: String)] = [
        ("app-builder", appBuilderVersion, appBuilder),
        ("addon-builder", addonBuilderVersion, addonBuilder),
        ("native-app-builder", nativeAppBuilderVersion, nativeAppBuilder),
    ]

    // MARK: Messages

    static let buildAppPrompt = "Use the app-builder skill to build me a Satchel app. Make it a native app (the native-app-builder skill) unless what I ask for needs a web page.\n\nWhat I want: "

    static func fixNativePrompt(name: String, id: String, problem: String, detail: String) -> String {
        var text = "Use the native-app-builder skill, section \"When a native app shows an error\". My Satchel app \"\(name)\" in /var/minis/shared/apps/\(id)/ could not show a screen.\n\n"
        text += "What Satchel said: \(problem)\n"
        if !detail.isEmpty { text += "\nWhat the app answered:\n```\n\(detail)\n```\n" }
        text += "\nFind the cause, fix the app, test that the path answers valid JSON, and tell me what was wrong."
        return text
    }

    static let buildAddonPrompt = "Use the addon-builder skill to build me a Satchel browser add-on.\n\nWhat I want: "

    static func changeAppPrompt(_ app: SatchelApp) -> String {
        "Use the app-builder skill. I want to change my Satchel app \"\(app.name)\" in /var/minis/shared/apps/\(app.id)/. Mark it as being built before you touch it and take the mark off when the change is tested, as the skill says.\n\nWhat I want changed: "
    }

    static func fixAppPrompt(_ app: SatchelApp, reason: String, output: String) -> String {
        var text = "Use the app-builder skill, section \"When an app will not start\". My Satchel app \"\(app.name)\" in /var/minis/shared/apps/\(app.id)/ did not start.\n\n"
        text += "What happened: \(reason)\n\nStart command: \(app.command)\nAddress: \(app.address)\n\nThe last thing it printed:\n```\n\(output)\n```\n\n"
        text += "Find the cause, fix the app, test that it starts, and tell me what was wrong."
        return text
    }

    // MARK: app-builder

    static let appBuilderVersion = "1.5.0"
    static let appBuilder = #"""
---
name: app-builder
version: 1.5.0
description: Build, change or repair a Satchel app, a small app (web or native) that runs in the Linux system on the user's device and opens full screen from the Apps screen. Use when the user asks to build, make, change or fix a Satchel app, or mentions /var/minis/shared/apps.
---

# App Builder

A Satchel app is a small web server in the Linux system on the user's phone or tablet, plus the page it serves. The user starts it from the Apps screen. Satchel runs its start command, waits for its address to answer, and shows the page full screen.

## Two kinds of app

- A **web app** serves a page, as described here.
- A **native app** serves no page: it describes its screens and Satchel draws them with real iOS lists, tabs, forms and a music player. It feels like an iPhone app, and is the better choice for most apps: lists, trackers, settings, dashboards, players, companions for a service.

If the user asks for a native app, or the app suits one, read the `native-app-builder` skill as well and follow it for everything about the interface. Build a web app for games, drawing, or anything that needs its own layout.

## Before you write anything

1. Check the request against what a Satchel app can do: this skill, the native-app-builder skill if it is native, and "What an app cannot do" below. If any part is not possible, say so now, before writing anything: name the part, say in one line why, and offer the nearest thing that is possible. Then wait for the user's answer. Never start building something you already know cannot work, and never quietly leave a requested part out.
   If you are not sure a part will work on this device, say that too, and test that part first, before building the rest around it.
2. Say in two or three lines what you will build, whether it is native or web, what it will be written in, and what it needs installed.
3. If the request is large (several screens, accounts, sync, anything you would expect to take more than about 200 lines), do not start. Describe a small first version and what it leaves out, and wait for the user's answer.
4. If the request is small, go straight ahead after step 2.

## What an app cannot do

An app is a page (or a native description) plus a small server in the Linux system. So it cannot:

- Draw with Metal or any native 3D or game engine, or add native pieces of its own. 3D and games are web pages using WebGL or WebGPU. Native apps have only the pieces the native-app-builder skill lists.
- Use Game Center, in-app purchases, widgets, Live Activities, the Dynamic Island, Siri or Shortcuts.
- Read the user's photos, contacts, calendar, reminders, health data, messages or other apps' files, or use Bluetooth or NFC.
- Have its own icon on the Home Screen, or be opened without Satchel.
- Be sure of running while Satchel is closed: iOS can stop it at any time, so no dependable alarms, schedules or background sync.
- Run Docker, virtual machines, or software that only ships for another system. Heavy servers (databases beyond SQLite, anything that compiles for minutes) are unlikely to work in the emulated Linux system.
- Be reached from other devices, unless the user sets that up themselves.

If the request needs one of these, it is a "no" for that part. Say it plainly and offer what is possible instead.

## Where an app lives

Each app has its own folder: `/var/minis/shared/apps/<short-name>/`, where `<short-name>` is lower case letters, digits and hyphens.

It must contain `app.json`:

```json
{
  "name": "Habit Tracker",
  "command": "cd /var/minis/shared/apps/habits && python3 server.py",
  "address": "localhost:8091",
  "needs": ["python3"],
  "icon": "icon.png",
  "builtBy": "<your model name>"
}
```

- `name`: what the user sees under the icon. Two or three words.
- `command`: one shell line that starts the app and KEEPS RUNNING. It runs from `/`, so `cd` into the app's folder first. For several steps, write a `start.sh` in the folder and make the command `sh /var/minis/shared/apps/<short-name>/start.sh`.
- `address`: where the app answers, as `localhost:<port>`. Pick a port from 8090 to 8999 that no other app in `/var/minis/shared/apps/*/app.json` uses.
- `needs`: every package the app relies on or installs. The user is shown this list before the first run, so it must be complete and true.
- `icon`: optional. What the user sees on the Apps screen. See "The icon" below.
- `builtBy`: your model name.

Keep the app's data inside its own folder (a JSON file or an SQLite database), so it survives restarts.

## Mark it as being built

The app shows on the user's Apps screen as soon as `app.json` exists, and they may tap it. So before you write anything else:

```sh
mkdir -p /var/minis/shared/apps/<short-name> && touch /var/minis/shared/apps/<short-name>/.building
```

While `.building` is there, Satchel shows the app as "Being built" and warns the user off opening it. Do the same before changing or repairing an existing app.

Remove it as your very last step, after the test has passed and your test copy is stopped:

```sh
rm -f /var/minis/shared/apps/<short-name>/.building
```

If you give up, say so, and leave `.building` in place unless what is there runs.

## What works on this device

The Linux system is Alpine, emulated, with no JIT. It is slow at heavy work, so:

- Prefer what is already installed. Check with `which python3 node sqlite3` before choosing.
- Best: one Python file using only the standard library (`http.server`, `json`, `sqlite3`) that serves one HTML page and a small JSON API.
- Fine: a few small pure-Python packages.
- Avoid: anything that compiles (packages with C extensions built from source), Node projects with a build step or a large `node_modules`, bundlers, frameworks that need a dev server, Docker.
- Put the whole interface in one HTML file with its CSS and JavaScript inline. No CDN links: the app must work offline unless the user asked for something online.
- Design the page for a phone held upright: one column, large touch targets, readable text, light and dark both legible. Include `<meta name="viewport" content="width=device-width, initial-scale=1">`.
- Bind the server to `127.0.0.1`, never `0.0.0.0`.

If the app needs packages, install them in the start script only when missing, so the first start installs and later starts are quick:

```sh
#!/bin/sh
cd /var/minis/shared/apps/recipes
python3 -c "import flask" 2>/dev/null || pip install --break-system-packages flask
exec python3 server.py
```

Print a line when the server is listening. The user sees the app's output while it starts.

## The icon

Give the app an icon if you can do it in a step or two. In order of preference:

1. A picture. If you have a tool that makes images, make a square PNG, 512 by 512, save it in the app's folder as `icon.png`, and set `"icon": "icon.png"`. Keep it simple and bold: one clear shape on a plain coloured background, no words, filling the square to its edges (Satchel rounds the corners). It is shown about 60 points wide, so fine detail is lost.
2. One emoji that fits the app: `"icon": "🎵"`. Use this when you cannot make images.
3. Nothing. Leave `icon` out and Satchel shows the first letter of the name on a coloured tile.

Do not install anything, download anything, or spend more than two steps to make an icon. Never put text or a letter in a picture: option 3 already does that.

## Games and full-screen apps

For a game, or anything that should own the whole screen, add to `app.json`:

```json
"fullScreen": true,
"orientation": "landscape"
```

- `fullScreen`: Satchel hides the status bar, the home indicator and its own menu button, and turns off the swipes that close or minimise an app, so every touch is the page's. The user reaches Satchel's menu with a three-finger tap, and can turn full screen on or off there. The page covers the whole screen, notch included: add `viewport-fit=cover` to the viewport tag and keep controls clear of the edges with `env(safe-area-inset-left)` and its siblings.
- `orientation`: `"landscape"` or `"portrait"` holds the screen that way while the app is showing. Leave it out to turn freely.

Changing these two needs no new approval. They take effect the next time the app is opened.

In any app's page Satchel provides `window.satchel` (check for it first, so the page still works in a browser):

- `satchel.haptic(kind, strength)`: a tap from the phone's haptic engine. `kind` is `light`, `medium`, `heavy`, `soft`, `rigid`, `tick`, `success`, `warning` or `error`; `strength` is 0 to 1 and optional. Use it for hits, pickups and button presses, not continuously.
- `satchel.menu()`: shows Satchel's menu (Minimise, Reload, Stop App). Wire it to your own pause or menu button.

For graphics: the page runs in the phone's own browser engine at full speed, unlike the Linux system. Check `navigator.gpu` and use WebGPU when it is there, falling back to WebGL2. Game controllers (Xbox, PlayStation, and others made for iPhone such as GameSir) work through the standard Gamepad API: listen for `gamepadconnected`, read `navigator.getGamepads()` each frame, and note that a controller only appears after the user presses a button on it. Keep touch controls as well. Models, textures and sounds are ordinary files your server serves from the app's folder: keep each under a few megabytes, and say in your reply where any you downloaded came from and under what licence.

## Running in the background

A started app normally keeps running after the user leaves Satchel, but the user can turn that off, and iOS can stop Satchel at any time. So: save data as it changes, not on exit; do not rely on timers firing on time; and start cleanly after being killed without warning.

## Network

Make no network requests unless the app cannot do its job without them. If it must, tell the user which servers it contacts and why, in your reply.

## Test before you finish

1. Start the app in the background: `sh -c '<command>' > /tmp/app-test.log 2>&1 &`
2. Wait, then check it answers: `wget -q -O - http://localhost:<port>/ | head -c 300`
3. If it does not answer, read `/tmp/app-test.log`, fix the cause, and try again. Stop after three failed attempts and tell the user what is wrong.
4. Stop your test copy when done: find its process with `ps` and `kill` it. Do not leave it running: the user starts it from the Apps screen.
5. Remove the `.building` mark (see "Mark it as being built"). Only now is the app ready.

## Finishing

Tell the user, briefly: the app's name, what it does, what it needs installed, and that it is in the Apps screen waiting for their approval. Do not paste the code.

The user must approve the start command the first time, and again whenever `command` or `address` changes. Do not change those two unless you have to.

## When an app will not start

Work in this order, and stop at the first cause you find:

1. Read the output the user gave you. A missing module or command means something in `needs` is not installed: add the install step to the start script.
2. "Address already in use": another app has the port. Choose a free one and update `app.json`.
3. The command exits at once: run it yourself and read the error.
4. The command keeps running but nothing answers: check the port in the code matches `address`, and that it binds `127.0.0.1`.
5. Test as above, then tell the user what was wrong in one or two sentences.
"""#

    // MARK: native-app-builder

    static let nativeAppBuilderVersion = "1.0.0"
    static let nativeAppBuilder = #"""
---
name: native-app-builder
version: 1.0.0
description: Build, change or repair a native Satchel app, one that Satchel draws with real iOS lists, tabs, forms and a music player from a description the app's server sends. Use when the user asks for a native app, an app that feels like an iPhone app, a companion app for a service, or a music or media player, or when an app's app.json has "kind": "native".
---

# Native App Builder

A native Satchel app is the same small server as any Satchel app, but it serves no web page. It answers with JSON that says what is on each screen, and Satchel draws that with real iOS pieces: tab bar, navigation, lists, swipe actions, pull to refresh, search, forms, sheets, a music player with lock screen controls.

You write the server and the JSON. You do not write Swift, HTML or CSS, and you cannot add new pieces: only those listed here exist.

Read the app-builder skill first. Everything there still applies: where the app lives, `app.json`, the `.building` mark, what runs on this device, the icon, testing, finishing. This skill only replaces "the page it serves".

## When to build native

- Native: lists of things, detail screens, settings, trackers, dashboards, players, companion apps for a service. Most apps.
- Web (plain app-builder): games, drawing, anything with a custom layout or animation.
- A native screen can hold a `web` piece for one part that needs it.

## app.json

Add one line: `"kind": "native"`. The rest is as in app-builder. `address` is where your JSON is served.

## What your server must answer

All paths are on your own server. Every answer is a JSON object with `Content-Type: application/json`.

### GET /app

```json
{
  "tint": "pink",
  "appearance": "dark",
  "tabs": [
    {"title": "Home", "icon": "house.fill", "screen": "/screens/home"},
    {"title": "Search", "icon": "magnifyingglass", "screen": "/screens/search"}
  ]
}
```

- `tint`: the app's colour: a name (`red orange yellow green mint teal cyan blue indigo purple pink brown gray`) or a hex code such as #FF375F.
- `appearance`: `"dark"`, `"light"`, or leave out to follow the device.
- `tabs`: two to five. For an app with one screen, leave `tabs` out and give `"screen": "/screens/home"`.
- `icon` everywhere is an SF Symbols name (`house.fill`, `heart`, `gearshape`, `play.fill`, `plus`, `trash`, `magnifyingglass`, `list.bullet`, `star.fill`, `chart.bar.fill`). A name that does not exist shows a plain circle, so use common ones.

### GET <screen path>

```json
{
  "title": "Library",
  "items": [ ...pieces... ]
}
```

Optional keys:

- `search`: `{"placeholder": "Songs, artists"}` adds a search bar. As the user types, Satchel fetches this same path with `?q=<text>` added. Answer with the matching items, and keep `search` in every answer.
- `toolbar`: buttons at the top right: `[{"icon": "plus", "title": "Add", "action": {...}}]`. One with `"menu": [...]` opens a menu instead.
- `refresh`: a number of seconds. Satchel fetches the screen again that often while it is showing. Use for live values, not below 2.
- `empty`: `{"icon": "tray", "title": "Nothing yet", "text": "...", "button": {...}}`, shown when `items` is empty.
- `style`: `"plain"` or `"grouped"` (settings-style). Chosen for you if left out.
- `largeTitle`: `true` or `false`.

Satchel fetches a screen each time it comes into view, when the user pulls down, and after every `call`. So always answer with what is true now. Answer fast: do slow work in the background and show its progress with `refresh`.

## Pieces

Each piece is an object with a `type`. An unknown type is shown to the user as an error line.

### Rows and sections

`section` groups pieces under a heading. Use it at the top level of `items`.

```json
{"type": "section", "title": "Songs", "footer": "optional small print",
 "actionTitle": "See All", "action": "/screens/songs", "items": [...]}
```

`row` is the workhorse: one line in a list.

```json
{"type": "row", "title": "Always On Time", "subtitle": "Ja Rule", "detail": "4:06",
 "image": "/art/123.jpg", "action": {...}}
```

- Leading: `image` (a picture address; add `"imageShape": "circle"` for people), or `icon` with optional `color` (a settings-style tile), or `emoji`, or `"check": true|false` (a tick circle for to-do lists).
- Trailing: `detail` (small grey text), `badge` (a pill), and `accessories`: small buttons, `[{"icon": "heart", "color": "pink", "action": {...}}]`. An accessory with `"menu": [...]` opens a menu.
- `action`: what a tap does. A row that opens a screen gets a chevron; `"chevron": false` hides it.
- `menu`: long-press menu, `[{"title": "Add to Playlist", "icon": "text.badge.plus", "action": {...}}, {"title": "Delete", "icon": "trash", "destructive": true, "action": {...}}]`.
- `swipe`: buttons shown by swiping left, same shape as `menu` items. `leadingSwipe` for swiping right.
- `track`: the `id` of a track. The row then shows moving bars while that track is playing.
- `lines`: how many lines the title may take (default 1).

### Cards

```json
{"type": "carousel", "size": "medium", "items": [
  {"title": "Top 50", "subtitle": "Charts", "image": "/art/top50.jpg", "action": "/screens/chart/top50"}
]}
```

- `carousel`: cards in a row that scrolls sideways. `size`: `small`, `medium`, `large`.
- `grid`: cards in columns. `"columns": 2` (1 to 5).
- A card has `title`, `subtitle`, `image`, `imageShape` (`circle`), `aspect` (width over height, default 1), `badge`, `action`, `menu`.
- `chips`: small rounded choices that scroll sideways: `{"type": "chips", "items": [{"title": "Chill", "color": "blue", "selected": false, "action": {...}}]}`.

### Headings and buttons

```json
{"type": "hero", "image": "/art/album.jpg", "eyebrow": "ALBUM", "title": "R.U.L.E.",
 "subtitle": "Ja Rule · 2004",
 "buttons": [{"title": "Play", "icon": "play.fill", "style": "primary", "action": {...}},
             {"title": "Shuffle", "icon": "shuffle", "action": {...}}]}
```

- `hero`: the top of a detail screen. `imageShape`: `circle` for people. Or `icon` instead of `image`.
- `buttons`: `{"type": "buttons", "items": [...]}`. A button has `title`, `icon`, `style` (`primary`, `secondary`, `plain`), `destructive`, `action`.
- `text`: `{"type": "text", "text": "...", "style": "body"}`. Styles: `largeTitle title headline body subheadline footnote caption mono`. Also `color`, `"align": "center"`, `"markdown": true` for bold, italic and links.
- `banner`: `{"type": "banner", "style": "warning", "title": "...", "text": "..."}`. Styles: `info success warning error`.
- `image`: `{"type": "image", "url": "/pic.jpg", "aspect": 1.6}`.
- `divider`, `spacer` (`height`), `code` (`text`, monospaced), `disclosure` (`title`, `items`, folds open).

### Numbers

- `stats`: tiles: `{"type": "stats", "columns": 2, "items": [{"label": "Steps", "value": "8,214", "icon": "figure.walk", "note": "+12%", "noteColor": "green"}]}`.
- `progress`: `{"type": "progress", "label": "Storage", "detail": "41 of 64 GB", "value": 41, "total": 64}`.
- `chart`: `{"type": "chart", "kind": "bar", "title": "This week", "points": [{"x": "Mon", "y": 3}, {"x": "Tue", "y": 5}]}`. Kinds: `bar line area points`. Add `"series": "name"` to points for several coloured series.
- `map`: `{"type": "map", "latitude": -33.86, "longitude": 151.21, "span": 0.05, "pins": [{"latitude": -33.86, "longitude": 151.21}]}`.

### Inputs

Every input has an `id`, a `label`, and a starting `value`. What the user enters is sent with the next `call` from that screen (see Actions). Only inputs the user changed are sent; a missing id means "unchanged".

- `field`: text. `placeholder`, `keyboard` (`number decimal email url phone`), `"secure": true`, `"multiline": true`, `"plain": true` (no autocorrect, for names and codes), `submit` (an action for the keyboard's Done key).
- `toggle`: on or off. With an `action`, it is called the moment the user flips it.
- `picker`: `"options": [{"title": "Low", "value": "low"}]`, `"style": "segmented"` for two to four short options. `action` runs on change.
- `slider`: `min`, `max`, `step`, `unit`. `stepper`: the same, with plus and minus buttons.
- `date`: `"mode": "date" | "time" | "datetime"`. Sent as `2026-03-14T09:30:00`.
- `photo`: lets the user pick a photo. Sent as a base64 JPEG string. `action` runs once it is picked.

Inputs may also have `icon`, `color` and `note` (small text under the label).

### Media

- `video`: `{"type": "video", "url": "/clip.mp4"}`.
- `web`: `{"type": "web", "url": "/widget.html", "height": 300}` or `"html": "<p>...</p>"`. A web page inside the screen, for the one thing no piece does. Use sparingly.

## Actions

An action is an object with a `type`. A plain string is short for opening that screen: `"action": "/screens/album/42"`.

- `open`: `{"type": "open", "screen": "/screens/album/42"}`. Add `"present": "sheet"` for a sheet that slides up (forms, pickers), or `"cover"` for full screen.
- `call`: `{"type": "call", "path": "/api/star", "body": {"id": "42"}}`. Satchel POSTs JSON to your server: your `body`, plus `"values": {...}` holding the screen's changed inputs.
- `prompt`: asks the user to type something first: `{"type": "prompt", "title": "New Playlist", "fields": [{"id": "name", "placeholder": "Name"}], "button": "Create", "then": {"type": "call", "path": "/api/playlists"}}`. What they type arrives in `values`.
- `play`: starts the player. See below.
- `queue`: `{"type": "queue", "tracks": [...], "next": true}` adds to the queue (`next` puts it straight after the current track).
- `player`: `{"type": "player", "command": "toggle"}`. Commands: `toggle pause resume next previous stop show`.
- `back`, `dismiss` (closes a sheet), `root` (back to the tab's first screen), `reload`, `tab` (`index`).
- `url`: `{"type": "url", "url": "https://..."}` opens Satchel's browser. `"external": true` opens the system instead.
- `share` (`text`, `url`), `copy` (`text`), `toast` (`text`, `icon`), `notify` (`title`, `body`: a system notification).
- `many`: `{"type": "many", "actions": [...]}` runs several in order.

Any action may carry:

- `confirm`: asks first. `{"title": "Delete playlist?", "message": "This cannot be undone.", "button": "Delete", "destructive": true}`. Always use it for deleting and anything that cannot be undone.
- `haptic`: `tap firm success warning error`.

### Answering a call

Answer `{}` and Satchel fetches the screen again, which is usually all you need. You may also answer:

- `{"toast": "Added to Liked Songs"}`: a small message.
- `{"error": "That name is taken"}`: shown as a failure. Nothing else happens.
- `{"then": {"type": "back"}}` or a list of actions: what to do next (close the sheet after saving, open the new item).
- `{"reload": false}`: do not fetch the screen again.
- `{"track": {...}}`: new details for a track in the player (see below).

## The player

For music, podcasts, radio, audiobooks: do not build your own controls. Hand tracks to Satchel's player:

```json
{"type": "play", "index": 2, "tracks": [
  {"id": "abc", "title": "Wonderful", "artist": "Ja Rule", "album": "R.U.L.E.",
   "artwork": "/art/abc.jpg", "url": "/stream/abc", "duration": 271}
]}
```

- `tracks`: the whole list in play order (the album, the playlist, the search results), and `index`: which to start on. So "next" and "previous" work. Add `"shuffle": true` to shuffle; leave `index` out and the first track is random too.
- `url`: where the audio is. Either a path on your server or a direct https address. It must be a format iOS plays: AAC/M4A, MP3, WAV, ALAC, or an HLS playlist. Not WebM, Opus or Ogg. If you serve the file yourself, you must support Range requests (answer 206 with `Content-Range` and `Accept-Ranges: bytes`) and send the right `Content-Type` and `Content-Length`, or it will not play.
- `duration` in seconds, if you know it.
- Satchel then shows a small player above the tab bar on every screen, a full player when it is tapped, and the lock screen and headphone controls. Playback continues when the user leaves the app or locks the phone.
- A track may carry `actions`, buttons shown in the full player: `[{"icon": "heart", "title": "Like", "action": {"type": "call", "path": "/api/star", "body": {"id": "abc"}}}]`, and a `menu` like a row's. When a call changes a track (it is now liked), answer with `"track": {...}` holding the track again with its new `actions` (`heart.fill`).
- To hear about playback, add `"player": {"events": "/api/player"}` to `/app`. Satchel POSTs `{"event": "started" | "finished", "id": "abc", "position": 0}`.

## A complete small example

```python
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

TASKS = [{"id": 1, "title": "Water the plants", "done": False}]

def home(q):
    rows = []
    for t in TASKS:
        if q and q.lower() not in t["title"].lower():
            continue
        rows.append({
            "type": "row", "title": t["title"], "check": t["done"], "chevron": False,
            "action": {"type": "call", "path": "/api/toggle", "body": {"id": t["id"]}, "haptic": "tap"},
            "swipe": [{"title": "Delete", "icon": "trash", "destructive": True,
                       "action": {"type": "call", "path": "/api/delete", "body": {"id": t["id"]}}}],
        })
    return {
        "title": "Tasks",
        "search": {"placeholder": "Search tasks"},
        "toolbar": [{"icon": "plus", "title": "Add", "action": {
            "type": "prompt", "title": "New Task", "fields": [{"id": "title", "placeholder": "What needs doing?"}],
            "button": "Add", "then": {"type": "call", "path": "/api/add"}}}],
        "items": rows,
        "empty": {"icon": "checkmark.circle", "title": "All done", "text": "Add a task with the plus button."},
    }

class Handler(BaseHTTPRequestHandler):
    def answer(self, data, code=200):
        body = json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urlparse(self.path)
        q = parse_qs(url.query).get("q", [""])[0]
        if url.path == "/app":
            self.answer({"tint": "green", "screen": "/screens/home"})
        elif url.path == "/screens/home":
            self.answer(home(q))
        else:
            self.answer({"error": "not found"}, 404)

    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        data = json.loads(self.rfile.read(length) or b"{}")
        values = data.get("values", {})
        if self.path == "/api/add":
            title = (values.get("title") or "").strip()
            if not title:
                return self.answer({"error": "Give the task a name."})
            TASKS.append({"id": max([t["id"] for t in TASKS] + [0]) + 1, "title": title, "done": False})
        elif self.path == "/api/toggle":
            for t in TASKS:
                if t["id"] == data.get("id"):
                    t["done"] = not t["done"]
        elif self.path == "/api/delete":
            TASKS[:] = [t for t in TASKS if t["id"] != data.get("id")]
        self.answer({})

    def log_message(self, *args):
        pass

print("listening on 8091", flush=True)
ThreadingHTTPServer(("127.0.0.1", 8091), Handler).serve_forever()
```

(A real app saves its data to a file in its folder as it changes.)

## Making it feel right

- Put the thing people came for first. No welcome screens, no explanations of the app inside the app.
- Three to five tabs at most, each a noun: Home, Search, Library.
- A row's tap does the obvious thing (play it, open it). Everything else goes in its `menu`, `swipe`, or one accessory button.
- Use sheets for creating and editing, then answer the save with `{"then": {"type": "dismiss"}}`.
- Use `section` headings, short. Leave out a heading when the screen's title already says it.
- Pictures: serve them from your own server, small (about 300 pixels wide for rows and cards), and cache anything you fetch from elsewhere.
- Do not put controls for the player in your screens. Satchel shows them.
- Keep every screen's answer small. For long lists, send the first 100 and a "Show More" row that opens the rest.

## Test before you finish

In addition to the app-builder tests:

1. `wget -q -O - http://localhost:<port>/app | python3 -m json.tool` must print valid JSON.
2. Do the same for every screen in `tabs`, and for one detail screen. Check each piece has a `type` from this skill, spelled exactly.
3. POST to one `call` path and check it answers JSON: `wget -q -O - --header 'Content-Type: application/json' --post-data '{}' http://localhost:<port>/api/...`
4. For a player: `wget -q -S --header 'Range: bytes=0-99' -O /dev/null http://localhost:<port>/stream/<id>` must show `206` and a `Content-Range` header.

You cannot see the app as the user will. Say so, and ask them to open it and tell you what looks wrong.

## When a native app shows an error

The user may send you what Satchel showed: a path and what it answered. Fetch that path yourself, read the answer, and fix the server so it answers valid JSON in the shapes above. An "Unknown piece" line means a `type` that is not in this skill.
"""#

    // MARK: addon-builder

    static let addonBuilderVersion = "1.1.0"
    static let addonBuilder = #"""
---
name: addon-builder
version: 1.1.0
description: Build or change a Satchel browser add-on, a small script and stylesheet that Satchel's browser applies to pages the user visits. Use when the user asks to build, make, change or fix a browser add-on, or mentions /var/minis/shared/addons.
---

# Add-on Builder

A Satchel add-on changes pages in Satchel's own browser: it can hide things, restyle a page, or add a small behaviour. It is a script and a stylesheet, nothing more. It cannot read other tabs or run in the background, and it has no network filter of its own: it can only change what the page itself does.

## Before you write anything

1. Say in two or three lines what the add-on will do and on which sites.
2. If the request is a big job (porting an existing browser extension, or more than a few hundred lines), do not start. Describe a small first version and what it leaves out, and wait for the user's answer.
3. Never copy another project's code wholesale. Read how it works and write the small part this add-on needs.

## Where an add-on lives

`/var/minis/shared/addons/<short-name>/`, with:

- `addon.json`:

```json
{
  "name": "Hide cookie banners",
  "description": "Removes consent pop-ups when a page loads",
  "matches": ["example.com"],
  "contacts": [],
  "runAt": "end",
  "allFrames": false
}
```

  - `matches`: the sites it applies to. A site also covers its subdomains. Use `["*"]` for every site.
  - `contacts`: every server the add-on sends requests to. Empty if it works entirely inside the page. The user is shown this list before switching the add-on on, so it must be complete and true.
  - `runAt` (optional): `"end"` (the default) runs the script once the page's structure exists. `"start"` runs it before any of the page's own scripts. See "How it runs".
  - `allFrames` (optional): `true` also applies the add-on inside frames within the page, such as embedded players. Leave it `false` unless the thing to change is inside a frame.
- `script.js` (optional): JavaScript run on each matching page.
- `style.css` (optional): CSS added to each matching page.

## How it runs

- Satchel installs the add-on into the browser itself, so it applies to every page a tab loads, in every tab, without fail and before the page is drawn.
- The stylesheet is applied first, before anything is shown. It is applied even if the script has a mistake in it.
- The script runs once per page. With `"runAt": "end"` it runs when the page's structure exists (the DOMContentLoaded moment), so `document.body` and the page's first elements are there. This is right for almost every add-on.
- With `"runAt": "start"` it runs before the page's own scripts. Use this only when the add-on must change what the page's code sees, for example wrapping `fetch`, `XMLHttpRequest` or `JSON.parse` to drop unwanted data. At that moment `document.body` and `document.head` do not exist: touch the page only from a `DOMContentLoaded` listener or a `MutationObserver`.
- Pages change after loading. To keep hiding or changing things, use a `MutationObserver`, and keep its work cheap.
- Sites that change pages without reloading (YouTube, most web apps) do not run the script again. Watch for the change yourself: listen for the site's navigation events or observe the address.
- Prefer CSS for hiding things: it applies at once and does not flicker. Use `display: none !important`. Hide the outer container, not only the ad inside it, so no empty box is left behind.
- Keep it small and self-contained. No libraries.

## Network

Make network requests only if the add-on cannot do its job without them. List every server in `contacts`. Send nothing about the user or the page beyond what the job needs.

## Test before you finish

Open a matching page in your browser tool, run the script there, and check that it does what was asked and breaks nothing obvious. If a selector matches nothing, look at the page again instead of guessing more selectors. Stop after three failed attempts and tell the user what is in the way.

## Finishing

Tell the user the add-on is saved, what it does, and which servers it contacts if any. New add-ons arrive switched off: the user switches it on in the browser's Add-ons list, and the page reloads by itself when they close that list.
"""#
}
