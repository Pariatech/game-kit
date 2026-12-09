# game-kit

Noyau réutilisable d'un jeu Common Lisp (SBCL, raylib) modifiable à chaud par Claude Code. Le mode d'emploi, l'API et les règles sont dans `README.md` ; les mesures de rendu dans `docs/mesures.md`.

## Fichiers (`src/`, dans l'ordre de chargement)
- `package.lisp` : le package `game-kit` et tout ce qu'il exporte. Un symbole utilisé par un jeu doit y être.
- `mcp-server.lisp` : serveur MCP (Hunchentoot, JSON-RPC, 127.0.0.1, jeton Bearer, `Origin`/`Host` locaux), `define-mcp-tool`, `ht`, `to-json`, et `GET /console/outbox`.
- `jobs.lisp` : `call-in-main-thread`, `run-pending-jobs`, `*drawing-jobs*` (fin du dessin, pour les captures).
- `input.lisp` : clavier et souris, réels et simulés (`key-down-p`, `key-pressed-p`, `next-char`, `mouse-x`, `mouse-button-pressed-p`, `mouse-wheel-move`…), souris capturée et son déplacement (`capture-mouse`, `mouse-delta-x`).
- `draw.lisp` : dessin et texte sans allocation, `text-size`.
- `engine.lisp` : `run-game`, `run-frame`, `update` et `draw` (génériques), `guarded`, mesure par section (`timed`), captures, plein écran.
- `mcp-tools.lisp` : outils `game_*`, rechargement (`*reload-systems*`, `*infrastructure-files*`, `record-loaded-digests`).
- `console.lisp` : console reliée à Claude.
- `rng.lisp`, `fixed-clock.lisp` : générateur PCG32, horloge à pas fixe.
- `scene.lisp` : scènes, `game-state`, `make-game-state`, `change-scene`.
- `bench.lisp` : `game_benchmark` (variante `scene` : la scène du jeu), `game_profile`.
- `math3d.lisp` : vecteurs en valeurs multiples, `mat4` par colonnes, fonctions `!` sans allocation.
- `render3d.lisp` : liaisons rlgl de raylib 6 (`%rl-…`), constructeur de maillage, maillages GPU (boîte englobante), textures, atlas, cible basse résolution, `camera3d` (regard, cône de vue), lumières (`light-set`), shader PS1 (Gouraud, tramage, brouillard).
- `billboard.lisp` : sprites face caméra en un lot (`sprite-batch`).
- `grid.lisp` : grille 3D de cellules, `grid-raycast` (DDA), maillage par chunks (`grid-build-chunk`).
- `collide.lisp` : cylindre contre la grille (`grid-move-cylinder`), acteur avec gravité, marches et saut (`grid-move-actor`).
- `spatial.lisp` : hachage spatial préalloué (`do-spatial-hash`).
- `ecs.lisp` : monde, handles à génération, `define-component` (colonnes SoA), `do-entities`, reconstruction au rechargement.

## Règles
- Rien de propre à un jeu ici : un réglage de jeu passe par un paramètre de `run-game` ou une variable spéciale exportée.
- Code chaud sans allocation (voir README) ; vérifier avec `game_profile` en mode `alloc`.
- Ne jamais affaiblir les contrôles de sécurité du serveur ; ne jamais versionner de jeton.
- Tests : `sbcl --non-interactive --load scripts/test.lisp` (sans fenêtre). Un jeu hôte (rogue-company) sert de test d'intégration : ses tests et `game_reload` doivent passer après un changement ici.
