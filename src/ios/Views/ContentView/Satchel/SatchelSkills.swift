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
    ]

    // MARK: Messages

    static let buildAppPrompt = "Use the app-builder skill to build me a Satchel app.\n\nWhat I want: "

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

    static let appBuilderVersion = "1.2.0"
    static let appBuilder = #"""
---
name: app-builder
version: 1.2.0
description: Build, change or repair a Satchel app, a small web app that runs in the Linux system on the user's device and opens full screen from the Apps screen. Use when the user asks to build, make, change or fix a Satchel app, or mentions /var/minis/shared/apps.
---

# App Builder

A Satchel app is a small web server in the Linux system on the user's phone or tablet, plus the page it serves. The user starts it from the Apps screen. Satchel runs its start command, waits for its address to answer, and shows the page full screen.

## Before you write anything

1. Say in two or three lines what you will build, what it will be written in, and what it needs installed.
2. If the request is large (several screens, accounts, sync, anything you would expect to take more than about 200 lines), do not start. Describe a small first version and what it leaves out, and wait for the user's answer.
3. If the request is small, go straight ahead after step 1.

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
