# Ditto Mac

Gestionnaire de presse-papiers pour macOS 14 et versions suivantes, inspiré de [Ditto](https://github.com/sabrogden/Ditto) sur Windows
(projet indépendant, sans lien avec ses auteurs). SwiftUI et AppKit, sans dépendance externe.

- Historique des textes (avec leur mise en forme), des images et des fichiers copiés.
- Panneau ouvert par **⌃⌥V** près du pointeur, avec recherche floue façon fzf et filtre par app (`@safari`).
- Collage direct dans l’app active, sélection multiple, épinglage, ⌘1…⌘9.
- Historique chiffré sur le disque (AES-GCM, clé dans le Trousseau). Les contenus marqués confidentiels par les
  gestionnaires de mots de passe et les copies faites depuis les apps ignorées ne sont pas enregistrés.
- `dittomac`, un outil en ligne de commande pour lire l’historique.

L’interface et la documentation sont en français.

[![Voir la vidéo de présentation (70 s, sans son)](docs/demo.png)](docs/demo.mp4)

## Installer

Il n’y a pas de version compilée à télécharger : il faut un Xcode récent, qui lise le format `project.xcproj` (testé avec Xcode 27.3).

```sh
git clone https://github.com/terrygolaux/DittoMac.git
cd DittoMac
Scripts/install.sh
```

Le script compile en Release, quitte Ditto Mac s’il tourne, installe l’app dans `/Applications` et `dittomac` dans
`~/.local/bin` (à mettre dans le `PATH`), puis lance l’app. Le relancer après chaque mise à jour.
Aucun compte développeur Apple n’est nécessaire ; voir [Signature](docs/developpement.md#signature) pour utiliser le sien.

Pour le collage automatique, autoriser Ditto Mac dans Réglages Système > Confidentialité et sécurité >
Accessibilité (bouton « Autoriser l’accès… » dans les préférences). Sans cette permission,
l’élément est seulement remis dans le presse-papiers et on colle avec ⌘V.

## Ligne de commande

`dittomac` lit l’historique sans jamais le modifier, que l’app tourne ou non.

```sh
dittomac list                                      # « numéro <tab> titre », une ligne par élément
dittomac get 3                                     # contenu de l’élément 3
dittomac list | fzf | cut -f1 | xargs dittomac get # choisir dans fzf
```

Les numéros suivent l’ordre du panneau (épinglés d’abord, puis du plus récent au plus ancien) : une nouvelle
copie les décale. `get` écrit un texte tel quel, sans mise en forme ; pour des fichiers, leurs chemins ;
pour une image, le PNG déchiffré, à rediriger (`dittomac get 3 > image.png`).

La première fois, macOS demande si `dittomac` peut utiliser la clé « Ditto Mac — clé de l’historique »
du Trousseau : « Toujours autoriser » évite la question ensuite. Tout programme lancé sous votre compte
peut alors lire l’historique en appelant `dittomac`.

## Documentation

| Sujet | Page |
| --- | --- |
| Raccourcis du panneau et syntaxe de recherche | [Utilisation](docs/utilisation.md) |
| Capture, stockage, chiffrement et choix techniques | [Fonctionnement](docs/fonctionnement.md) |
| Signature, compilation, tests et journaux | [Développement](docs/developpement.md) |

## Licence

[MIT](LICENSE)
