# Alexa commands

Everything the Echo (Salon Echo) understands through AlexaBridge, and what each one does.
Say "Alexa, …" and wait about 10–15 s. Alexa first says "Je ne sais pas comment vous aider",
then the answer comes.

Keep this file up to date whenever a `Voice.swift` file or the keywords in
`~/.config/home-alexa/config.json` change.

## Which app gets the sentence

The keyword that comes **first** in the sentence picks the app. Words are compared in lower case
and without accents. A sentence with none of these keywords is ignored, and Alexa answers it as usual.

| Keyword | App |
|---|---|
| caméra, caméras | CameraBar |
| chauffage, température, radiateur | HeaterBar |
| qui est à la maison, qui est la maison, qui est chez nous, qui est présent | PresenceBar |

If the app isn't running, the Echo says "CameraBar n'est pas lancé". If it doesn't answer within
10 s, the Echo says "CameraBar ne répond pas".

## CameraBar

Code: `~/Projects/CameraBar/Sources/Voice.swift`

| You say | What happens | Changes something |
|---|---|---|
| Alexa, quoi de neuf caméras (also: du nouveau, résumé, incident) | Today's real incidents: how many and the last one ("1 incident aujourd'hui. Dernier à 08 heures 57 : personne dans le salon.") | No |
| Alexa, caméras en pause (also: arrête, stop, coupe) | Pauses motion detection on all 4 cameras. "Caméras en pause." | Yes |
| Alexa, caméras reprise (also: reprends, relance, active, surveille, remets) | Resumes every paused camera. "Caméras relancées." | Yes |
| Alexa, caméras … (anything else) | "Pour les caméras, dites : quoi de neuf, en pause, ou reprise." | No |

## PresenceBar

Code: `~/Projects/PresenceBar/Sources/Voice.swift`

| You say | What happens | Changes something |
|---|---|---|
| Alexa, qui est à la maison | Who is home and who is away since when, from the last router check ("À la maison : … Absent : … depuis 10 heures 08."). Adds the check time if it is older than 15 min, and says so if PresenceBar is paused. Names come from `"spoken"` in `~/.config/tplink/phones.json`, else `"who"`. | No (never starts a check) |

## HeaterBar

Code: `~/Projects/HeaterBar/Sources/Voice.swift`

Rooms: bureau, salle de bain (also: salle de bains, salle d'eau), salon (also: séjour, living),
chambre, dehors (also: extérieur). Only the Philips heaters in the bureau and the salle de bain can
be switched. The salon's Nest and the chambre's Netatmo are read-only.

| You say | What happens | Changes something |
|---|---|---|
| Alexa, température / Alexa, chauffage | All rooms: temperature, heater on/off, target, whether it is heating, and outside | No |
| Alexa, température bureau (or any room) | That room only | No |
| Alexa, chauffage bureau allumé (also: allume, démarre, mets en marche, en route) | Repeats it back and asks for confirmation | Only after "oui" |
| Alexa, chauffage bureau éteint (also: éteins, arrête, coupe, stop) | Repeats it back and asks for confirmation | Only after "oui" |
| Alexa, chauffage bureau à 20 degrés (5–37, digits or words like "vingt et un") | Repeats it back and asks for confirmation | Only after "oui" |
| Alexa, chauffage bureau allumé à 21 degrés | Switches on and sets the target, after confirmation | Only after "oui" |
| Alexa, chauffage oui (also: confirme, d'accord, vas-y, ok) | Within 1 minute of the question: does it. "D'accord : chauffage du bureau allumé." If the heater doesn't answer, an alert follows. | Yes |
| Alexa, chauffage non (also: annule, laisse) | Cancels the waiting command. "Annulé, je ne change rien." | No |
| Alexa, chauffage salon 21 degrés | "Je ne commande que les chauffages du bureau et de la salle de bain." | No |

## Spoken alerts (nobody asked)

| From | When | What the Echo says |
|---|---|---|
| CameraBar | Once per incident, when a person, vehicle, cat or dog is first recognised, if iPhone alerts are on | "Personne détectée dans l'allée." (salon, jardin, terrasse, allée for cameras 1–4) |
| HeaterBar | A confirmed command the heater didn't accept | "Le chauffage du bureau n'a pas répondu." |

Alerts are not spoken during quiet hours (22:00–07:00) or within 30 s of the previous alert.
Answers to questions are always spoken.

## Seeing what was heard

`~/Library/Logs/AlexaBridge.log` has every sentence heard (`heard "…" -> App` or `(not for us)`),
every answer and every alert, including the dropped ones:

```sh
grep -E 'heard|answers:|alert' ~/Library/Logs/AlexaBridge.log
```
