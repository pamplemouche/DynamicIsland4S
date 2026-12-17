# DynamicIsland4S

Tweak jailbreak Theos (Objective-C / Logos) qui ajoute une Dynamic Island à
l'iPhone 4S, pensé exclusivement pour :

- **armv7** (32 bits uniquement)
- **iOS 6.1.3 et iOS 7.1.2**
- écran **320×480 points**, en portrait
- aucune API iOS 8+, aucune dépendance externe

## Comportement

- La pilule ne reste pas affichée en permanence : au repos, elle se rétracte
  en **mini-bulle de 52×26 pt** qui dépasse du bord supérieur de l'écran,
  avec un point d'état (vert = lecture en cours, jaune = charge, blanc =
  média en pause, gris = rien). Un **balayage vers le bas depuis la bulle**
  (ou un tap) la ressort ; un balayage vers le haut la rentre. Elle ressort
  aussi toute seule quelques secondes au branchement secteur et aux
  changements de piste, puis se rétracte.
- Le tout vit dans une `UIWindow` custom au niveau
  `UIWindowLevelStatusBar + 1`, affichée avec `hidden = NO` (jamais
  `makeKeyAndVisible`). Les touches en dehors de la pilule traversent la
  fenêtre via `-pointInside:withEvent:`.
- **Layout des apps dynamique** : quand la pilule est sortie, la grille
  d'icônes du SpringBoard descend pour ne pas passer dessous
  (`SBRootIconListView -topIconInset` augmenté de 36 pt en mode étendu,
  6 pt en compact, 0 en bulle, avec relayout animé des pages) ; quand elle
  se rétracte, les apps reprennent leur place d'origine. Les tailles de la
  pilule sont aussi recalculées depuis les bounds courants de l'écran
  (largeur, barre de statut, orientation) au lieu d'être figées pour
  320 pt.
- Le mode étendu fait **260×52 pt** (rayon 22), animé avec
  `+[UIView animateWithDuration:…]`. Il se déclenche :
  - au branchement sur secteur (`UIDeviceBatteryStateDidChangeNotification`,
    `batteryMonitoringEnabled = YES`) : icône éclair + pourcentage pendant
    3 secondes ;
  - à la lecture audio (notifications `MPMusicPlayerController` de
    l'`iPodMusicPlayer` iOS 6/7 et `SBMediaNowPlayingChangedNotification` de
    SpringBoard) : titre en cours et bouton play/pause, piloté via
    `SBMediaController` quand il est disponible ;
  - au tap sur la pilule, pour basculer entre compact (96×20 pt) et étendu
    (le tap sur le bouton play/pause ne replie pas la pilule) ; sans
    interaction, elle se rétracte en bulle après quelques secondes.

Le titre affiché vient de l'app Musique (`MPMediaItemPropertyTitle`) ; pour
une app audio tierce, le nom de l'app en lecture de SpringBoard est affiché
à la place. L'injection est limitée à SpringBoard
(`com.apple.springboard`) par `DynamicIsland4S.plist`.

## Compilation

Prérequis : Theos avec le SDK iPhoneOS 7.1 comme seul SDK iPhoneOS installé
(`TARGET = iphone:clang:latest:6.0` choisit alors le 7.1, déploiement 6.0).

```sh
export THEOS=~/theos
make package FINALPACKAGE=1
```

Le `.deb` est produit dans `packages/`. Le workflow GitHub Actions
`.github/workflows/build.yml` fait la même chose sous Ubuntu : installation
de Theos, de la toolchain iOS Linux et du SDK iPhoneOS 7.1, `make package`,
vérification du paquet (contenu + architecture armv7), puis publication du
`.deb` en artifact.

## Source Cydia

Le dépôt est aussi une source Cydia/Sileo/Zebra, hébergée sur GitHub Pages :

```
https://pamplemouche.github.io/DynamicIsland4S/
```

Ajoute cette URL dans ton gestionnaire de paquets (ou ouvre la page, elle
propose les boutons « Ajouter à Cydia / Sileo / Zebra »), puis installe
**DynamicIsland4S**. Le workflow GitHub Actions régénère le repo APT
(`docs/Packages`, `docs/Release`, `docs/debs/`) à chaque build et le commite
sur `main`, d'où GitHub Pages le sert.

## Installation manuelle

Sur l'appareil jailbreaké, avec MobileSubstrate installé :

```sh
dpkg -i com.pamplemouche.dynamicisland4s_1.0.0_iphoneos-arm.deb
killall SpringBoard
```

Le paquet déclare `firmware (>= 6.0)` et `firmware (<< 8.0)` : il refuse de
s'installer hors de la plage iOS 6/7 visée.

## Compatibilité Cylinder

Vérifiée par construction : Cylinder (effets d'animation des pages
d'icônes, scripts Lua) transforme les vues d'icônes pendant le défilement
horizontal des pages. DynamicIsland4S ne transforme jamais les vues
d'icônes : il ne fait que déplacer l'origine de la grille
(`topIconInset`), ce qui se compose avec les transformations par icône de
Cylinder. Son geste de balayage ne démarre que pour un mouvement
**vertical** (`gestureRecognizerShouldBegin:` rejette les mouvements à
dominante horizontale), donc les changements de page que Cylinder anime
ne sont jamais interceptés. Les deux tweaks peuvent être installés
ensemble.
(Reste à confirmer sur un appareil réel, comme le reste du tweak.)

## Packages iOS 27 (même source Cydia)

- **DynamicIsland4S 1.4.0** : île 96×20 au repos sans point d'état, non cliquable à vide, mini latérale sur événement réel (charge/média), grande île seulement si média, horloge à la place d'Aucune SIM.
- **LockScreen27 1.0.0** : grande horloge + date lock screen, horloge système masquée défensivement.
- **Settings27 1.0.0** : Réglages plats modernes (fond gris clair, cellules blanches arrondies, séparateurs fins).
- **SpringBoard27 1.0.0** : dock translucide plat arrondi, labels propres, gloss d'icônes masqué défensivement.

Chaque tweak est un package séparé (dossiers `LockScreen27/`, `Settings27/`, `SpringBoard27/`), armv7 iOS 6/7, code original sans assets Apple.
