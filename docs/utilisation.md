# Utilisation

## Le panneau

**⌃⌥V** (modifiable dans les préférences) ouvre l’historique près du pointeur.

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

Le menu de la barre des menus permet aussi de mettre l’enregistrement en pause, d’effacer
l’historique et d’ouvrir les préférences (raccourci, taille du texte, nombre d’éléments conservés, lancement à l’ouverture de session).

## Recherche façon fzf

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
  selon `doc`. Pour chercher un `@` dans le texte, le mettre entre guillemets simples : `'@dupont`.
  Sans nom d’app connu (ancien élément), c’est l’identifiant de bundle qui est comparé.
- Les caractères trouvés sont surlignés. Pour un texte de plusieurs lignes, la ligne qui correspond
  est affichée à la place de la première ; pour des fichiers, le chemin complet.
- Seuls les 200 000 premiers caractères d’un élément sont parcourus. Le texte normalisé est mis en cache.
