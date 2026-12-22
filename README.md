# Ditto Mac

Gestionnaire de presse-papiers perso pour macOS 14+, inspiré de Ditto sur Windows.
SwiftUI et AppKit, sans dépendance externe, sur le même modèle que WindowGrid.

## Utilisation

1. Ouvrir `DittoMac.xcodeproj`, choisir le schéma DittoMac et la destination My Mac, puis lancer.
2. Copier normalement (⌘C) : chaque texte, image ou sélection de fichiers est ajouté à l’historique.
3. Appuyer sur **⌃⌥V** (modifiable dans les préférences) pour ouvrir l’historique près du pointeur.
   - Taper pour filtrer, en recherche floue façon fzf (voir ci-dessous).
   - ↑/↓ (ou Page ↑/↓) pour naviguer, **↩** ou double-clic pour coller.
   - Comme dans Ditto, rappuyer sur le raccourci en gardant les modificateurs (⌃⌥V V V…) descend
     d’un élément à chaque appui, en revenant en haut après le dernier ; avec **⇧** en plus, il remonte.
     Relâcher alors les modificateurs colle l’élément sélectionné, comme ⌘⇥ change d’app
     (option « Coller en relâchant le raccourci après l’avoir répété » dans les préférences, activée par défaut).
     Un simple appui pour ouvrir le panneau ne colle rien : on peut ensuite chercher normalement.
     Pour annuler, appuyer sur **Échap** avant de relâcher : le panneau reste ouvert, sur l’élément atteint.
   - **⌘1…⌘9** collent directement l’un des neuf premiers éléments.
   - Le texte garde sa mise en forme (RTF, RTFD avec images, HTML) : **↩** colle avec les styles,
     **⇧↩** (ou ⇧⌘1…9, ou clic droit) colle en texte brut. L’option « Coller le texte avec sa mise en forme »
     des préférences inverse les deux. L’info-bulle d’un élément signale sa mise en forme ; une sélection
     multiple combine aussi la mise en forme de ses textes.
   - **⌘P** épingle ou désépingle l’élément sélectionné (aussi par clic droit).
   - Sélection multiple : **⇥** sélectionne l’élément et descend (⇧⇥ monte), **⇧↑/⇧↓** étendent la
     sélection, **⌘-clic** et **⇧-clic** à la souris. Un numéro indique l’ordre de sélection.
     **↩** colle la sélection d’un seul coup, **⌘⌫** la supprime, **⌘P** l’épingle, **Échap** la vide.
   - Tirer un bord ou un coin du panneau le redimensionne ; la taille est conservée d’une ouverture à l’autre.
   - **⌘+** et **⌘−** changent la taille du texte du panneau (de 10 à 24 pt), **⌘0** la rétablit ; elle est
     conservée et se règle aussi dans les préférences.
   - **⌘⌫** supprime l’élément sélectionné, **Échap** ou un clic ailleurs ferment le panneau.
4. Pour le collage automatique, autoriser Ditto Mac dans Réglages Système > Confidentialité et sécurité >
   Accessibilité (bouton « Autoriser l’accès… » dans les préférences). Sans cette permission,
   l’élément est seulement remis dans le presse-papiers et on colle avec ⌘V.

### Recherche façon fzf

| Saisie | Effet |
| --- | --- |
| `gcm` | floue : les caractères dans l’ordre, pas forcément collés (« **g**it **c**om**m**it ») |
| `'exact` | sous-chaîne exacte |
| `^debut` | le texte commence par… |
| `fin$` | le texte finit par… (le retour à la ligne final est ignoré) |
| `^tout$` | le texte entier |
| `!mot` | exclut les éléments contenant `mot` (aussi `!^mot` et `!mot$`) |
| `a b` | les deux termes doivent correspondre |
| `a \| b` | l’un ou l’autre |
| `@safari` | copié depuis une app dont le nom correspond (floue, aussi `@'exact`, `@^debut`, `@fin$`) |
| `!@terminal` | exclut ce qui vient de cette app |

- Smart case : un terme ne tient compte de la casse que s’il contient une majuscule. Les accents sont toujours ignorés.
- Les résultats sont classés selon le score de fzf (débuts de mots, caractères consécutifs, peu de trous),
  puis, à score égal, par fréquence d’usage : les éléments collés souvent et récemment d’abord
  (chaque collage compte pour 1, ce total diminue de moitié chaque semaine, et un usage tombé
  sous un quart ne compte plus), enfin par épinglage et récence. Sans recherche, la liste reste
  dans l’ordre des copies.
- Un terme `@app` filtre sans changer le classement : `@safari doc` classe les éléments venus de Safari
  selon `doc`. Pour chercher un `@` dans le texte, le mettre entre guillemets simples : `'@terry`.
  Sans nom d’app connu (ancien élément), c’est l’identifiant de bundle qui est comparé.
- Les caractères trouvés sont surlignés. Pour un texte de plusieurs lignes, la ligne qui correspond
  est affichée à la place de la première ; pour des fichiers, le chemin complet.
- Seuls les 200 000 premiers caractères d’un élément sont parcourus. Le texte normalisé est mis en cache.

Le menu de la barre des menus permet aussi de mettre l’enregistrement en pause, d’effacer
l’historique et d’ouvrir les préférences (raccourci, taille du texte, nombre d’éléments conservés, lancement à l’ouverture de session).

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

