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
