(in-package #:game-kit/tests)

(def-suite voxel-model :description "Modèles en voxels : données, maillage avec occlusion ambiante, pose.")
(in-suite voxel-model)

(defun quad-corner-lights (builder quad)
  "Composante rouge des 4 coins du quad QUAD."
  (let ((v (game-kit::builder-vertices builder)))
    (loop for k below 4
          collect (aref v (+ (* (+ (* 4 quad) k) game-kit::+vertex-floats+) 5)))))

(defun quad-corners (builder quad)
  (let ((v (game-kit::builder-vertices builder)))
    (loop for k below 4
          collect (loop for c below 3
                        collect (aref v (+ (* (+ (* 4 quad) k) game-kit::+vertex-floats+) c))))))

(defun white-palette ()
  (let ((palette (game-kit:default-voxel-palette)))
    (setf (aref palette 1) #xffffffff)
    palette))

(defun chunk-builder ()
  (game-kit:make-mesh-builder game-kit:+voxel-chunk-max-quads+))

(test palette
  (let ((palette (game-kit:default-voxel-palette)))
    (is (= 256 (length palette)))
    (is (= #xff000000 (aref palette 1)))
    (is (= #xffffffff (aref palette 15)))
    (is (every (lambda (c) (= #xff (ldb (byte 8 24) c))) (subseq palette 1)))
    (is (= 255 (length (remove-duplicates (subseq palette 1)))) "Couleurs toutes distinctes."))
  (multiple-value-bind (r g b) (game-kit:palette-rgb (game-kit:argb 255 0 51))
    (is (near-p 1f0 r)) (is (near-p 0f0 g)) (is (near-p 0.2f0 b))))

(test voxels-and-bounds
  (let ((part (game-kit:make-voxel-part "p" 3 4 5)))
    (is (zerop (game-kit:voxel-part-voxel part 1 2 3)))
    (setf (game-kit:voxel-part-voxel part 1 2 3) 7)
    (is (= 7 (game-kit:voxel-part-voxel part 1 2 3)))
    (is (zerop (game-kit:voxel-part-voxel part -1 2 3)) "Hors de la pièce : vide.")
    (is (zerop (game-kit:voxel-part-voxel part 3 0 0)))
    (is (= 1 (game-kit:voxel-part-count part)))
    (signals error (setf (game-kit:voxel-part-voxel part 0 4 0) 1))
    (signals error (game-kit:make-voxel-part "trop" 257 1 1))))

(test lone-voxel-has-six-bright-faces
  (let ((part (game-kit:make-voxel-part "p" 3 3 3))
        (builder (chunk-builder)))
    (setf (game-kit:voxel-part-voxel part 1 1 1) 1)
    (is (= 6 (game-kit:voxel-part-build-chunk builder part (white-palette) 0 0 0)))
    (dotimes (quad 6)
      (is (every (lambda (l) (near-p 1f0 l)) (quad-corner-lights builder quad))))
    ;; Les faces regardent vers l'extérieur, dans l'ordre +X -X +Y -Y +Z -Z.
    (loop for normal in '((1f0 0f0 0f0) (-1f0 0f0 0f0) (0f0 1f0 0f0)
                          (0f0 -1f0 0f0) (0f0 0f0 1f0) (0f0 0f0 -1f0))
          for quad from 0
          do (is (points-near-p normal (quad-normal builder quad))))
    ;; La face +X est dans le plan X = 2.
    (is (every (lambda (corner) (= 2f0 (first corner))) (quad-corners builder 0)))))

(test hidden-faces-are-skipped
  (let ((part (game-kit:make-voxel-part "p" 4 4 4))
        (builder (chunk-builder)))
    (setf (game-kit:voxel-part-voxel part 1 1 1) 1
          (game-kit:voxel-part-voxel part 2 1 1) 1)
    (is (= 10 (game-kit:voxel-part-build-chunk builder part (white-palette) 0 0 0)))
    ;; Un cube plein de 4³ : 6 × 16 faces.
    (dotimes (x 4) (dotimes (y 4) (dotimes (z 4) (setf (game-kit:voxel-part-voxel part x y z) 1))))
    (is (= 96 (game-kit:voxel-part-build-chunk builder part (white-palette) 0 0 0)))))

(test ambient-occlusion-darkens-corners
  "Un sol avec un mur derrière : le dessus du sol est plus sombre contre le mur."
  (let ((part (game-kit:make-voxel-part "p" 1 2 2))
        (builder (chunk-builder))
        (levels game-kit:*voxel-ao-levels*))
    (setf (game-kit:voxel-part-voxel part 0 0 0) 1  ; sol
          (game-kit:voxel-part-voxel part 0 1 1) 1) ; mur, au-dessus du voisin en +Z
    (game-kit:voxel-part-build-chunk builder part (white-palette) 0 0 0)
    ;; Le dessus du sol (0 0 0) : la seule face +Y qui touche Y = 1 en Z ≤ 1.
    (let ((top (loop for quad below (/ (game-kit:builder-vertex-count builder) 4)
                     when (and (points-near-p '(0f0 1f0 0f0) (quad-normal builder quad))
                               (every (lambda (c) (= 1f0 (second c))) (quad-corners builder quad)))
                       return quad)))
      (is (not (null top)))
      (loop for corner in (quad-corners builder top)
            for light in (quad-corner-lights builder top)
            do (is (near-p (if (= 1f0 (third corner)) (aref levels 2) (aref levels 3)) light)
                   "Coin ~a : ~a" corner light)))))

(test chunks-split-the-part
  "Une rangée de 20 voxels : 16 dans le premier chunk, 4 dans le second, sans
face entre eux."
  (let ((part (game-kit:make-voxel-part "p" 20 1 1))
        (builder (chunk-builder)))
    (dotimes (x 20) (setf (game-kit:voxel-part-voxel part x 0 0) 1))
    (is (equal '(2 1 1) (multiple-value-list (game-kit:voxel-part-chunk-counts part))))
    (is (= (+ (* 4 16) 1) (game-kit:voxel-part-build-chunk builder part (white-palette) 0 0 0)))
    (is (= (+ (* 4 4) 1) (game-kit:voxel-part-build-chunk builder part (white-palette) 1 0 0)))))

(test edits-mark-neighbouring-chunks
  (let ((part (game-kit:make-voxel-part "p" 40 20 20)))
    (fill (game-kit:voxel-part-dirty part) 0)
    (setf (game-kit:voxel-part-voxel part 20 5 5) 3)
    (is (equal '(1) (loop for i from 0 for b across (game-kit:voxel-part-dirty part)
                          when (= b 1) collect i)))
    (fill (game-kit:voxel-part-dirty part) 0)
    ;; Au bord X d'un chunk (15 | 16) et au bord Y (15 | 16) : 4 chunks.
    (setf (game-kit:voxel-part-voxel part 15 15 2) 3)
    (is (= 4 (count 1 (game-kit:voxel-part-dirty part))))
    (fill (game-kit:voxel-part-dirty part) 0)
    (setf (game-kit:voxel-part-voxel part 15 15 2) 3)
    (is (zerop (count 1 (game-kit:voxel-part-dirty part))) "Même valeur : rien à refaire.")))

(test pose-follows-the-hierarchy
  (let* ((model (game-kit:make-voxel-model))
         (body (game-kit:make-voxel-part "corps" 4 6 2 :offset '(10 0 0)))
         (arm (game-kit:make-voxel-part "bras" 1 4 1 :pivot '(0.5 4 0.5) :offset '(4 1 0)))
         (pose (game-kit:make-voxel-pose)))
    (is (= 0 (game-kit:voxel-model-add-part model body)))
    (is (= 1 (game-kit:voxel-model-add-part model arm "corps")))
    (is (= 0 (game-kit:voxel-part-parent arm)))
    (is (eq arm (game-kit:voxel-model-part model "bras")))
    (game-kit:voxel-pose-rest! pose model)
    ;; Bras au repos : (0 0 0) du bras → (4 1 0) du corps → (14 1 0) du modèle.
    (is (points-near-p '(14f0 1f0 0f0) (point (game-kit:voxel-pose-matrix pose 1) 0f0 0f0 0f0)))
    ;; Bras levé de 90° vers l'avant (autour de X) : le pivot reste en place,
    ;; le bas du bras passe devant (+Z).
    (game-kit:quat-from-axis-angle! (game-kit:voxel-part-rotation arm) -1f0 0f0 0f0 +half-pi+)
    (game-kit:voxel-pose-rest! pose model)
    (is (points-near-p '(14.5f0 5f0 0.5f0) (point (game-kit:voxel-pose-matrix pose 1) 0.5f0 4f0 0.5f0)))
    (is (points-near-p '(14.5f0 5f0 4.5f0) (point (game-kit:voxel-pose-matrix pose 1) 0.5f0 0f0 0.5f0)))
    (signals error (game-kit:voxel-model-add-part model (game-kit:make-voxel-part "x" 1 1 1) 5))))

(test model-bounds
  (let* ((model (game-kit:make-voxel-model))
         (pose (game-kit:make-voxel-pose)))
    (game-kit:voxel-model-add-part model (game-kit:make-voxel-part "a" 4 2 3 :offset '(-2 0 -1)))
    (game-kit:voxel-pose-rest! pose model)
    (is (equal '(-2f0 0f0 -1f0 2f0 2f0 2f0)
               (multiple-value-list (game-kit:voxel-model-bounds model pose))))))

(test meshing-does-not-allocate
  (let ((part (game-kit:make-voxel-part "p" 16 16 16))
        (builder (chunk-builder))
        (palette (game-kit:default-voxel-palette))
        (pose (game-kit:make-voxel-pose))
        (model (game-kit:make-voxel-model)))
    ;; Damier : le pire cas, 12 288 faces.
    (dotimes (x 16) (dotimes (y 16) (dotimes (z 16)
      (when (evenp (+ x y z)) (setf (game-kit:voxel-part-voxel part x y z) (+ 16 x))))))
    (is (= game-kit:+voxel-chunk-max-quads+ (game-kit:voxel-part-build-chunk builder part palette 0 0 0)))
    (game-kit:voxel-model-add-part model part)
    (game-kit:voxel-pose-rest! pose model)
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 5)
        (game-kit:voxel-part-build-chunk builder part palette 0 0 0)
        (game-kit:voxel-pose-rest! pose model)
        (setf (game-kit:voxel-part-voxel part 3 3 3) (if (evenp i) 0 20)))
      (is (< (- (sb-ext:get-bytes-consed) before) 131072)))))
