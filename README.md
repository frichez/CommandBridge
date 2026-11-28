# AlexaBridge

One shared Alexa link for the menu bar apps CameraBar, PresenceBar and HeaterBar. It is a background app
with no window and no menu bar icon. It speaks on an Echo and listens to what the Echo heard. It uses the
unofficial Alexa web API (a Swift port of adn77's `alexa_remote_control.sh` v0.23). 100% Swift, no packages.

```sh
./build.sh              # builds build/AlexaBridge.app (--run to launch it)
open build/AlexaBridge.app
pkill -x AlexaBridge    # stop it
```

Nothing starts it automatically. If it isn't running, the three apps carry on exactly as before.

Everything you can say, and what it does: [COMMANDS.md](COMMANDS.md).

## How it works

- Every 10 s it reads the Echo's voice history (amazon.fr). Each new sentence goes to the app whose keyword
  comes **first** in it: "caméra…" → CameraBar, "chauffage…" / "température…" → HeaterBar,
  "qui est à la maison" → PresenceBar. Other sentences are ignored. Alexa still says
  "Je ne sais pas comment vous aider" first, then the app's answer is spoken.
- Apps talk to it with distributed notifications (`be.home.alexa.say`, `.command`, `.reply`) through the
  same small `AlexaLink.swift` in each app: `AlexaLink.say(text)` and `AlexaLink.onCommand { text in answer }`.
- Alerts (`say`) are dropped during quiet hours and within 30 s of the previous alert. Answers are always spoken.
- If the app is not running, the Echo says "CameraBar n'est pas lancé". If it doesn't answer within 10 s,
  it says "… ne répond pas".
- The Amazon cookies are renewed every 24 h, or when Amazon refuses them.

## Files

- `~/.config/home-alexa/config.json` (chmod 600): `refresh_token`, `amazon` (amazon.fr; amazon.com.be has
  no Alexa API), `device` ("Salon Echo"), `locale`, `quiet_hours` ("22:00-07:00"), `poll_seconds`,
  `alert_gap_seconds`, `routes` (app + keywords, lower case without accents).
- `~/.config/home-alexa/session.json` (chmod 600): cookies, customer id, device ids.
- `~/Library/Logs/AlexaBridge.log`. The token and cookies are never logged.

The refresh token was obtained once with alexa-cookie2 (`alexa-cookie-cli`, through a local login proxy).
It stays valid until the Amazon password changes or the device is removed from the account. A new one needs
that tool again.

## Test commands

```sh
A=build/AlexaBridge.app/Contents/MacOS/AlexaBridge
$A say "Bonjour"                  # speak now (ignores quiet hours)
$A heard                          # last sentence the Echo heard
$A devices                        # Alexa devices on the account
$A ask "quoi de neuf caméras"     # route to the app, print its answer (nothing spoken, no Amazon)
$A alert "Test"                   # an alert as an app sends it, through the running bridge
```
