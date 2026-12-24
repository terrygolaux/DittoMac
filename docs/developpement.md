# Développement

## Signature

Par défaut, le projet est signé ad hoc (`Config/Signing.xcconfig`) : il se compile sans compte développeur Apple.
La signature change alors à chaque compilation, et macOS peut redemander l’autorisation Accessibilité et l’accès
à la clé du Trousseau après une mise à jour. Pour l’éviter, signer avec son propre certificat :

```sh
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
```

puis y mettre l’identifiant de son équipe. Ce fichier est ignoré par Git.

## Compilation et tests

Certains fichiers de `DittoMacTests` et `DittoMacCLI` sont des liens symboliques vers ceux de `DittoMac` :
les tests et `dittomac` compilent le code de production. Les tests Swift Testing vérifient la logique pure de l’historique (ordre, doublons, limite, recherche, encodage).

```sh
xcodebuild -project DittoMac.xcodeproj -scheme DittoMac -configuration Debug -destination 'platform=macOS' build
xcodebuild -project DittoMac.xcodeproj -scheme DittoMac -configuration Debug -destination 'platform=macOS' test -only-testing:DittoMacTests
```

### Tests d’interface

La cible `DittoMacUITests` (XCUITest) pilote le vrai panneau : ouverture, frappe immédiate dans la
recherche, recherche floue et syntaxe fzf, flèches, ↩ et Échap. Elle lance l’app Debug avec
`-UITestMode -UITestShowPanel`. Ce mode, absent des builds Release, utilise un historique temporaire
pré-rempli, n’enregistre rien du vrai presse-papiers, n’installe pas de raccourci global et n’envoie pas ⌘V :
« coller » affiche seulement « Collé : … » dans le pied du panneau.
Lancer les tests ferme l’instance de Ditto Mac en cours (même identifiant d’app) : la relancer ensuite.

```sh
xcodebuild -project DittoMac.xcodeproj -scheme DittoMac -configuration Debug -destination 'platform=macOS' test -only-testing:DittoMacUITests
```

## Vidéo de présentation

`Scripts/make-video.sh` recrée `docs/demo.mp4` (il faut `ffmpeg`). Le panneau filmé est
la vraie vue de l’app, avec un historique d’exemple ; l’éditeur et le terminal autour sont dessinés par
`Scripts/make-video.swift`, qui contient aussi le scénario. Le relancer quand l’interface change.

GitHub ne lit pas une vidéo du dépôt dans le README : après l’avoir recréée, glisser `docs/demo.mp4` dans
l’éditeur du README sur github.com et remplacer l’ancien lien `user-attachments` par le nouveau.

## Journaux

Journal local (en Debug, les recherches tapées y apparaissent en clair ; en Release elles sont masquées) :

```sh
log show --last 10m --style compact --predicate 'subsystem == "dev.terry.DittoMac"'
log show --last 10m --style compact --predicate 'subsystem == "dev.terry.DittoMac" AND category == "Panel"'
```

La catégorie `Panel` trace l’ouverture du panneau, l’élément qui a le focus, chaque recherche,
les frappes redirigées vers le champ et les collages.
