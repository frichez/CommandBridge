# Alexa commands

Everything the Echo (Home Echo) understands through CommandBridge, and what each one does.
Say "Alexa, …" and wait about 10–15 s. Alexa first says "Je ne sais pas comment vous aider",
then the answer comes.

All of it is in CommandBridge: `Sources/PresenceVoice.swift`, `CameraVoice.swift`, `HeaterVoice.swift`, `StatusVoice.swift`
(and `Speech.swift`), which call the apps' AppLink API. Keep this file up to date whenever those files
or the keywords in `~/.config/home-alexa/config.json` change.

The same apps also take typed commands in the Telegram chat (`/photo`, `/status`, `/heat office on`, …):
see "Telegram commands" in [README.md](README.md).

## Which app gets the sentence

The keyword that comes **first** in the sentence picks the app. Words are compared in lower case
and without accents. A sentence with none of these keywords is ignored, and Alexa answers it as usual.

| Keyword | App |
|---|---|
| caméra, caméras | CameraBar |
| chauffage, température, radiateur | HeaterBar |
| qui est à la maison, qui est la maison, qui est chez nous, qui est présent | PresenceBar |
| statut, status, bilan, état de la maison, état maison | all three (global status) |

The same sentence heard again within 15 s (said twice while waiting) is answered once.

If the app isn't running, the Echo says "CameraBar n'est pas lancé". If it doesn't answer,
the Echo says "CameraBar ne répond pas".

## Global status

Code: `Sources/StatusVoice.swift` (AppLink: `get PresenceBar`, `get CameraBar`, `get HeaterBar`)

| You say | What happens | Changes something |
|---|---|---|
| Alexa, statut maison (also: bilan, état de la maison) | One answer: who is home (as "qui est à la maison"), the cameras (all watching, or which are paused and why; a missing picture; alerts switched off), today's incidents (as "quoi de neuf caméras"), every room's temperature, which heaters are on and heating, and any room whose air needs renewing ("Températures : bureau 18,8, salle de bain 19,5, salon 20,4, chambre 17,5, dehors 5,7 degrés. Chauffage allumé : salon.") | No |

An app that isn't running only drops its part ("CameraBar n'est pas lancé.").

## CameraBar

Code: `Sources/CameraVoice.swift` (AppLink: `get CameraBar`, `do pause / resume`)

| You say | What happens | Changes something |
|---|---|---|
| Alexa, quoi de neuf caméras (also: du nouveau, résumé, incident) | Today's real incidents: how many and the last one ("1 incident aujourd'hui. Dernier à 08 heures 57 : personne dans le salon.") | No |
| Alexa, caméras en pause (also: arrête, stop, coupe) | Pauses motion detection on all 4 cameras. "Caméras en pause." | Yes |
| Alexa, caméras reprise (also: reprends, relance, active, surveille, remets) | Resumes every paused camera. "Caméras relancées." | Yes |
| Alexa, caméras … (anything else) | "Pour les caméras, dites : quoi de neuf, en pause, ou reprise." | No |

## PresenceBar

Code: `Sources/PresenceVoice.swift` (AppLink: `get PresenceBar`)

| You say | What happens | Changes something |
|---|---|---|
| Alexa, qui est à la maison | Who is home and who is away since when, from the last router check ("À la maison : … Absent : … depuis 10 heures 08."). Adds the check time if it is older than 15 min, and says so if PresenceBar is paused. Names are said as `spoken_names` in `config.json` has them (e.g. a short name → the full one), else as PresenceBar has them. | No (never starts a check) |

## HeaterBar

Code: `Sources/HeaterVoice.swift` (AppLink: `get HeaterBar`, `do set_power / set_target`)

Alexa's own room groups are named in English ("Office", "Living room") so that "bureau" and "salon" don't
clash with them; avoid French room names for Alexa groups or devices.

Rooms: bureau, salle de bain (also: salle de bains, salle d'eau), salon (also: séjour),
chambre, dehors (also: extérieur). The bureau and salle de bain Philips heaters and the salon's Nest
can be switched (Philips 5–37°, Nest 9–32°). The chambre (Netatmo) and dehors are read-only.

"Allumé / éteint" switches heating on or off and keeps the target (AppLink `set_power`). "N degrés" sets
the temperature to reach (`set_target`); on the Nest it also asks for heating mode, as the panel does.
Air quality comes from HeaterBar's `get`: the CO2 of the Netatmo modules (salon: the main module; chambre: the
extra module) gives "air bon" under 1000 ppm, "air moyen" under 1500, else "air mauvais, à aérer"; the humidity
comes from the Nest (salon), the Netatmo (chambre) and the desk thermometer (bureau, while it is recent). Outside
humidity is not said. In the global status, only a room at 1500 ppm or more is named ("Air à renouveler : chambre.").

Every command is done at once, with no confirmation. The answer comes once the heater accepted:
"C'est fait : …", or "Le chauffage n'a pas accepté : …".

