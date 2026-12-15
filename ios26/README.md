# DynamicPeninsula26

Version iOS 26, **sans jailbreak et sans PreferenceLoader**, de l'idée
Dynamic Peninsula : une pilule qui épouse la forme de l'encoche (ou de la
Dynamic Island) de l'appareil, invisible au repos car confondue avec le
matériel, et qui en sort comme un prolongement lors d'une action
(charge, musique, minuteur, appel, enregistrement d'écran).

Trois surfaces :

1. **Dans l'app** : la péninsule animée, géométrie calculée depuis le
   modèle d'appareil et la safe area (`NotchGeometry`).
2. **Overlay PiP** : une fenêtre Picture-in-Picture dont les images sont
   dessinées par l'app, pour flotter au-dessus des autres apps.
   Verrouillage maximal permis par iOS : lecture linéaire (aucun
   contrôle de seek), ratio d'image figé sur la pilule, re-rendu
   instantané si l'utilisateur redimensionne, tap qui rouvre l'app.
   iOS ne permet pas d'empêcher le déplacement d'une fenêtre PiP :
   c'est la limite honnête du sans-jailbreak.
3. **Live Activity** : la voie officielle, dans la vraie Dynamic Island
   et sur l'écran verrouillé.

Réglages intégrés à l'app (aucun panneau Réglages système).
IPA non signé publié en release GitHub par le workflow
`build-ios26.yml` ; à signer avec son propre certificat.