Pour installer l’app dans `/Applications` et `dittomac` dans `~/.local/bin` (à mettre dans le `PATH`),
à partir de la même compilation Release, et à relancer après chaque mise à jour :

```sh
Scripts/install.sh
```

Le script quitte Ditto Mac s’il tourne, remplace l’app et l’outil, puis relance l’app installée.

## Fonctionnement

- `ClipboardStore` interroge `NSPasteboard.changeCount` toutes les 400 ms : macOS ne fournit pas de
  notification publique de changement du presse-papiers.
- Ordre de capture : fichiers (URL de fichiers), puis texte brut, puis image (PNG ou TIFF convertie en PNG).
  Le texte riche est conservé sous forme de texte brut, comme le « coller sans mise en forme » de Ditto.
- Les contenus marqués `org.nspasteboard.ConcealedType`, `TransientType` ou `AutoGeneratedType`
  (gestionnaires de mots de passe, voir nspasteboard.org) ne sont jamais enregistrés.
- Rien n’est enregistré non plus quand l’app au premier plan fait partie des apps ignorées
  (préférences > Apps ignorées ; par défaut Trousseau d’accès et Mots de passe). L’app est reconnue
  par son identifiant de bundle au moment où la copie est détectée.
- Chaque élément retient l’app au premier plan lors de la copie (nom et identifiant de bundle, pour
  son icône dans la liste) et l’heure : l’heure pour aujourd’hui, « hier », le jour de la semaine puis la
  date au-delà. L’info-bulle donne le nom de l’app, la date complète, le nombre de lignes et la mise en forme. Recopier un contenu ou le recoller
  depuis l’historique met l’heure à jour. Les éléments enregistrés avant n’ont pas d’icône.
- Un contenu identique déjà présent remonte en tête au lieu d’être dupliqué. Les images sont
  reconnues par leur empreinte SHA-256.
- Sélection multiple : les éléments sont collés dans l’ordre de sélection, séparés par un retour à la
  ligne par défaut, sans les retours à la ligne finaux de chacun. Le séparateur se règle dans les
  préférences (ligne vide, espace, virgule, tabulation, aucun ou personnalisé avec `\n` et `\t`). Si tous sont des fichiers, ils sont collés comme une liste de
  fichiers (Finder) ; sinon les fichiers deviennent leurs chemins. Les images ne peuvent pas être
  fusionnées dans du texte et sont ignorées. La sélection survit à une nouvelle recherche, comme dans fzf.
  Le collage combiné ne crée pas d’entrée dans l’historique.
- Les éléments épinglés restent en tête, dans l’ordre où ils ont été épinglés : leurs numéros ⌘1…⌘9
  ne bougent pas quand on copie autre chose. Ils ne comptent pas dans la limite, ne sont jamais
  évincés et « Effacer l’historique » les conserve.
- L’historique est limité à 500 éléments non épinglés par défaut (de 10 à 5 000). Les textes de plus d’un million de
  caractères et les images de plus de 25 Mo sont ignorés.
- Données : `~/Library/Application Support/DittoMac/history.sqlite` (SQLite, une ligne par élément : une copie n’écrit que ce qui change ; un ancien `history.json` est importé au premier lancement puis supprimé), le dossier `Images/` et le dossier `RichText/` (mise en forme des textes, plafonnée à 10 Mo par élément).
- Le contenu de ces fichiers est chiffré en AES-GCM (CryptoKit) avec une clé de 256 bits, créée au premier
  lancement dans le Trousseau de session. Restent visibles : le nombre d’éléments, leur ordre et la taille
  des données. Un historique d’avant le chiffrement est chiffré au premier lancement ; les anciennes
  versions de l’app ne savent plus le lire.
  Si la clé est inaccessible (accès refusé, Trousseau verrouillé), rien n’est lu ni écrit et le menu le
  signale. Si elle a disparu, l’ancien historique est mis de côté dans un dossier `unreadable-…` et un
  nouveau commence.
- `HistoryPanelController` ouvre un `NSPanel` non activant : l’app cible garde le focus. Le collage
  remet l’élément dans le presse-papiers, réactive l’app cible puis envoie ⌘V avec `CGEvent`, ce qui exige Accessibility.
  La touche V est envoyée par position physique, ce qui fonctionne en AZERTY et en QWERTY.
- Le raccourci global utilise `RegisterEventHotKey` (Carbon), comme WindowGrid.
- Sandbox désactivée : l’envoi d’événements clavier à d’autres apps n’est pas compatible avec App Sandbox.

## Compilation et tests

`DittoMacTests/ClipHistory.swift` est un lien symbolique vers le fichier de production : les tests
Swift Testing vérifient la logique pure de l’historique (ordre, doublons, limite, recherche, encodage).

```sh
xcodebuild -project DittoMac.xcodeproj -scheme DittoMac -configuration Debug -destination 'platform=macOS' build
xcodebuild -project DittoMac.xcodeproj -scheme DittoMac -configuration Debug -destination 'platform=macOS' test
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

Journal local (en Debug, les recherches tapées y apparaissent en clair ; en Release elles sont masquées) :

```sh
log show --last 10m --style compact --predicate 'subsystem == "dev.terry.DittoMac"'
log show --last 10m --style compact --predicate 'subsystem == "dev.terry.DittoMac" AND category == "Panel"'
```

La catégorie `Panel` trace l’ouverture du panneau, l’élément qui a le focus, chaque recherche,
les frappes redirigées vers le champ et les collages.
