(in-package #:game-kit/tests)

(def-suite grid :description "Grille, rayon DDA, maillage par chunks et collisions.")
(in-suite grid)

(defun room-grid ()
  "Grille 6×3×5 de cellules de 2 m, origine Y à -2 : sol plein (Y 0), une salle
d'air (Y 1), plafond plein (Y 2) ; murs tout autour, et un pilier en (3 1 2)."
  (let ((g (game-kit:make-grid 6 3 5 :cell-size 2f0 :origin-y -2f0
                                     :fill game-kit:+cell-wall+ :chunk-width 4 :chunk-height 3)))
    (loop for z from 1 to 3
          do (loop for x from 1 to 4
                   do (setf (game-kit:grid-cell g x 1 z) game-kit:+cell-empty+)))
    (setf (game-kit:grid-cell g 3 1 2) (game-kit:make-cell game-kit:+cell-wall+ 7))
    g))

(test cells-and-coordinates
  (let ((g (room-grid)))
    (is (game-kit:grid-solid-p g 0 1 1))
    (is (not (game-kit:grid-solid-p g 1 1 1)))
    (is (game-kit:grid-solid-p g -1 1 1) "Hors de la grille : plein.")
    (is (= 7 (game-kit:cell-material (game-kit:grid-cell g 3 1 2))))
    (is (equal '(1 1 2) (multiple-value-list (game-kit:grid-cell-coords g 3f0 1f0 5f0))))
    (is (equal '(3f0 1f0 5f0) (multiple-value-list (game-kit:grid-cell-center g 1 1 2))))
    (is (game-kit:grid-solid-at-p g 3f0 -0.5f0 5f0) "Sous le sol.")))

(test raycast-hits-walls-and-pillar
  (let ((g (room-grid)))
    ;; Depuis (3 1 5), vers +X : le pilier (3 1 2) commence à x = 6.
    (multiple-value-bind (hit distance x y z nx ny nz)
        (game-kit:grid-raycast g 3f0 1f0 5f0 1f0 0f0 0f0 100f0)
      (is (eq t hit))
      (is (near-p 3f0 distance))
      (is (equal '(3 1 2 -1 0 0) (list x y z nx ny nz))))
    ;; Vers le bas : le sol, à 1 m.
    (multiple-value-bind (hit distance x y z nx ny nz)
        (game-kit:grid-raycast g 3f0 1f0 5f0 0f0 -1f0 0f0 100f0)
      (is (eq t hit))
      (is (near-p 1f0 distance))
      (is (equal '(1 0 2 0 1 0) (list x y z nx ny nz))))
    ;; Trop court : rien.
    (is (null (game-kit:grid-raycast g 3f0 1f0 5f0 1f0 0f0 0f0 2f0)))
    ;; En diagonale vers le nord-ouest : le mur ouest (x = 2) ou nord (z = 2).
    (multiple-value-bind (hit distance x y z) (game-kit:grid-raycast g 3f0 1f0 5f0 -1f0 0f0 -1f0 100f0)
      (declare (ignore y))
      (is (eq t hit))
      (is (near-p 1f0 distance))
      (is (or (= x 0) (= z 0))))))

(test raycast-does-not-allocate
  (let ((g (room-grid)))
    (game-kit:grid-raycast g 3f0 1f0 5f0 1f0 0.1f0 0.3f0 100f0)
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 1000) (game-kit:grid-raycast g 3f0 1f0 5f0 1f0 0.1f0 0.3f0 100f0))
      (is (< (- (sb-ext:get-bytes-consed) before) 1024)))))

(test chunk-faces-face-the-air
  "La salle a 12 cellules d'air ; le pilier en prend une. Faces visibles : sol et
plafond des 11 cellules d'air, les murs qui les entourent, et 4 faces du pilier."
  (let* ((g (room-grid))
         (total (loop for cx below 2 sum (game-kit:grid-chunk-face-count g cx 0 0)
                      sum (game-kit:grid-chunk-face-count g cx 0 1))))
    ;; 11 sols + 11 plafonds + murs : 4 côtés de 4 et 3 cases = 14, plus 4 du pilier.
    (is (= (+ 11 11 14 4) total))
    (is (equal '(2 1 2) (multiple-value-list (game-kit:grid-chunk-counts g))))
    (let ((builder (game-kit:make-mesh-builder (* 4 (game-kit:grid-max-chunk-faces g)))))
      (game-kit:grid-build-chunk builder g 0 0 0
                                 (lambda (cell face) (declare (ignore cell face))
                                   (values 0f0 0f0 1f0 1f0))
                                 :divisions 2)
      (is (= (* 4 4 (game-kit:grid-chunk-face-count g 0 0 0))
             (game-kit:builder-vertex-count builder))))))

(test cylinder-slides-along-walls
  (let ((g (room-grid)))
    (is (not (game-kit:grid-cylinder-blocked-p g 3f0 0f0 5f0 0.3f0 1.8f0)))
    (is (game-kit:grid-cylinder-blocked-p g 2.2f0 0f0 5f0 0.3f0 1.8f0) "Contre le mur ouest.")
    ;; Vers le nord-ouest contre le mur ouest : X bloqué, Z passe.
    (multiple-value-bind (x z blocked)
        (game-kit:grid-move-cylinder g 2.4f0 0f0 5f0 0.3f0 1.8f0 -0.2f0 0.5f0)
      (is (near-p 2.4f0 x))
      (is (near-p 5.5f0 z))
      (is (eq t blocked)))
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 1000) (game-kit:grid-move-cylinder g 3f0 0f0 5f0 0.3f0 1.8f0 0.01f0 0.01f0))
      (is (< (- (sb-ext:get-bytes-consed) before) 1024)))))

(defun stairs-grid ()
  "Grille 6×5×3 de cellules de 2 m, origine Y à -2. Sol bas (dessus à 0) à
l'ouest (X 0 à 2) ; à l'est (X 4 et 5), sol haut (dessus à 2) ; en X 3, un
escalier qui monte vers l'est. Air au-dessus, plafond à Y 4."
  (let ((g (game-kit:make-grid 6 5 3 :cell-size 2f0 :origin-y -2f0 :fill game-kit:+cell-wall+)))
    (dotimes (z 3)
      (loop for x from 0 to 2 do (setf (game-kit:grid-cell g x 1 z) game-kit:+cell-empty+
                                       (game-kit:grid-cell g x 2 z) game-kit:+cell-empty+
                                       (game-kit:grid-cell g x 3 z) game-kit:+cell-empty+))
      (setf (game-kit:grid-cell g 3 1 z) game-kit:+cell-stairs-east+
            (game-kit:grid-cell g 3 2 z) game-kit:+cell-empty+
            (game-kit:grid-cell g 3 3 z) game-kit:+cell-empty+)
      (loop for x from 4 to 5 do (setf (game-kit:grid-cell g x 2 z) game-kit:+cell-empty+
                                       (game-kit:grid-cell g x 3 z) game-kit:+cell-empty+)))
    g))

(test floor-height-on-floors-and-stairs
  (let ((g (stairs-grid)))
    (is (near-p 0f0 (game-kit:grid-floor-height g 1f0 0.5f0 3f0)))
    (is (near-p 2f0 (game-kit:grid-floor-height g 9f0 2.5f0 3f0)))
    ;; Escalier de X 6 à 8 : rampe de 0 à 2.
    (is (near-p 0.5f0 (game-kit:grid-floor-height g 6.5f0 1f0 3f0)))
    (is (near-p 1.5f0 (game-kit:grid-floor-height g 7.5f0 1.6f0 3f0)))
    (is (not (game-kit:grid-solid-p g 3 1 1)) "Un escalier n'est pas plein.")))

(defun walk (g x y z dx steps)
  "Marche de STEPS pas de DX le long de X, au sol ; renvoie X Y."
  (let ((vy 0f0) (ground t))
    (dotimes (i steps)
      (multiple-value-setq (x y z vy ground)
        (game-kit:grid-move-actor g x y z vy 0.3f0 1.8f0 dx 0f0 (/ 1f0 60) ground)))
    (values x y)))

(test actor-climbs-and-descends-stairs
  (let ((g (stairs-grid)))
    ;; Du sol bas vers l'est : il monte l'escalier et finit sur le sol haut.
    (multiple-value-bind (x y) (walk g 2f0 0f0 3f0 0.05f0 200)
      (is (> x 9f0))
      (is (near-p 2f0 y)))
    ;; Et redescend vers l'ouest sans décoller.
    (multiple-value-bind (x y) (walk g 10f0 2f0 3f0 -0.05f0 200)
      (is (< x 3f0))
      (is (near-p 0f0 y)))))

(test actor-falls-and-jumps
  (let ((g (stairs-grid)))
    ;; Lâché à 1,5 m au-dessus du sol bas : il tombe et atterrit.
    (let ((x 1f0) (y 1.5f0) (z 3f0) (vy 0f0) (ground nil))
      (dotimes (i 120)
        (multiple-value-setq (x y z vy ground)
          (game-kit:grid-move-actor g x y z vy 0.3f0 1.8f0 0f0 0f0 (/ 1f0 60) ground)))
      (is (near-p 0f0 y))
      (is (eq t ground)))
    ;; Saut : il monte, puis retombe au sol.
    (let ((x 1f0) (y 0f0) (z 3f0) (vy 5f0) (ground nil) (highest 0f0))
      (dotimes (i 120)
        (multiple-value-setq (x y z vy ground)
          (game-kit:grid-move-actor g x y z vy 0.3f0 1.8f0 0f0 0f0 (/ 1f0 60) ground))
        (setf highest (max highest y)))
      (is (< 0.5f0 highest 1f0))
      (is (near-p 0f0 y)))
    ;; Contre la marche de 2 m du sol haut sans escalier, il ne monte pas.
    (let ((g2 (stairs-grid)))
      (dotimes (z 3) (setf (game-kit:grid-cell g2 3 1 z) game-kit:+cell-wall+))
      ;; X 3 plein jusqu'à 2 m : le mur fait 2 m, plus qu'une marche.
      (multiple-value-bind (x y) (walk g2 4f0 0f0 3f0 0.05f0 100)
        (declare (ignore y))
        (is (< x 6f0))))
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 1000)
        (game-kit:grid-move-actor g 6.5f0 0.5f0 3f0 0f0 0.3f0 1.8f0 0.01f0 0f0 (/ 1f0 60) t))
      (is (< (- (sb-ext:get-bytes-consed) before) 1024)))))

(test stairs-are-meshed-as-steps
  (let* ((g (stairs-grid))
         (builder (game-kit:make-mesh-builder (game-kit:grid-max-chunk-faces g))))
    (game-kit:grid-build-chunk builder g 0 0 0
                               (lambda (cell face) (declare (ignore cell face)) (values 0f0 0f0 1f0 1f0)))
    ;; 3 escaliers × 4 marches × 4 faces, plus les faces des cellules pleines.
    (is (>= (game-kit:builder-vertex-count builder) (* 4 3 4 4)))))

(test spatial-hash-finds-neighbours
  (let ((hash (game-kit:make-spatial-hash 20f0 20f0 2f0 16)))
    (game-kit:spatial-hash-insert hash 1 3f0 3f0)
    (game-kit:spatial-hash-insert hash 2 3.5f0 3.2f0)
    (game-kit:spatial-hash-insert hash 3 15f0 15f0)
    (game-kit:spatial-hash-insert hash 4 -5f0 -5f0) ; hors zone : case du bord
    (let ((found '()))
      (game-kit:do-spatial-hash (item hash 3f0 3f0 1f0) (push item found))
      (is (equal '(1 2) (sort found #'<))))
    (let ((found '()))
      (game-kit:do-spatial-hash (item hash 0.5f0 0.5f0 0.5f0) (push item found))
      (is (equal '(4) found)))
    (game-kit:spatial-hash-clear hash)
    (let ((count 0))
      (game-kit:do-spatial-hash (item hash 3f0 3f0 30f0) (incf count))
      (is (= 0 count)))
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 1000)
        (game-kit:spatial-hash-clear hash)
        (game-kit:spatial-hash-insert hash i 3f0 3f0)
        (game-kit:do-spatial-hash (item hash 3f0 3f0 2f0) item))
      (is (< (- (sb-ext:get-bytes-consed) before) 1024)))))

(test actor-stays-on-the-edge-of-a-dais
  "Un acteur qui sort d'une estrade reste porté tant qu'un bout de lui la
touche, puis tombe sans la chevaucher."
  (let ((g (stairs-grid)))
    ;; Du sol haut (dessus à 2) vers l'ouest, au-dessus du sol bas : l'escalier
    ;; comblé, le sol haut va de X 6 à 12, son bord est en X 6.
    (dotimes (z 3) (setf (game-kit:grid-cell g 3 1 z) game-kit:+cell-wall+))
    (let ((x 9f0) (y 2f0) (z 3f0) (vy 0f0) (ground t) (lowest-overlap 0f0))
      (dotimes (i 200)
        (multiple-value-setq (x y z vy ground)
          (game-kit:grid-move-actor g x y z vy 0.3f0 1.8f0 -0.02f0 0f0 (/ 1f0 60) ground))
        ;; Tant qu'il est plus bas que le sol haut, il ne le chevauche pas.
        (when (< y 1.99f0)
          ;; Recouvrement : le côté est du cylindre (X + 0,3) encore au-dessus du sol haut.
          (setf lowest-overlap (max lowest-overlap (- (+ x 0.3f0) 6f0)))))
      (is (< x 5.7f0) "Il est parti vers l'ouest.")
      (is (<= lowest-overlap 0.01f0) "Jamais à la fois sous le bord et dessus.")
      (is (< (abs y) 0.001f0) "Il a atterri sur le sol bas."))
    ;; Sur un escalier, le centre seul compte : la rampe ne fait pas flotter.
    (let ((g2 (stairs-grid)))
      (is (< (abs (- (game-kit:grid-support-height g2 7f0 2f0 3f0 0.3f0)
                     (game-kit:grid-floor-height g2 7f0 2f0 3f0)))
             0.001f0)))))
