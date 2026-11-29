# CommandBridge

The remote of the menu bar apps CameraBar, PresenceBar and HeaterBar: by voice on the Echo, and by typed
commands in a Telegram chat (named AlexaBridge until 2026-11-28). It is a background app with no window and no
menu bar icon. It speaks on an Echo and listens to what the Echo heard, through the
unofficial Alexa web API (a Swift port of adn77's `alexa_remote_control.sh` v0.23). 100% Swift, no packages.

```sh
./build.sh              # builds build/CommandBridge.app (--run to launch it)
open build/CommandBridge.app
pkill -x CommandBridge    # stop it
```

Nothing starts it automatically. If it isn't running, the three apps carry on exactly as before.

Everything you can say, and what it does: [COMMANDS.md](COMMANDS.md).

## How it works

- Every 10 s it reads the Echo's voice history (amazon.fr). Each new sentence goes to the app whose keyword
  comes **first** in it: "caméra…" → CameraBar, "chauffage…" / "température…" → HeaterBar,
  "qui est à la maison" → PresenceBar. Other sentences are ignored. Alexa still says
  "Je ne sais pas comment vous aider" first, then the answer is spoken.
- **All the voice handling is here**: one file per app (`PresenceVoice.swift`, `CameraVoice.swift`,
  `HeaterVoice.swift`, with `Speech.swift` for the French). They turn a sentence into AppLink calls to the app
  and the JSON answer into French. The apps know nothing about voice.
- HeaterBar commands are done at once, with no confirmation; the answer says once the heater accepted.
- CameraBar's `incident` event becomes a spoken alert, PresenceBar's `change` event "Bienvenue …" /
  "Au revoir …", and HeaterBar's `heating` event "Le chauffage du salon démarre …". Alerts are dropped during quiet hours and within 30 s of
  the previous alert. Answers are always spoken.
- If an app is not running, the Echo says "CameraBar n'est pas lancé"; if it doesn't answer, "… ne répond pas".
- The Amazon cookies are renewed every 24 h, or when Amazon refuses them.

## Telegram commands

The chat of CameraBar's alert bot is also a remote for the three apps (`TelegramBot.swift`,
`TelegramCommands.swift`, replies in English). Type `/` in the chat for the menu:

| Command | Answer |
|---|---|
| `/photo`, `/photo 2` | CameraBar's live picture: the 4 cameras, or one camera at twice the size |
| `/status` | cameras, lamp, today's incidents, who is home, temperatures |
| `/home` | who is home (PresenceBar) |
| `/heat` | temperatures and heaters (HeaterBar) |
| `/heat office on`, `/heat bathroom off`, `/heat salon 20` | switch a heater or set its target (salon = the Nest), at once |
| `/lamp`, `/lamp on`, `/lamp off` | the Wi-Fi lamp, through CameraBar |
| `/pause`, `/pause 1`, `/resume`, `/resume 1` | CameraBar's motion detection, all cameras or one |

- The bot token and chat id are CameraBar's (`telegram_token`, `telegram_chat` in
  `~/Projects/home-cameras/notify/notify.json`); CameraBar still sends its alerts itself.
- CommandBridge long-polls Telegram: outgoing only, nothing to open on the router. Telegram allows one reader per
  bot, so nothing else may poll it while CommandBridge runs (`notify/telegram-setup.sh` does once: stop CommandBridge
  first).
- Only that chat is answered; other chats are ignored and logged. Commands older than 2 minutes (sent while
  CommandBridge was off) are dropped.
- The commands work only while CommandBridge runs, and each app's while that app runs.

## AppLink

A small general-purpose API between the apps on this Mac, over distributed notifications: no ports, no server.
`Sources/AppLink.swift` is the master copy; the same file is in CameraBar, PresenceBar and HeaterBar.

| Call | Meaning |
|---|---|
| `AppLink.get("PresenceBar", args)` | the app's state, as a JSON object |
| `AppLink.perform("CameraBar", "pause", args)` | an action; the answer comes when it is done (or failed) |
| `AppLink.send(event: "incident", body)` | an event for whoever listens; `AppLink.onEvent(from:)` receives them |
| `AppLink.serve(get:perform:)` | how an app offers its state and actions |

Every answer has `"api": 1`. If the other app isn't running, a call fails at once with "not running", so
nothing waits. What each app offers is in its README ("API"). CommandBridge itself offers `get` (its status)
and `do say {"text", "alert"}` so any app can speak on the Echo.

Each notification is `be.home.applink.request` (object: the target app), `.response` (object: the requester,
`app.pid`) or `.event` (object: the source app). Arguments and answers travel as JSON strings.

## Files

- `~/.config/home-alexa/config.json` (chmod 600): `refresh_token`, `amazon` (amazon.fr; amazon.com.be has
  no Alexa API), `device` ("Home Echo"; the Echo is then recognised by its serial number, so a later rename in the Alexa app changes nothing), `locale`, `quiet_hours` ("22:00-07:00"), `poll_seconds`,
  `alert_gap_seconds`, `routes` (app + keywords, lower case without accents), `spoken_names`
  (how a name from PresenceBar is said, e.g. a short name to the full one).
- `~/.config/home-alexa/session.json` (chmod 600): cookies, customer id, device ids.
- `~/Library/Logs/CommandBridge.log`. The token and cookies are never logged.

The refresh token was obtained once with alexa-cookie2 (`alexa-cookie-cli`, through a local login proxy).
It stays valid until the Amazon password changes or the device is removed from the account. A new one needs
that tool again.

## Test commands

```sh
A=build/CommandBridge.app/Contents/MacOS/CommandBridge
$A say "Bonjour"                  # speak now (ignores quiet hours)
$A heard                          # last sentence the Echo heard
$A history                        # the Echo's entries of the last hour, with their record keys
$A devices                        # Alexa devices on the account
$A ask "quoi de neuf caméras"     # the running bridge answers as if heard (nothing spoken)
$A alert "Test"                   # an alert through the running bridge (quiet hours, 30 s gap)
$A get HeaterBar                  # any app's AppLink state, as JSON
$A telegram "/heat"               # what a Telegram command answers (it runs; nothing is sent to Telegram)
```