| You say | What happens | Changes something |
|---|---|---|
| Alexa, température / Alexa, chauffage | All rooms: temperature, heater on/off, target, whether it is heating, and outside. Where known, also the humidity and the air quality ("Chambre 17,5 degrés, humidité 71 pour cent, CO2 2033, air mauvais, à aérer.") | No |
| Alexa, température bureau (or any room) | That room only | No |
| Alexa, chauffage bureau éteint (also: éteins, arrête, coupe, stop) | Switches HeaterBar's eco mode on (`set_eco`): what eco does is chosen in HeaterBar (the card's leaf menu). "C'est fait : chauffage du bureau en mode éco." A heater with no eco chosen stays as it is: "… n'a pas de mode éco réglé : choisissez-le dans HeaterBar." | Yes |
| Alexa, chauffage bureau allumé (also: allume, démarre, mets en marche, en route) | Out of eco if it is in eco ("… hors mode éco"), else switched on ("C'est fait : chauffage du bureau allumé.") | Yes |
| Alexa, chauffage bureau à 20 degrés (digits or words like "vingt et un") | Sets the target at once | Yes |
| Alexa, chauffage salon 18 degrés | The salon's Nest target (9–32°) | Yes |
| Alexa, chauffage salon éteint / salon allumé | The same eco mode; the Nest is never switched off: "allumé" ends eco, back to the program ("C'est fait : chauffage du salon en mode éco." / "… sur son programme.") | Yes |
| Alexa, chauffage chambre 21 degrés | "Je ne commande que le chauffage du bureau, le chauffage de la salle de bain et le chauffage du salon." | No |

## Spoken alerts (nobody asked)

| From | When | What the Echo says |
|---|---|---|
| CameraBar (`incident` event) | Once per incident, when a person, vehicle, cat or dog is first recognised, if iPhone alerts are on | "Personne détectée dans l'allée." (salon, jardin, terrasse, allée for cameras 1–4) |
| PresenceBar (`change` event) | Each time someone comes home or leaves, as soon as PresenceBar sees it (checks every 5 min) | "Bienvenue Alice." / "Au revoir Bob." (several at once: "Bienvenue Alice et Bob."), names as in `spoken_names` |
| PresenceBar (`change` event) | Nobody home any more, or someone back (checked after each batch of changes, and at launch) | Nothing said: `do HeaterBar set_eco {"heater": "Living room", "on"}` (`Sources/HouseAway.swift`), so the salon's Nest is in eco mode while nobody is home |
| HeaterBar (`heating` event) | When the salon's Nest starts heating (the boiler; seen within about a minute) | "Le chauffage du salon démarre : 18,6 degrés, consigne 19." (a stop is not said) |
| HeaterBar (`air` event) | The Netatmo CO2 of the salon or the chambre reaches 1500 ppm (read every 10 min), then falls back under 1000 | "L'air de la chambre est à renouveler : CO2 1530.", then "L'air de la chambre est renouvelé : CO2 950. Vous pouvez fermer la fenêtre." |
| HeaterBar (`frost` event) | Outside reaches 0° (it must climb back to 1° before the next one) | "Il gèle dehors : -0,4 degrés." (the thaw is not said) |
| HeaterBar (`fire` event) | HeaterBar sees the wood fire going out (the salon 0.5° below its warmest since it was lit) | "Le feu du salon s'éteint : 21,3 degrés." (a fire lit is not said) |
| HeaterBar (`power` event) | The office or bathroom heater is switched on or off at its button or in the Philips app | "Le chauffage de la salle de bain vient d'être allumé, sur l'appareil ou dans l'app Philips : 18 degrés." (switches from HeaterBar's panel, Alexa, Telegram, the auto-off and timers are not said) |
| CameraBar (`picture` event) | No live picture for 2 minutes (frozen or lost video, CS74Q off; not the Dazzle unplugged, which is the laptop taken away), then the picture back | "Les caméras n'ont plus d'image depuis 2 minutes." or "… : le boîtier des caméras est éteint.", then "Les caméras ont de nouveau une image." |

Alerts are not spoken during quiet hours (22:00–07:00), and are not kept for the morning: by then they may be
over. The end of a problem ("renouvelé", "de nouveau une image") is said only if its start was. Camera alerts also wait 30 s after the previous alert; the others don't,
so a camera alert just before can't swallow a "Bienvenue".

CommandBridge never checks the apps on a timer: every spoken alert comes from an event the app sends. The only
loop is reading the Echo's voice history every 10 s.
Answers to questions are always spoken.

## Seeing what was heard

`~/Library/Logs/CommandBridge.log` has every sentence heard with its answer (`heard "…" -> App: answer`,
or `(not for us)`) and every alert, including the dropped ones:

```sh
grep -E 'heard|alert' ~/Library/Logs/CommandBridge.log
```
