(defpackage #:game-kit
  (:use #:cl)
  (:documentation "Noyau d'un jeu raylib en Common Lisp (SBCL) modifiable à chaud
par Claude Code : boucle, serveur MCP local, outils game_*, file de tâches vers
le thread principal, console reliée à Claude, dessin et texte sans allocation,
scènes, horloge à pas fixe, générateur à graine. Voir README.md.")
  (:export
   ;; Lancement (engine.lisp)
   #:run-game #:*state* #:update #:draw #:game-snapshot
   #:*window-width* #:*window-height* #:*window-title* #:*start-fullscreen*
   #:*frame* #:*paused* #:*last-error* #:*fixed-dt* #:*captures-directory*
   #:*draw-override* #:guarded #:clear-error #:capture-screen
   #:toggle-fullscreen-window
   ;; Scènes (scene.lisp)
   #:scene #:scene-update #:scene-draw #:scene-enter #:scene-exit #:scene-snapshot
   #:game-state #:make-game-state #:current-scene #:change-scene
   ;; Serveur et outils MCP (mcp-server.lisp, mcp-tools.lisp)
   #:*mcp-port* #:*mcp-address* #:*mcp-server-name* #:*mcp-token-variable*
   #:define-mcp-tool #:ht #:to-json #:json-value
   #:*eval-package* #:*reload-systems* #:*infrastructure-files*
   ;; File de tâches (jobs.lisp)
   #:call-in-main-thread #:run-pending-jobs #:*jobs* #:*drawing-jobs*
   #:job-error #:job-error-message #:job-error-backtrace
   ;; Saisie (input.lisp)
   #:key-down-p #:key-pressed-p #:next-char #:*game-text-input* #:simulate-text #:*simulated-keys*
   #:mouse-x #:mouse-y #:mouse-button-down-p #:mouse-button-pressed-p
   #:mouse-button-released-p #:mouse-wheel-move #:*simulated-mouse*
   #:*simulated-buttons* #:*simulated-wheel*
   #:capture-mouse #:release-mouse #:mouse-captured-p #:mouse-delta-x #:mouse-delta-y
   #:simulate-mouse-delta
   ;; Dessin sans allocation (draw.lisp)
   #:color-value #:clear-background #:draw-rectangle #:draw-line
   #:draw-text #:draw-text-centered #:measure-text #:text-size
   #:*text-reference-height* #:*min-text-size*
   #:make-text-buffer #:write-integer-into #:encode-utf8-into #:with-c-text
   ;; Console (console.lisp)
   #:*console* #:*console-toggle-char* #:console-open-p
   #:console-add-reply #:console-take-outbox
   ;; Horloge à pas fixe (fixed-clock.lisp)
   #:fixed-clock #:make-fixed-clock #:*default-tick-rate* #:clock-consume
   #:clock-alpha #:clock-reset #:clock-time-scale #:clock-paused-p
   #:clock-tick-dt #:clock-dropped #:*max-time-scale*
   ;; Générateur à graine (rng.lisp)
   #:rng #:make-rng #:copy-rng #:rng-next #:rng-below #:rng-float #:rng-range
   ;; Banc d'essai de rendu (bench.lisp)
   #:run-benchmark #:run-profile
   ;; Maths 3D (math3d.lisp)
   #:mat4 #:make-mat4 #:mat4-identity! #:mat4-mul! #:mat4-perspective!
   #:mat4-look-at! #:mat4-translation! #:mat4-rotation-y! #:mat4-transform-point
   #:vec3-dot #:vec3-cross #:vec3-length #:vec3-normalize #:yaw-pitch-forward
   #:mat4-rotation-x! #:mat4-rotation-z! #:mat4-rigid-inverse! #:mat4-similarity-inverse! #:mat4-from-quat-pivot!
   #:quat #:make-quat #:quat-set! #:quat-identity! #:quat-normalize!
   #:quat-from-axis-angle! #:quat-mul! #:quat-slerp! #:quat-rotate
   ;; Rendu 3D (render3d.lisp)
   #:with-array-pointer
   #:mesh-builder #:make-mesh-builder #:builder-reset #:builder-quad #:builder-face
   #:builder-quad-colors #:builder-vertex #:builder-triangle
   #:builder-vertex-count #:builder-index-count #:builder-quad-capacity
   #:mesh #:load-mesh #:update-mesh #:unload-mesh #:mesh-index-count
   #:load-texture-rgba #:unload-texture-id
   #:render-target #:ensure-render-target #:release-render-target #:render-target-size
   #:target-width #:target-height #:*render-height* #:window-pixel-size
   #:read-render-target-rgba
   #:begin-3d #:end-3d #:set-depth-test #:blit-render-target #:draw-screen-sprite
   #:camera3d #:camera-x #:camera-y #:camera-z #:camera-yaw #:camera-pitch
   #:camera-fov #:camera-near #:camera-far #:camera-update #:camera-right
   #:camera-view #:camera-projection #:camera-view-projection
   #:camera-look #:camera-walk-vector #:camera-sees-box-p #:*max-pitch*
   #:camera-up #:camera-orbit #:camera-ray
   #:builder-bounds #:mesh-bounds #:draw-mesh-culled
   #:light-set #:make-light-set #:lights-clear #:lights-ambient #:lights-add
   #:lights-move #:lights-set-color #:lights-count #:lights-pick-nearest
   #:+max-shader-lights+
   #:atlas #:load-atlas #:load-atlas-file #:read-image-rgba #:unload-atlas #:atlas-uv #:atlas-texture
   #:*dithering* #:*color-levels*
   #:ps1-shader #:use-ps1-shader #:draw-mesh
   #:shader-program #:flat-shader #:use-flat-shader #:white-texture
   #:*flat-vertex-shader* #:*flat-fragment-shader*
   #:*ps1-vertex-shader* #:*ps1-fragment-shader*
   #:*fog-start* #:*fog-end* #:*affine-textures* #:*affine-fade-start* #:*affine-fade-end*
   ;; Sprites face caméra (billboard.lisp)
   #:sprite-batch #:make-sprite-batch #:unload-sprite-batch #:sprite-batch-begin
   #:sprite-batch-add #:sprite-batch-count #:sprite-batch-draw
   ;; Monde en grille (grid.lisp)
   #:cell #:cell-array #:+cell-empty+ #:+cell-wall+ #:*solid-kinds*
   #:make-cell #:cell-kind #:cell-material
   #:grid #:make-grid #:grid-width #:grid-height #:grid-depth #:grid-cell-size
   #:grid-origin-x #:grid-origin-y #:grid-origin-z #:grid-chunk-width #:grid-chunk-height
   #:grid-cells #:grid-in-bounds-p #:grid-cell #:grid-solid-p #:grid-solid-at-p
   #:grid-cell-coords #:grid-cell-center #:grid-raycast
   #:*grid-face-directions* #:grid-chunk-counts #:grid-cell-chunk
   #:grid-chunk-face-count #:grid-max-chunk-faces #:grid-build-chunk
   #:+cell-stairs-east+ #:+cell-stairs-west+ #:+cell-stairs-south+ #:+cell-stairs-north+
   #:*stairs-steps* #:stairs-kind-p #:stairs-direction #:grid-floor-height
   ;; Collisions (collide.lisp)
   #:grid-cylinder-blocked-p #:grid-move-cylinder
   #:*gravity* #:*step-height* #:grid-move-actor #:grid-support-height
   ;; Hachage spatial (spatial.lisp)
   #:spatial-hash #:make-spatial-hash #:spatial-hash-clear #:spatial-hash-insert
   #:spatial-hash-count #:do-spatial-hash
   ;; Navigation (nav.lisp)
   #:nav-map #:make-nav-map #:nav-map-width #:nav-map-depth #:nav-build #:nav-link-p
   #:flow-field #:make-flow-field #:flow-field-compute #:flow-field-cost #:flow-field-step
   #:flow-field-goal-x #:flow-field-goal-z #:+nav-unreached+ #:nav-find-path
   #:path-queue #:make-path-queue #:path-queue-request #:path-queue-release #:path-queue-run
   #:path-queue-status #:path-queue-path #:path-queue-goal
   #:+path-none+ #:+path-pending+ #:+path-found+ #:+path-failed+
   ;; ECS (ecs.lisp)
   #:+no-entity+ #:world #:make-world #:world-clear #:world-capacity
   #:world-entity-count #:world-high-water
   #:define-component #:component-id #:components-mask
   #:entity-index #:entity-generation #:entity-handle #:entity-alive-p
   #:spawn-entity #:despawn-entity #:add-component #:remove-component
   #:has-component-p #:do-entities
   ;; Modèles en voxels (voxel-model.lisp)
   #:voxel-array #:voxel-palette #:+voxel-chunk+ #:+voxel-max-size+ #:+voxel-chunk-max-quads+
   #:palette-rgb #:argb #:hsv-argb #:default-voxel-palette
   #:voxel-part #:make-voxel-part #:voxel-part-name #:voxel-part-parent
   #:voxel-part-width #:voxel-part-height #:voxel-part-depth #:voxel-part-voxels
   #:voxel-part-pivot-x #:voxel-part-pivot-y #:voxel-part-pivot-z
   #:voxel-part-offset-x #:voxel-part-offset-y #:voxel-part-offset-z
   #:voxel-part-rotation #:voxel-part-visible-p #:voxel-part-dirty
   #:voxel-part-chunk-counts #:voxel-part-in-bounds-p #:voxel-part-voxel
   #:voxel-part-mark-dirty #:voxel-part-mark-all-dirty #:voxel-part-count
   #:voxel-model #:make-voxel-model #:voxel-model-palette #:voxel-model-parts
   #:voxel-model-part-count #:voxel-model-part #:voxel-model-part-index
   #:voxel-model-add-part #:voxel-model-mark-all-dirty
   #:*voxel-ao-levels* #:voxel-part-build-chunk
   #:voxel-key #:make-voxel-key #:voxel-key-time #:voxel-key-x #:voxel-key-y #:voxel-key-z
   #:voxel-key-rotation #:voxel-key-interpolation #:voxel-interpolation #:voxel-track #:make-voxel-track #:voxel-track-part #:voxel-track-keys
   #:voxel-clip #:make-voxel-clip #:copy-voxel-clip #:voxel-clip-name #:voxel-clip-duration
   #:voxel-clip-loop-p #:voxel-clip-tracks #:voxel-clip-track #:voxel-clip-time #:voxel-track-sample
   #:voxel-model-clips #:voxel-model-clip #:voxel-model-add-clip
   #:voxel-pose #:make-voxel-pose #:voxel-pose-ensure #:voxel-pose-matrix #:voxel-pose-frame #:voxel-pose-rest!
   #:voxel-part-resolution #:*voxel-resolutions*
   #:voxel-pose-evaluate!
   #:voxel-model-bounds
   #:voxel-renderer #:make-voxel-renderer #:unload-voxel-renderer #:voxel-renderer-sync
   #:draw-voxel-model #:draw-voxel-part #:voxel-part-raycast
   ;; Format .vxl (voxel-file.lisp)
   #:+voxel-file-version+ #:write-voxel-model #:read-voxel-model #:parse-voxel-model
   ;; glTF (gltf.lisp)
   #:read-gltf #:gltf-error #:decode-base64
   #:gltf-scene #:gltf-scene-nodes #:gltf-scene-order #:gltf-scene-meshes #:gltf-scene-materials
   #:gltf-scene-images #:gltf-scene-animations #:gltf-scene-node #:gltf-scene-animation
   #:gltf-animation-names #:gltf-scene-bounds
   #:gltf-node #:gltf-node-name #:gltf-node-parent #:gltf-node-children #:gltf-node-mesh
   #:gltf-node-translation #:gltf-node-rotation #:gltf-node-scale
   #:gltf-primitive #:gltf-primitive-positions #:gltf-primitive-normals #:gltf-primitive-uvs
   #:gltf-primitive-colors #:gltf-primitive-indices #:gltf-primitive-material
   #:gltf-primitive-vertex-count
   #:gltf-material #:gltf-material-name #:gltf-material-color #:gltf-material-image
   #:gltf-image #:gltf-image-octets #:gltf-image-width #:gltf-image-height
   #:gltf-animation #:gltf-animation-name #:gltf-animation-duration #:gltf-animation-loop
   #:gltf-animation-channels #:gltf-animation-time
   #:gltf-pose #:make-gltf-pose #:gltf-pose-evaluate! #:gltf-pose-matrix
   #:fill-primitive-builder #:gltf-model #:gltf-model-scene #:load-gltf-model #:unload-gltf-model
   #:draw-gltf-model))
