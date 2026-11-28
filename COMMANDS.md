# Alexa commands

Everything the Echo (Salon Echo) understands through AlexaBridge, and what each one does.
Say "Alexa, …" and wait about 10–15 s. Alexa first says "Je ne sais pas comment vous aider",
then the answer comes.

All of it is in AlexaBridge: `Sources/PresenceVoice.swift`, `CameraVoice.swift`, `HeaterVoice.swift`
(and `Speech.swift`), which call the apps' AppLink API. Keep this file up to date whenever those files
or the keywords in `~/.config/home-alexa/config.json` change.

## Which app gets the sentence

The keyword that comes **first** in the sentence picks the app. Words are compared in lower case
and without accents. A sentence with none of these keywords is ignored, and Alexa answers it as usual.

| Keyword | App |
|---|---|
| caméra, caméras | CameraBar |
| chauffage, température, radiateur | HeaterBar |
| qui est à la maison, qui est la maison, qui est chez nous, qui est présent | PresenceBar |

The same sentence heard again within 15 s (said twice while waiting) is answered once.

If the app isn't running, the Echo says "CameraBar n'est pas lancé". If it doesn't answer,
the Echo says "CameraBar ne répond pas".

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

Rooms: bureau, salle de bain (also: salle de bains, salle d'eau), salon (also: séjour, living),
chambre, dehors (also: extérieur). The bureau and salle de bain Philips heaters and the salon's Nest
can be switched (Philips 5–37°, Nest 9–32°). The chambre (Netatmo) and dehors are read-only.

"Allumé / éteint" switches heating on or off and keeps the target (AppLink `set_power`). "N degrés" sets
the temperature to reach (`set_target`); on the Nest it also asks for heating mode, as the panel does.

| You say | What happens | Changes something |
|---|---|---|
| Alexa, température / Alexa, chauffage | All rooms: temperature, heater on/off, target, whether it is heating, and outside | No |
| Alexa, température bureau (or any room) | That room only | No |
| Alexa, chauffage bureau allumé (also: allume, démarre, mets en marche, en route) | Repeats it back and asks for confirmation | Only after "oui" |
| Alexa, chauffage bureau éteint (also: éteins, arrête, coupe, stop) | Repeats it back and asks for confirmation | Only after "oui" |
| Alexa, chauffage bureau à 20 degrés (5–37, digits or words like "vingt et un") | Repeats it back and asks for confirmation | Only after "oui" |
| Alexa, chauffage oui (also: confirme, d'accord, vas-y, ok) | Within 1 minute of the question: sends it and waits for the heater. "C'est fait : chauffage du bureau allumé." or "Le chauffage n'a pas accepté : …". With nothing waiting: "Il n'y a rien à confirmer." | Yes |
| Alexa, chauffage non (also: annule, laisse) | Cancels the waiting command. "Annulé, je ne change rien." | No |
| Alexa, chauffage salon 18 degrés | Sets the Nest to 18°, after confirmation | Only after "oui" |
| Alexa, chauffage chambre 21 degrés | "Je ne commande que le chauffage du bureau, le chauffage de la salle de bain et le chauffage du salon." | No |

## Spoken alerts (nobody asked)

| From | When | What the Echo says |
|---|---|---|
| CameraBar (`incident` event) | Once per incident, when a person, vehicle, cat or dog is first recognised, if iPhone alerts are on | "Personne détectée dans l'allée." (salon, jardin, terrasse, allée for cameras 1–4) |

Alerts are not spoken during quiet hours (22:00–07:00) or within 30 s of the previous alert.
Answers to questions are always spoken.

## Seeing what was heard

`~/Library/Logs/AlexaBridge.log` has every sentence heard with its answer (`heard "…" -> App: answer`,
or `(not for us)`) and every alert, including the dropped ones:

```sh
grep -E 'heard|alert' ~/Library/Logs/AlexaBridge.log
```
