# CommandBridge

The remote control of the home menu bar apps: **CameraBar** (cameras and lamp), **PresenceBar** (who is home)
and **HeaterBar** (temperatures, heaters and the salon's Nest). With it you can:

- **ask the Echo** ("Alexa, qui est à la maison ?", "Alexa, chauffage salon 19 degrés"),
- **get the camera alerts on your phone**: when CameraBar sees a person or a vehicle, CommandBridge sends its
  picture to your Telegram chat,
- **type commands in that Telegram chat** (`/photo`, `/heat salon 20`),
- **hear the house on the Echo** without asking: a person in the driveway, someone coming home or leaving,
  the salon's heating starting.

It runs in the background, with no window and no menu bar icon. It was named AlexaBridge until 2026-11-28.

## Starting and stopping

```sh
./build.sh                  # builds build/CommandBridge.app (--run to launch it)
open build/CommandBridge.app
pkill -x CommandBridge      # stop it
```

Nothing starts it automatically: open it again after a restart of the Mac. When it is off, the Echo and the
Telegram chat don't answer, and **no camera alerts reach your phone**. CameraBar, PresenceBar and HeaterBar
otherwise work as before: CameraBar keeps recording, and tries the alert again at the next motion of the same
incident.

A command for an app works only while that app runs. Otherwise the answer says so ("CameraBar n'est pas
lancé" on the Echo).

## Talking to the Echo

Start the sentence with "Alexa" and put the subject word in it: **caméra**, **chauffage** / **température**,
**qui est à la maison**, or **statut** / **bilan** for all of it. The first of these words in the sentence picks the app; any other sentence is left
to Alexa as usual.

| Say | You get |
|---|---|
| Alexa, quoi de neuf caméras | today's incidents and the last one |
| Alexa, caméras en pause / caméras reprise | motion detection paused or resumed on all cameras |
| Alexa, qui est à la maison | who is home, and who is away since when |
| Alexa, statut maison (or bilan) | who is home, the cameras and today's incidents, the temperatures |
| Alexa, température (or température bureau) | every room's temperature and heater, or one room's |
| Alexa, chauffage bureau éteint / allumé | eco mode on (what it does is set in HeaterBar), or out of eco (switched on if it was off) |
| Alexa, chauffage salon 19 degrés | the target set (bureau, salle de bain, or the salon's Nest) |

Every sentence and every answer is in [COMMANDS.md](COMMANDS.md).

What to expect:

- The answer comes **10–15 s** after you speak. Alexa first says "Je ne sais pas comment vous aider" (it doesn't
  know the sentence itself), then the answer follows.
- Heater commands are done at once, with no confirmation. You hear "C'est fait : …" once the heater has accepted,
  or "Le chauffage n'a pas accepté : …".
- A sentence repeated within 15 s (said again while waiting) is answered once.

## Camera alerts in Telegram

When CameraBar recognises a person or a vehicle, you get one Telegram message per incident, for example
"Person: Driveway", with the time and the picture. CameraBar decides when to alert (and has the on/off switch);
CommandBridge sends it, with two buttons under the picture:

- **▶️ Video**: the incident's video, as an answer to the alert. While the incident is still being filmed, a notice
  says so and the video comes when it ends.
- **🚫 False alarm**: CameraBar keeps the incident as a false alarm (an example for tuning the detection). The
  button becomes "✅ False alarm (tap to undo)".

Set the bot up once:

1. In Telegram, talk to **@BotFather**, send `/newbot` and pick a name.
2. Quit CommandBridge (`pkill -x CommandBridge`), then run `./telegram-setup.sh` in a terminal. Paste the bot's
   token when asked (it isn't shown), then send your bot a message.
3. Start CommandBridge again and test: `build/CommandBridge.app/Contents/MacOS/CommandBridge test-alert 30` sends
   the live camera picture as an alert in 30 seconds, which gives you time to lock your phone.

## Typing in Telegram

The same chat is also a remote. Type `/` for the menu; the replies are in English.

| Command | Answer |
|---|---|
| `/photo`, `/photo 2` | a live picture of the 4 cameras, or of one camera at twice the size |
| `/status` | cameras, lamp, today's incidents (a false alarm says so), who is home, temperatures |
| `/video` | the video of the latest incident with a person or vehicle (for another one, its alert's Video button) |
| `/home` | who is home |
| `/heat` | temperatures and heaters |
| `/heat office on`, `/heat bathroom off`, `/heat salon 20` | a heater switched, or its target set (salon = the Nest), at once |
| `/heat salon off`, `/heat salon on` | the Nest's eco mode on or off (back to its program): it is never switched off |
| `/lamp`, `/lamp on`, `/lamp off` | the Wi-Fi lamp |
| `/pause`, `/pause 1`, `/resume`, `/resume 1` | motion detection, on all cameras or one |
| `/help` | the list of commands |

- Only that chat is answered; messages from any other chat are ignored and logged.
- A command sent while CommandBridge was off is dropped if it is more than 2 minutes old when CommandBridge reads it.

## What the Echo says by itself

| When | The Echo says |
|---|---|
| CameraBar first recognises a person, vehicle, cat or dog (if its iPhone alerts are on) | "Personne détectée dans l'allée." |
| PresenceBar sees someone come home or leave | "Bienvenue …" / "Au revoir …" |
| The salon's Nest starts heating | "Le chauffage du salon démarre : 18,6 degrés, consigne 19." |

- Nothing is said during the **quiet hours** (22:00–07:00).
- Camera alerts wait 30 s after the previous alert. Greetings and the heating start don't, so a camera alert just
  before can't swallow them.
- Greetings come when PresenceBar notices the phone on the Wi-Fi: it checks every 5 minutes, and a phone can take
  a minute or two to rejoin, so expect a "Bienvenue" a few minutes after someone walks in.
- Names are said the way `spoken_names` (below) has them, e.g. a short name as the full one.

### The salon's eco follows who is home

When PresenceBar says nobody is home any more, CommandBridge switches the salon Nest's eco on in HeaterBar
(`do HeaterBar set_eco {"heater": "Living room", "on": true}`). When someone is back, it switches eco off, and the
Nest goes back to its program. What eco does (its temperature, how long it holds) is up to HeaterBar. HeaterBar asks
no app who is home.

- Eco is sent only when that changes, also across restarts, so a temperature set by hand for a guest without a
  phone isn't undone.
- Each one is in the log ("eco for HeaterBar …", with HeaterBar's answer).
- Nothing is sent when PresenceBar can't read the router, or its result is over 25 minutes old.

## When something doesn't work

The log has every sentence heard with its answer, every alert (also the ones dropped and why) and every
Telegram command:

```sh
grep -iE 'heard|alert|telegram' ~/Library/Logs/CommandBridge.log
```

- **No answer at all:** is CommandBridge running (`pgrep -x CommandBridge`)? Was the sentence heard (`heard` below)?
  A sentence logged as "(not for us)" had none of the subject words.
- **"… n'est pas lancé" / "… ne répond pas":** open that app.
- **An alert not spoken:** quiet hours, or the 30 s camera gap; the log says which.
- **No camera alert on the phone:** is CommandBridge running? CameraBar's log (`events/watch.log`) says
  "notification failed: CommandBridge is not running" when it wasn't.
- **Telegram silent:** only one program may read the bot at a time; stop CommandBridge before running
  `./telegram-setup.sh`.

Test commands, run from this folder:

```sh
A=build/CommandBridge.app/Contents/MacOS/CommandBridge
$A say "Bonjour"                  # speak on the Echo now (ignores quiet hours)
$A heard                          # the last sentence the Echo heard
$A history                        # the Echo's last hour: what was heard and what Alexa replied
$A devices                        # the Alexa devices on the account
$A ask "quoi de neuf caméras"     # what the running CommandBridge would answer (nothing is spoken)
$A alert "Test"                   # an alert through the running CommandBridge (quiet hours and gap apply)
$A get HeaterBar                  # an app's current state, as JSON
$A telegram "/heat"               # what a Telegram command answers (it runs; nothing is sent to Telegram)
$A test-alert 30                  # a real test alert in the Telegram chat, in 30 s (CameraBar must run); its
                                  # buttons act on today's latest incident with a person or vehicle
```

## Settings

`~/.config/home-alexa/config.json` (private, chmod 600):

| Key | What it sets |
|---|---|
| `device` | the Echo that listens and speaks ("Home Echo"). It is then recognised by its serial number, so renaming it in the Alexa app changes nothing |
| `quiet_hours` | when alerts are not spoken ("22:00-07:00") |
| `alert_gap_seconds` | the wait between camera alerts (30) |
| `poll_seconds` | how often the Echo's history is read (10) |
| `routes` | the subject words of each app (lower case, without accents) |
| `spoken_names` | how a name from PresenceBar is said |
| `amazon`, `locale`, `refresh_token` | the Amazon account (amazon.fr: amazon.com.be has no Alexa API) |

`~/.config/home-alexa/telegram.json` (private, chmod 600): the Telegram bot, `telegram_token` and `telegram_chat`,
written by `./telegram-setup.sh`. Until 29/11 they were in CameraBar's `notify/notify.json`.

The Amazon refresh token was obtained once with alexa-cookie2 (`alexa-cookie-cli`, through a local login proxy).
It stays valid until the Amazon password changes or the device is removed from the account; a new one needs that
tool again.

## API (AppLink)

CommandBridge's public API, for the other apps on this Mac. It runs over [AppLink](#applink): distributed
notifications, no port, no server, nothing reachable from the network. The handlers are in `Sources/Bridge.swift`.
From a shell: `CommandBridge get CommandBridge`, or `CommandBridge ask "…"` / `alert "…"` (see
[When something doesn't work](#when-something-doesnt-work)).

### Reading: `get CommandBridge`

```json
{
  "api": 1,
  "device": "Home Echo",
  "amazon": "amazon.fr",
  "quiet_hours": "22:00-07:00",
  "quiet_now": false,
  "listening": true,
  "error": null
}
```

`listening` is true once the Echo's voice history has been read; `error` says why the last read failed.

### Actions: `do CommandBridge <action> {args}`

| Action | Args | What it does |
|---|---|---|
| `say` | `{"text": "Bonjour", "alert": true}` | Speaks the text on the Echo. With `"alert": true` it is an alert: not during the quiet hours, and not within 30 s of the previous alert. Answers `{}` at once. |
| `ask` | `{"text": "quoi de neuf caméras"}` | What CommandBridge would answer to that sentence, without speaking: `{"app": "CameraBar", "answer": "…"}`, or `{"app": null}` when no keyword matches. |
| `alert` | `{"file", "title", "text", "incident", "filename"}` | Sends a picture to the Telegram chat, with the **Video** and **False alarm** buttons when `incident` is an incident id. The answer comes once Telegram took it, or fails saying why. |

`alert` is CameraBar's: `file` must be a temporary `camerabar-alert-*.jpg` in the shared temporary folder, and
CommandBridge deletes it once read. Any other file is refused.

### Events it reacts to

CommandBridge sends no events. It listens to these, and every spoken alert comes from one of them; it never checks
the apps on a timer.

| From | Event | What it does |
|---|---|---|
| CameraBar | `incident` | "Personne détectée dans l'allée." |
| CameraBar | `picture` | "Les caméras n'ont plus d'image…", then "Les caméras ont de nouveau une image." |
| PresenceBar | `change` | "Bienvenue …" / "Au revoir …"; also the salon's eco (see [The salon's eco follows who is home](#the-salons-eco-follows-who-is-home)) |
| HeaterBar | `heating` | "Le chauffage du salon démarre…" |
| HeaterBar | `power` | "Le chauffage de la salle de bain vient d'être allumé, sur l'appareil ou dans l'app Philips…" (only switches made at the heater or in the Philips app) |
| HeaterBar | `air` | "L'air de la chambre est à renouveler…", then "… est renouvelé" |
| HeaterBar | `frost` | "Il gèle dehors…" |
| HeaterBar | `fire` | "Le feu du salon s'éteint…" |

The exact sentences and rules are in [COMMANDS.md](COMMANDS.md). The apps' own APIs are in their READMEs:
[CameraBar](https://github.com/frichez/CameraBar#api-applink),
[HeaterBar](https://github.com/frichez/HeaterBar#api-applink),
[PresenceBar](https://github.com/frichez/PresenceBar#api).

## How it is built

- **Echo:** the unofficial Alexa web API (a Swift port of adn77's `alexa_remote_control.sh` v0.23). Every 10 s it
  reads the Echo's voice history and speaks through Alexa's "Speak" action. The Amazon cookies are renewed every
  24 h, or when Amazon refuses them; they are kept in `~/.config/home-alexa/session.json` (chmod 600) and never
  logged, nor is the token.
- **Telegram:** long polling of the bot (`TelegramBot.swift`, `TelegramCommands.swift`): outgoing connections only,
  nothing to open on the router. CameraBar's alerts come as `do CommandBridge alert {"file", "title", "text",
  "incident"}`: the picture is a temporary `camerabar-alert-*.jpg` that CommandBridge sends as a photo and deletes;
  the answer tells CameraBar whether Telegram took it. The buttons are an inline keyboard whose data is `v:`, `f:`
  or `u:` (undo) + the incident id; a tap comes back as a `callback_query` and turns into `do CameraBar video` or
  `false_alarm`.
- **All the command handling is here**, one file per app (`CameraVoice.swift`, `PresenceVoice.swift`,
  `HeaterVoice.swift`, with `Speech.swift` for the French, and `TelegramCommands.swift`). They turn a command into
  AppLink calls and the answers into French or English. The apps know nothing about voice or Telegram.
- 100% Swift, no packages.

### AppLink

A small general-purpose API between the apps on this Mac, over distributed notifications: no ports, no server.
`Sources/AppLink.swift` is the master copy; the same file is in CameraBar, PresenceBar and HeaterBar.

| Call | Meaning |
|---|---|
| `AppLink.get("PresenceBar", args)` | the app's state, as a JSON object |
| `AppLink.perform("CameraBar", "pause", args)` | an action; the answer comes when it is done (or failed) |
| `AppLink.send(event: "incident", body)` | an event for whoever listens; `AppLink.onEvent(from:)` receives them |
| `AppLink.serve(get:perform:)` | how an app offers its state and actions |

Every answer has `"api": 1`. If the other app isn't running, a call fails at once with "not running", so nothing
waits. What each app offers is in its README ("API"); CommandBridge's own is in
[API (AppLink)](#api-applink) above.

Each notification is `be.home.applink.request` (object: the target app), `.response` (object: the requester,
`app.pid`) or `.event` (object: the source app). Arguments and answers travel as JSON strings.
