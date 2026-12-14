# game-kit

Noyau d'un jeu en Common Lisp (SBCL, raylib) que Claude Code modifie **à chaud**, pendant qu'il tourne, par MCP. Tiré de [rogue-company](https://github.com/Pariatech/rogue-company), pour être réutilisé dans d'autres jeux.

## Contenu

- **Boucle de jeu** (`engine.lisp`) :
  - une image par passage : tâches en attente, console, `update`, `draw`, captures ;
  - erreurs gardées : une erreur met le jeu en pause et s'affiche, sans tuer le processus ;
  - pas à pas, plein écran (natif sous macOS) ;
  - temps et octets alloués mesurés par section.
- **Serveur MCP local** (`mcp-server.lisp`) :
  - JSON-RPC sur HTTP (Hunchentoot), sur `127.0.0.1` seulement ;
  - jeton Bearer obligatoire, en-têtes `Origin` et `Host` non locaux refusés.
- **Outils `game_*`** (`mcp-tools.lisp`) :
  - `game_eval` : évaluer du Lisp dans le jeu ;
  - `game_reload` : recompiler et recharger les fichiers modifiés, en gardant l'état ;
  - `game_state` : état du jeu en JSON ;
  - `game_screenshot` : capture d'écran ;
  - `game_input` : touches, texte et souris (position, boutons, molette) simulés ;
  - `game_control` : pause, reprise, pas à pas ;
  - `game_console_reply` : réponse dans la console du jeu ;
  - `game_benchmark` et `game_profile` : mesures de rendu et profilage ;
  - `game_ping`.
- **File de tâches** (`jobs.lisp`) : les outils tournent sur les threads du serveur. Tout ce qui touche raylib ou l'état passe sur le thread principal par `call-in-main-thread`.
- **Console** (`console.lisp`) :
  - la touche `` ` `` l'ouvre et met le jeu en pause ;
  - le joueur écrit à la session Claude Code, qui répond dans la console (`game_console_reply`) ;
  - le pont `bridge/server.ts` (Bun) transmet les messages en notifications `claude/channel`.
- **Saisie** (`input.lisp`) : `key-down-p`, `key-pressed-p` et `next-char` combinent le clavier réel et la saisie simulée par `game_input`. La console lit les caractères à chaque image, même fermée (pour sa touche d'ouverture) : un jeu qui a un champ de texte met `*game-text-input*` à vrai pendant la saisie, et la console fermée lui laisse alors les caractères. Souris capturée pour une vue à la première personne : `capture-mouse`, `release-mouse`, `mouse-captured-p`, et le déplacement de l'image `mouse-delta-x`, `mouse-delta-y` (simulé par `game_input` `mouse_dx`, `mouse_dy`, valable une mise à jour, même en pas à pas). De même pour la souris : `mouse-x`, `mouse-y`, `mouse-button-down-p`, `mouse-button-pressed-p`, `mouse-button-released-p`, `mouse-wheel-move`. La position simulée tient jusqu'à ce que la souris réelle bouge, sauf pendant un clic simulé : donner position et bouton dans le même appel de `game_input` pour cliquer à un endroit précis.
- **Dessin et texte sans allocation** (`draw.lisp`) :
  - `clear-background`, `draw-rectangle`, `draw-line`, `draw-text`, `measure-text` ;
  - couleurs passées en `uint32`, texte encodé en UTF-8 dans un tampon C ;
  - nombres affichés avec `write-integer-into` ;
  - tailles de texte proportionnelles à la fenêtre (`text-size`).
- **Scènes** (`scene.lisp`) : protocole `scene-update`, `scene-draw`, `scene-enter`, `scene-exit` et `scene-snapshot`, avec `game-state` et `change-scene`.
- **Horloge à pas fixe** (`fixed-clock.lisp`) : simulation déterministe à N ticks par seconde, vitesse réglable, interpolation du dessin.
- **Générateur à graine** (`rng.lisp`) : PCG32 sans allocation. Même suite d'une version de SBCL à l'autre.
- **Rendu 3D sans allocation** (`math3d.lisp`, `render3d.lisp`, `billboard.lisp`) : maths 3D en tableaux préalloués, maillages sur le GPU par rlgl avec élimination hors du cône de vue, cible basse résolution, caméra à la première personne, lumières ponctuelles par sommet, atlas, shader PS1 (tramage, brouillard), sprites face caméra en un lot. Voir « Rendu 3D » plus bas.
- **Monde en grille** (`grid.lisp`) : grille 3D de cellules (type et matériau sur 16 bits), requêtes sans allocation, rayon DDA, maillage par chunks. Voir « Grille, collisions et ECS » plus bas.
- **Collisions** (`collide.lisp`) : cylindre contre la grille, résolu axe par axe (glissement le long des murs) ; acteur avec gravité, marches, escaliers et saut.
- **Hachage spatial** (`spatial.lisp`) : voisins d'un point sans tout parcourir, préalloué.
- **Navigation** (`nav.lisp`) : plan des passages entre colonnes, champs de flux et A*, sans allocation par recherche.
- **Modèles en voxels** (`voxel-model.lisp`) : palette de 256 couleurs, pièces en arbre avec pivots, maillage par chunks avec occlusion ambiante, pose, dessin. Voir « Modèles en voxels » plus bas.
- **ECS** (`ecs.lisp`) : entités en handles à génération, composants en tableaux typés (SoA), requêtes sans allocation, colonnes refaites au rechargement.
- **Banc d'essai de rendu** (`bench.lisp`) : 10 000 sprites par `DrawTexturePro` ou par `rlgl`. Voir [docs/mesures.md](docs/mesures.md).

## Prérequis

- SBCL (testé avec la 2.6.10), Quicklisp ;
- raylib installé (Homebrew : `/opt/homebrew/lib`), [cl-raylib](https://github.com/longlene/cl-raylib) ;
- Bun, pour le pont de la console ;
- tmux, pour `scripts/dev.sh`.

`cl-raylib` vise raylib 5.0. Avant d'utiliser une nouvelle fonction raylib, comparer sa signature avec `raylib.h`.

## Démarrer un jeu

Le plus court chemin est de copier [`examples/hello`](examples/hello) à côté de `game-kit` et de le renommer.

**1. Le système ASDF du jeu dépend de `game-kit` :**

```lisp
(asdf:defsystem #:hello
  :depends-on (#:game-kit)
  :serial t
  :pathname "src"
  :components ((:file "package")
               (:file "hello")))
```

**2. Le package utilise `game-kit` :**

```lisp
(defpackage #:hello
  (:use #:cl #:game-kit)
  (:export #:main))
```

**3. Une scène, l'état, le lancement :**

```lisp
(in-package #:hello)

(defclass title-scene (scene) ())

(defmethod scene-draw ((scene title-scene))
  (clear-background :black)
  (draw-text-centered "Bonjour" (floor *window-width* 2) 100 (text-size 60) :white))

(defvar *state* (make-game-state 'title-scene))

(defun main ()
  (run-game :title "hello" :system :hello))
```

`run-game` doit tourner sur le thread principal. Ses options :

- `:width` et `:height` : taille de la fenêtre ;
- `:port` : port du serveur MCP (7777 par défaut) ;
- `:package` : package de `game_eval` (par défaut celui du système) ;
- `:fullscreen` : ouvrir en plein écran ;
- `:target-fps` : images par seconde visées ;
- `:escape-closes` : par défaut, Échap reste au jeu au lieu de fermer la fenêtre.

**4. `scripts/run.lisp` dans le jeu.** Il trouve `game-kit` par `$GAME_KIT_DIR`, sinon dans `../game-kit` :

```lisp
(ql:quickload :cffi :silent t)
(pushnew #p"/opt/homebrew/lib/" cffi:*foreign-library-directories* :test #'equal)
(pushnew :hunchentoot-no-ssl *features*)
(push (truename ".") asdf:*central-registry*)
(push (uiop:ensure-directory-pathname
       (or (uiop:getenvp "GAME_KIT_DIR") (merge-pathnames "../game-kit/" (truename "."))))
      asdf:*central-registry*)
(ql:quickload :hello)
(hello:main)
(uiop:quit 0)
```

**5. `.mcp.json` à la racine du jeu.** Le nom du serveur, ici `hello`, est celui que le pont annonce à Claude :

```json
{
  "mcpServers": {
    "hello": {
      "type": "http",
      "url": "http://127.0.0.1:7777/mcp",
      "headers": { "Authorization": "Bearer ${LISP_GAME_MCP_TOKEN}" }
    },
    "game-console": {
      "type": "stdio",
      "command": "bun",
      "args": ["run", "${GAME_KIT_DIR:-../game-kit}/bridge/server.ts"],
      "env": {
        "LISP_GAME_MCP_TOKEN": "${LISP_GAME_MCP_TOKEN}",
        "GAME_NAME": "hello",
        "GAME_MCP_SERVER": "hello"
      }
    }
  }
}
```

**6. Ajouter `.mcp-token` et `captures/` au `.gitignore` du jeu, puis lancer :**

```sh
APP_ROOT=. ../game-kit/scripts/claude.sh   # lance le jeu, attend le serveur, ouvre Claude Code avec la console
APP_ROOT=. ../game-kit/scripts/dev.sh logs  # start | stop | restart | logs
```

rogue-company garde deux petits scripts, `scripts/dev.sh` et `scripts/claude.sh`, qui fixent ces variables et appellent ceux de `game-kit`.

## Les scripts

| Script | Rôle |
| --- | --- |
| `scripts/token.sh` | À sourcer avec `APP_ROOT`. Exporte `LISP_GAME_MCP_TOKEN` : celui de l'environnement, sinon `$APP_ROOT/.mcp-token`, créé au premier usage en mode 600. |
| `scripts/dev.sh` | `start`, `stop`, `restart`, `logs` : le jeu dans une session tmux. |
| `scripts/claude.sh` | Lance le jeu s'il ne tourne pas, attend le serveur MCP, vérifie le jeton, puis lance `claude --dangerously-load-development-channels server:game-console`. |
| `scripts/test.lisp` | Les tests de `game-kit`. |

Variables communes :

- `APP_ROOT` : dossier du jeu, le dossier courant par défaut ;
- `GAME_KIT_SESSION` : session tmux, le nom du dossier par défaut ;
- `GAME_KIT_RUN` : script de lancement, `scripts/run.lisp` par défaut ;
- `GAME_KIT_HEAP` : taille du tas de SBCL, `4GB` par défaut ;
- `GAME_KIT_PORT` : port du serveur MCP, 7777 par défaut. Le serveur Lisp et le pont le lisent aussi ; l'URL de `.mcp.json` doit suivre.

## Rechargement à chaud

`game_reload` recompile les fichiers modifiés depuis leur dernier chargement, plus tous ceux qui les suivent dans l'ordre de chargement. L'ordre est celui de `game-kit`, puis celui du jeu.

- **Tout ou rien :** tout est compilé avant que rien ne soit chargé. Un avertissement (pas un style-warning) bloque tout le chargement.
- **Noms des fichiers :** ceux du jeu par leur nom (`battle`), ceux de `game-kit` sous la forme `game-kit/engine`. Le nom de base suffit s'il n'est pas ambigu.
- **Fichiers jamais rechargés à chaud** (`*infrastructure-files*`) :
  - les deux `package.lisp` ;
  - `game-kit/mcp-server`, `game-kit/jobs` et `game-kit/mcp-tools`, qui portent l'outil en cours d'exécution.

  Les modifier, ou modifier une macro qu'ils utilisent, demande `dev.sh restart`.

Règles pour que le rechargement garde l'état :

- `defvar` pour tout état qui doit survivre, `defparameter` pour un réglage qui reprend la valeur du fichier ;
- `defclass` pour l'état qui évolue, jamais `defstruct` : une instance existante suit le changement de sa classe ;
- un nouveau fichier s'ajoute dans le `.asd` du jeu, puis `dev.sh restart`.

## Ajouter un outil MCP

```lisp
(define-mcp-tool "game_spawn"
    ((kind "kind" "string" "Type d'unité." :required t :enum ("pikes" "shot"))
     (count "count" "integer" "Nombre (1 par défaut)."))
    "Ajoute des unités sous la souris."
  (call-in-main-thread (lambda () (spawn kind (or count 1))))
  "Fait.")
```

Les paramètres sont des listes de cette forme : `(variable "nom-json" type description &key required enum)`. Le corps tourne sur un thread du serveur et renvoie une chaîne. Tout accès à raylib ou à `*state*` passe par `call-in-main-thread`, qui interrompt une tâche au bout de 2 s.

L'état décrit par `game_state` vient de `game-snapshot`. Avec `game-state`, c'est le `scene-snapshot` de la scène courante. Il se spécialise avec `ht` (table JSON) et `json-value`.

## Dessin sans allocation : les règles

Mesures et explications dans [docs/mesures.md](docs/mesures.md).

- **Pas de fonction raylib qui prend ou renvoie une structure par valeur dans le code chaud** (`DrawTexturePro`, `Rectangle`, `Vector2`, `Color`…). Pour ces fonctions, CFFI passe par libffi et cherche le symbole C à chaque appel : 82 ms pour 10 000 sprites.
- **Passer par `rlgl` et ses arguments scalaires** :
  - un lot de quads (`rlgl:begin 7`, `rlgl::texcoord-2f`, `rlgl:vertex-2f`), voir `draw-bench-rlgl` dans `bench.lisp` : 0,76 ms pour 10 000 sprites ;
  - ou les fonctions de `draw.lisp`, qui passent la couleur en `uint32`.
  - `cl-rlgl` exporte par erreur `textcoord-2f` : la fonction s'appelle `rlgl::texcoord-2f`.
- **Pas de `format` pour un nombre qui change à chaque image** : utiliser `write-integer-into` dans un tampon de `make-text-buffer`.
- **Vérifier** avec `game_profile` en mode `alloc`.

## Rendu 3D

Mesures dans [docs/mesures.md](docs/mesures.md) (jalon 0 de rogue-dungeon-crawler).

**Une image :**

```lisp
(camera-look camera (mouse-delta-x) (mouse-delta-y) sensitivity) ; dans update
(ensure-render-target target w h)          ; (render-target-size) : *render-height* px de haut ;
                                           ; (window-pixel-size) : pleine résolution
(camera-update camera (/ w (float h)))     ; matrices et cône de vue
(begin-3d target r g b)                    ; vide le lot 2D, framebuffer, profondeur
(let ((shader (use-ps1-shader target camera lights fog-r fog-g fog-b)))
  (draw-mesh-culled shader chunk (atlas-texture atlas) camera) ; un par chunk statique
  (draw-mesh shader mesh texture-id model)                    ; MODEL : mat4, ou NIL
  (sprite-batch-begin batch camera)
  (sprite-batch-add batch x y z width height u0 v0 u1 v1 r g b) ; autant que voulu
  (sprite-batch-draw batch shader (atlas-texture sprites))
  (draw-screen-sprite target texture x y w h u0 v0 u1 v1 r g b px py angle)) ; arme en vue subjective, en pixels de la cible, tournée autour de (px py)
(set-depth-test nil)  ; entre begin-3d et end-3d : la suite par-dessus tout (gizmos) ; t pour revenir
(end-3d)
(blit-render-target target 0 0 *window-width* *window-height*) ; puis l'interface 2D
```

**Au chargement :** `make-mesh-builder`, `builder-face` / `builder-quad`, puis `load-mesh` (un constructeur réutilisé pour tous les chunks) ; `load-atlas` (octets RGBA) ou `load-atlas-file` (fichier PNG, BMP, TGA… lu par `read-image-rgba`, qui n'a pas besoin de fenêtre) et `atlas-uv` ; `make-light-set` et `lights-add` ; `make-sprite-batch`. Libérer avec `unload-mesh`, `unload-atlas`, `unload-sprite-batch`, `release-render-target`.

**Caméra en orbite :** `camera-orbit camera tx ty tz distance` place la caméra à `distance` de la cible, à l'opposé de son regard ; `camera-look` la fait alors tourner autour. `camera-up` donne le haut de l'écran (avec `camera-right`, pour déplacer la cible), `camera-ray camera aspect sx sy` le rayon par un point de l'image (0 à 1 depuis le coin haut gauche), pour viser à la souris.

**Shader propre :** `(use-flat-shader camera lx ly lz [light ambient])` à la place de `use-ps1-shader` : couleur du sommet × texture × (ambiante + lumière directionnelle venant de `l`), sans tramage. Même `draw-mesh` ; sans texture, passer `(white-texture)`. Sources dans `*flat-vertex-shader*` et `*flat-fragment-shader*`, recompilées au rechargement.

**Couleur par coin :** `builder-quad-colors` prend une couleur RGB par coin (occlusion ambiante des voxels) et coupe le quad par sa diagonale la plus claire. Ses quads ne suivent pas tous le même motif d'indices : pas d'`update-mesh` pour eux.

**Quaternions** (`math3d.lisp`) : `quat` en `(simple-array single-float (4))` (x y z w), `make-quat`, `quat-set!`, `quat-identity!`, `quat-from-axis-angle!`, `quat-mul!` (B puis A), `quat-slerp!`, `quat-normalize!`, `quat-rotate` (point en valeurs multiples) ; `mat4-from-quat-pivot! m q px py pz tx ty tz` (rotation autour d'un pivot, puis translation), `mat4-rigid-inverse!`, `mat4-rotation-x!`, `mat4-rotation-z!`.

**Lumières :** un `light-set` tient jusqu'à 64 lumières ponctuelles (position, rayon, couleur pouvant dépasser 1) et une ambiante (`lights-ambient`). À chaque image, le shader reçoit les 8 plus proches de la caméra (`+max-shader-lights+`), selon la distance moins le rayon. `lights-move` et `lights-set-color` les animent sans allocation. Éclairage par sommet (Gouraud) : découper les faces (`divisions`) pour qu'il soit assez fin. Les sprites n'ont pas de normale : la lumière les éclaire selon la distance seulement ; une couleur de sprite au-dessus de 1 le fait briller (flamme).

**Tramage :** `*dithering*` (1 par défaut) réduit chaque canal à `*color-levels*` niveaux (32, les 15 bits de la PS1) avec un tramage ordonné 4×4.

**Conventions :**

- matrices `mat4` : `(simple-array single-float (16))` rangées par colonnes ; fonctions en `!` qui écrivent dans leur premier argument ;
- main droite, Y vers le haut ; lacet 0 vers -Z, croissant vers la droite ;
- sommet : position, UV, couleur RGB, normale, 11 flottants ; la normale d'un quad est calculée d'après ses coins (`:normals nil` pour des sprites) ; indices sur 16 bits, 65 536 sommets au plus par maillage ;
- quads dans le sens trigonométrique vus de face (rlgl élimine les faces arrière).

**Règles :**

- **Liaisons rlgl propres à game-kit** (`%rl-…`, d'après `rlgl.h` de raylib 6) : celles de cl-raylib visent raylib 5 (`rlLoadShaderCode` est devenu `rlLoadShaderProgram`, `rlLoadFramebuffer` ne prend plus d'arguments).
- **Matrices en `vec4[4]`** : `rlSetUniformMatrix` prend une `Matrix` par valeur, et `glUniformMatrix4fv` n'est pas exporté par la bibliothèque OpenGL de Windows.
- **Une liaison qui prend un pointeur et sert à chaque image est `inline`** : sinon le pointeur (SAP) est mis en boîte, 16 octets par appel.
- **Textures affines** (désactivées par défaut, `*affine-textures*` à 1 pour les activer) : près de la caméra (`*affine-fade-start*`, `*affine-fade-end*`) le shader revient à une texture correcte : un triangle dont un sommet est derrière la caméra n'a pas d'interpolation affine sensée. Découper les grandes faces (`builder-face` … `divisions`) en morceaux plus petits que `*affine-fade-start*`.
- **Atlas :** rentrer les UV d'un demi-texel, sinon l'arrondi lit la case voisine aux jointures.
- **Shader rechargeable :** modifier `*ps1-vertex-shader*` ou `*ps1-fragment-shader*` puis `game_reload` le recompile à l'image suivante.

## Grille, collisions et ECS

**Grille** (`grid.lisp`) :

```lisp
(make-grid width height depth :cell-size 2.5 :origin-y -2.5 :fill +cell-wall+
           :chunk-width 8 :chunk-height 4)     ; X vers l'est, Y vers le haut, Z vers le sud
(setf (grid-cell grid x y z) (make-cell +cell-empty+))  ; type (octet bas) et matériau (octet haut)
(grid-solid-p grid x y z)                      ; hors de la grille : plein
(grid-cell-coords grid wx wy wz)               ; point du monde → cellule (3 valeurs)
(grid-cell-center grid x y z)                  ; cellule → centre (3 valeurs)
(grid-raycast grid ox oy oz dx dy dz max)      ; → touché distance x y z nx ny nz
```

- Une cellule est pleine si le bit de son type vaut 1 dans `*solid-kinds*` (le jeu y marque ses propres types).
- **Escaliers :** `+cell-stairs-east+`, `-west+`, `-south+`, `-north+` (2 à 5) montent d'une cellule entière dans leur direction. Pas pleins : on y marche sur une rampe, et ils se dessinent en `*stairs-steps*` marches. `grid-floor-height grid x y z` donne la hauteur du sol sous un point (dessus d'une cellule pleine ou rampe), en cherchant quelques cellules vers le bas.
- Maillage : `grid-build-chunk builder grid cx cy cz face-uv :divisions d` remplit le constructeur avec chaque face d'une cellule pleine qui regarde une cellule vide de la grille. `face-uv` reçoit la cellule et le numéro de face (0 +X, 1 -X, 2 +Y, 3 -Y, 4 +Z, 5 -Z) et renvoie `u0 v0 u1 v1` (plus `r g b` en option). Taille du constructeur : `(grid-max-chunk-faces grid)` × d². `grid-chunk-counts` donne le nombre de chunks, `grid-cell-chunk` le chunk d'une cellule (à reconstruire quand elle change).

**Collisions** (`collide.lisp`) : un acteur est un cylindre (base `x y z`, rayon, hauteur). `grid-cylinder-blocked-p` dit s'il touche une cellule pleine ; `grid-move-cylinder grid x y z radius height dx dz` renvoie le nouveau `x`, le nouveau `z` et vrai si un axe a été bloqué. Un pas plus long que le rayon peut traverser un mur mince : découper les grands déplacements.

`grid-move-actor grid x y z vy radius height dx dz dt on-ground` fait un pas complet : horizontal axe par axe en montant au besoin une marche (`*step-height*`, 0,7 m), puis pesanteur (`*gravity*`), atterrissage sur le sol ou une rampe, tête contre le plafond ; au sol, il reste collé en descendant un escalier. Renvoie `x y z vy au-sol bloqué`. Pour sauter : une `vy` positive.

**Hachage spatial** (`spatial.lisp`) :

```lisp
(make-spatial-hash width depth cell-size capacity)  ; zone de WIDTH × DEPTH m
(spatial-hash-clear hash)                            ; à chaque tick
(spatial-hash-insert hash index x z)
(do-spatial-hash (item hash x z radius) ...)         ; candidats : mesurer la vraie distance
```

**Navigation** (`nav.lisp`) : sur un plan de colonnes (X Z), 8 directions, coûts 10 (droit) et 14 (diagonale).

```lisp
(make-nav-map width depth)
(nav-build nav (lambda (x z dx dz) ...))   ; le jeu dit quels pas droits passent ;
                                           ; les diagonales s'en déduisent, sans couper de coin
(make-flow-field nav)
(flow-field-compute field nav goal-x goal-z [max-cost])  ; Dijkstra depuis le but
(flow-field-step field nav x z)            ; → dx dz vers la voisine la plus proche du but
(flow-field-cost field nav x z)            ; +nav-unreached+ hors d'atteinte
(nav-find-path nav sx sz gx gz path :max-nodes 4096)  ; A* : colonnes x + width·z dans PATH,
                                                      ; renvoie leur nombre, ou NIL
```

File de requêtes d'A* : chaque demandeur (un entier) dépose sa requête, traitée à son tour, la plus ancienne d'abord, tant que le budget du tick (en colonnes visitées) n'est pas épuisé ; une recherche commencée va à son terme.

```lisp
(make-path-queue nav :capacity 16 :path-length 512 :max-nodes 4096)
(path-queue-request queue requester sx sz gx gz)  ; remplace sa requête précédente
(path-queue-run queue budget)                     ; à chaque tick
(path-queue-status queue requester)               ; +path-none+ +path-pending+ +path-found+ +path-failed+
(path-queue-path queue requester)                 ; → tableau des colonnes, nombre
(path-queue-goal queue requester)                 ; → gx gz de la requête
(path-queue-release queue requester)
```

`nav-build` alloue (au chargement) ; les recherches n'allouent rien. Un seul tas par plan : pas deux recherches en même temps sur le même plan.

**ECS** (`ecs.lisp`) :

```lisp
(define-component body
  "Docstring facultative."
  (x) (z)                                       ; single-float, initform 0 par défaut
  (radius :initform 0.35)
  (health :type fixnum :initform 3))
(defvar *world* (make-world :capacity 4096))
(let* ((e (spawn-entity world))                ; handle : index + génération << 16
       (i (add-component world e 'body)))      ; champs à leur initform ; renvoie l'index
  (setf (body-x world i) 4.0))
(do-entities (i world :with (body wanderer))   ; boucle sans allocation sur les vivantes
  (incf (body-x world i) 0.1))
(despawn-entity world e)                       ; E devient périmé : (entity-alive-p world e) → NIL
```

- Accesseurs `(composant-champ world index)` en ligne, avec leur `setf`. `entity-handle` donne le handle d'un index, `world-clear` vide le monde, `+no-entity+` (-1) n'est jamais vivant.
- 61 composants au plus ; chaque entité a un masque sur 62 bits (un bit par composant, plus « vivante »). Les masques tiennent dans un fixnum : SBCL compile mal, par `compile-file`, un `load-time-value` déclaré `(unsigned-byte 64)`.
- **Rechargement :** composants et champs gardent leur numéro (par nom). Redéfinir un composant (champ ajouté, type changé) refait les colonnes des mondes vivants, en gardant les valeurs qui tiennent dans le nouveau type ; recompiler ensuite le code qui l'utilise (`game_reload` le fait, les fichiers suivants étant rechargés).

## Modèles en voxels

`voxel-model.lisp` : modèles faits dans l'éditeur [voxelite](../voxelite), chargés et dessinés par les jeux.

```lisp
(let* ((model (make-voxel-model))                       ; palette par défaut (256 ARGB)
       (body (make-voxel-part "corps" 8 12 4 :offset '(-4 0 -2)))
       (arm (make-voxel-part "bras" 2 6 2 :pivot '(1 6 1) :offset '(8 4 1))))
  (voxel-model-add-part model body)                     ; racine : index 0
  (voxel-model-add-part model arm "corps")              ; enfant : le parent d'abord
  (setf (voxel-part-voxel body 3 5 1) 42)               ; index de palette, 0 = vide
  (quat-from-axis-angle! (voxel-part-rotation arm) 1f0 0f0 0f0 0.5f0)) ; autour du pivot
(voxel-renderer-sync renderer model)                    ; remaille les chunks sales (GPU)
(voxel-pose-rest! pose model)                           ; matrices des pièces
(draw-voxel-model shader renderer pose root-matrix)     ; après use-flat-shader ou use-ps1-shader
(draw-voxel-part shader renderer pose index root-matrix) ; une seule pièce, même cachée (isoler)
```

- **Pièce :** boîte de 1 à 256 voxels par axe, un octet par voxel (index de palette ; 0 vide). Le modèle compte en **blocs** ; une pièce a une **finesse** (`voxel-part-resolution`, `:resolution` de `make-voxel-part` : 1, 2, 4 ou 8 voxels par bloc). Voxel (X Y Z) dans le cube (X Y Z)/r–(X+1 Y+1 Z+1)/r de la pièce. Placée dans son parent par sa rotation de repos autour de son pivot, puis son `offset` : pivot, décalage et déplacements des clés en blocs.
- **Pose :** deux matrices par pièce : `voxel-pose-matrix` (voxels → modèle : dessin, visée, boîtes) et `voxel-pose-frame` (repère en blocs → modèle, sans l'échelle de la finesse : celui des enfants, du pivot et des clés).
- **Palette :** `(voxel-model-palette model)`, 256 couleurs `#xAARRGGBB` ; `default-voxel-palette` : 1 à 15 gris, puis 15 teintes × 16 nuances. Après un changement : `voxel-model-mark-all-dirty`.
- **Chunks de 16³** : au pire (damier) 12 288 faces, sous la limite d'un maillage. `(setf voxel-part-voxel)` marque le chunk du voxel et ceux de ses voisins ; `voxel-renderer-sync` (avec un plafond de chunks par appel, facultatif) ne refait que ceux-là, et suit l'ajout ou le remplacement de pièces.
- **Occlusion ambiante par sommet**, dans une pièce (pas d'une pièce à l'autre : elles bougent) ; niveaux dans `*voxel-ao-levels*`.
- `voxel-part-build-chunk` remplit un constructeur sans GPU (testé), sans allocation ; `voxel-model-bounds` donne la boîte du modèle selon une pose.
- **Rayon :** `voxel-part-raycast part ox oy oz dx dy dz max` (repère de la pièce ; DDA sans allocation) → touché ? distance x y z nx ny nz (face d'entrée). Pour viser un modèle, ramener le rayon dans la pièce : `mat4-similarity-inverse!` de `voxel-pose-matrix` (rotation, échelle uniforme et translation) : le rayon garde le paramètre du modèle, les distances se comparent d'une pièce à l'autre.
- **Animation :** un clip (`make-voxel-clip name secondes :loop t :tracks …`) a une piste par pièce animée (`make-voxel-track "bras" keys`, par nom de pièce) ; une image clé (`make-voxel-key temps :offset '(dx dy dz) :rotation '(x y z w) :interpolation :linear`) donne la rotation de la pièce autour de son pivot (elle remplace la rotation de repos) et un déplacement ajouté au décalage de repos. Entre deux clés, selon le mode de la première : `:linear` (linéaire pour le déplacement, sphérique pour la rotation), `:smooth` (de même, départ et arrivée adoucis), `:step` (palier) ; une pièce sans piste reste au repos. `(voxel-model-add-clip model clip)`, `(voxel-model-clip model "marche")`, puis à chaque image `(voxel-pose-evaluate! pose model clip temps)` (sans allocation ; le temps boucle ou est borné, `voxel-clip-time` ; clip NIL : le repos). Clips, pistes et clés sont des valeurs : `copy-voxel-clip` pour en faire un autre.
- **Fichiers `.vxl`** (`voxel-file.lisp`) : `(read-voxel-model "models/robot.vxl")`, `(write-voxel-model model path-ou-flux)`. S-expressions lisibles (palette, pièces nommées, voxels en suites par rangée), comparables dans git. Lecture sûre : pas d'évaluation (`#.`), ni `#S`, `#P`, `#+` ; symboles dans un package jetable ; tout est validé (tailles, index, parents, pistes des clips) avant de construire le modèle. Les clips sont écrits sous `:clips`. Version 2 : `:resolution` par pièce (omise si 1) ; une version 1 se lit (tout à 1).

## Modèles glTF

`gltf.lisp` : modèles glTF 2.0 (`.glb`, ou `.gltf` avec ses tampons en fichiers ou en `data:`), par exemple exportés par voxelite.

- **Lecture, sans fenêtre :** `(read-gltf "assets/models/coffre.glb")` donne un `gltf-scene` (nœuds, maillages, matières, images, animations) ; `gltf-error` s'il est illisible ou hors de ce qui est pris en charge. `gltf-scene-node`, `gltf-scene-animation`, `gltf-animation-names`, `gltf-scene-bounds`.
- **Pris en charge :** triangles, `POSITION`, `NORMAL`, `TEXCOORD_0`, `COLOR_0` ; couleur de base (facteur × couleur du sommet, texture filtrée au plus proche) ; hiérarchie (translation, rotation, échelle, ou matrice) ; animations de translation, rotation et échelle en LINEAR, STEP et CUBICSPLINE. Ignorés : peau, morphes, caméras, lumières, le reste du PBR. 65 536 sommets au plus par primitive.
- **Pose :** `(make-gltf-pose scene)`, puis à chaque image `(gltf-pose-evaluate! pose scene animation secondes)` (sans allocation ; NIL : le repos). Le temps boucle si `gltf-animation-loop` (des `extras` de l'animation, vrai par défaut), sinon il est borné. `gltf-pose-matrix pose nœud`.
- **GPU :** `(load-gltf-model scene)` au chargement (thread principal), `(draw-gltf-model shader model pose base)` après `use-ps1-shader` ou `use-flat-shader` (BASE : matrice de placement dans le monde, sans allocation), `unload-gltf-model`.
- Pour d'autres maillages en triangles : `builder-vertex` (renvoie le numéro du sommet) et `builder-triangle`.

**Lire une cible de rendu :** `begin-3d target r g b 0` l'efface en transparent, `read-render-target-rgba` (après `end-3d`) en donne les pixels, ligne du haut d'abord : pour un export (planches de sprites), pas à chaque image.

## Règles du jeu hôte

- **raylib :** ne jamais l'appeler hors du thread principal ; passer par `call-in-main-thread`.
- **Clavier et souris :** les lire avec `key-down-p` et `key-pressed-p` (et `next-char`), `mouse-x`, `mouse-y`, `mouse-button-*-p` et `mouse-wheel-move`, jamais `raylib:is-key-down` ou `raylib:get-mouse-x`, sinon `game_input` est sans effet.
- **Simulation :** tout tirage aléatoire passe par `make-rng` et `rng-*`, jamais par `random`, pour qu'elle se rejoue à l'identique.
- **Float traps :** masqués seulement autour de la boucle principale (`run-game` s'en charge).
- **Noms :** ne pas nommer une fonction d'après un symbole de `CL` (`speed`, `step`…) : verrou de package de SBCL.
- **Fenêtre cachée :** macOS la ralentit (environ 9 images/s). Pour tester la logique, préférer `game_control` `step`.

## Sécurité

- Le serveur n'écoute que sur `127.0.0.1` et exige le jeton `LISP_GAME_MCP_TOKEN` (32 caractères minimum). Il refuse les en-têtes `Origin` et `Host` non locaux. **Ne jamais affaiblir ces contrôles :** `game_eval` évalue du Lisp arbitraire.
- Ne jamais versionner le jeton (`.mcp-token`).
- Le pont n'ouvre aucun port. Il relève `GET /console/outbox` avec le jeton et refuse une URL qui n'est pas locale.

## Tests

```sh
sbcl --non-interactive --load scripts/test.lisp
```

Les suites couvrent :

- la file de tâches ;
- le choix des fichiers rechargés ;
- le générateur ;
- l'horloge ;
- le texte sans allocation ;
- la souris simulée ;
- les maths 3D, les quaternions, la caméra en orbite et le constructeur de maillage (sans allocation) ;
- les modèles en voxels : faces cachées, occlusion ambiante, chunks, pose, animation (interpolation, pose sans allocation), rayon (sans allocation), format `.vxl` (aller-retour avec clips, fichiers refusés).

Tout tourne sans fenêtre.

## Licence

MIT.
