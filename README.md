# DynamicIsland4S

Tweak jailbreak Theos (Objective-C / Logos) qui ajoute une Dynamic Island à
l'iPhone 4S, pensé exclusivement pour :

- **armv7** (32 bits uniquement)
- **iOS 6.1.3 et iOS 7.1.2**
- écran **320×480 points**, en portrait
- aucune API iOS 8+, aucune dépendance externe

## Comportement

- Une pilule noire compacte de **96×20 pt** (rayon 10) centrée en haut de
  l'écran, dans une `UIWindow` custom au niveau `UIWindowLevelStatusBar + 1`,
  affichée avec `hidden = NO` (jamais `makeKeyAndVisible`). Les touches en
  dehors de la pilule traversent la fenêtre via `-pointInside:withEvent:`.
- Le mode étendu fait **260×52 pt** (rayon 22), animé avec
  `+[UIView animateWithDuration:…]`. Il se déclenche :
  - au branchement sur secteur (`UIDeviceBatteryStateDidChangeNotification`,
    `batteryMonitoringEnabled = YES`) : icône éclair + pourcentage pendant
    3 secondes ;
  - à la lecture audio (notifications `MPMusicPlayerController` de
    l'`iPodMusicPlayer` iOS 6/7 et `SBMediaNowPlayingChangedNotification` de
    SpringBoard) : titre en cours et bouton play/pause, piloté via
    `SBMediaController` quand il est disponible ;
  - au tap sur la pilule, pour basculer entre compact et étendu (le tap sur
    le bouton play/pause ne replie pas la pilule).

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
