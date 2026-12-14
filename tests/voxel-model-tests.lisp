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

(test pose-of-a-finer-part
  ;; Un bras de finesse 2 (2 × 8 × 2 voxels = 1 × 4 × 1 blocs) et une main de
  ;; finesse 1, enfant du bras : pivot, décalages et enfants comptent en blocs.
  (let* ((model (game-kit:make-voxel-model))
         (body (game-kit:make-voxel-part "corps" 4 6 2 :offset '(10 0 0)))
         (arm (game-kit:make-voxel-part "bras" 2 8 2 :resolution 2 :pivot '(0.5 4 0.5) :offset '(4 1 0)))
         (hand (game-kit:make-voxel-part "main" 1 1 1 :offset '(0 -1 0)))
         (pose (game-kit:make-voxel-pose)))
    (game-kit:voxel-model-add-part model body)
    (game-kit:voxel-model-add-part model arm "corps")
    (game-kit:voxel-model-add-part model hand "bras")
    (game-kit:voxel-pose-rest! pose model)
    (is (points-near-p '(15f0 5f0 1f0) (point (game-kit:voxel-pose-matrix pose 1) 2f0 8f0 2f0))
        "Le coin du bras : 2 × 8 × 2 voxels fins, 1 × 4 × 1 blocs.")
    (is (points-near-p '(15f0 1f0 0f0) (point (game-kit:voxel-pose-frame pose 1) 1f0 0f0 0f0))
        "Le repère du bras est en blocs.")
    (is (points-near-p '(14f0 0f0 0f0) (point (game-kit:voxel-pose-matrix pose 2) 0f0 0f0 0f0))
        "La main se place en blocs dans le bras, pas en voxels fins.")
    ;; Bras levé de 90° : le pivot (en blocs) reste en place.
    (game-kit:quat-from-axis-angle! (game-kit:voxel-part-rotation arm) -1f0 0f0 0f0 +half-pi+)
    (game-kit:voxel-pose-rest! pose model)
    (is (points-near-p '(14.5f0 5f0 0.5f0) (point (game-kit:voxel-pose-matrix pose 1) 1f0 8f0 1f0)))
    (is (points-near-p '(14.5f0 5f0 4.5f0) (point (game-kit:voxel-pose-matrix pose 1) 1f0 0f0 1f0)))
    (is (equal '(10f0 0f0 0f0 15f0 6f0 5.5f0)
               (mapcar (lambda (v) (/ (fround v 0.001) 1000)) (multiple-value-list (game-kit:voxel-model-bounds model pose)))))
    (signals error (game-kit:make-voxel-part "x" 1 1 1 :resolution 3))))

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

;;; Animation

(defun arm-model ()
  (let ((model (game-kit:make-voxel-model)))
    (game-kit:voxel-model-add-part model (game-kit:make-voxel-part "corps" 4 6 2 :offset '(10 0 0)))
    (game-kit:voxel-model-add-part model (game-kit:make-voxel-part "bras" 1 4 1 :pivot '(0.5 4 0.5)
                                                                                 :offset '(4 1 0))
                                   "corps")
    model))

(defun wave-clip (&key loop)
  ;; Le bras se lève de 90° vers l'avant à 0.5 s et monte d'une case, puis redescend.
  (game-kit:make-voxel-clip
   "salut" 1 :loop loop
   :tracks (list (game-kit:make-voxel-track
                  "bras" (list (game-kit:make-voxel-key 1)
                               (game-kit:make-voxel-key 0.5 :offset '(0 2 0)
                                                            :rotation (list (- (sin (/ pi 4))) 0 0 (cos (/ pi 4))))
                               (game-kit:make-voxel-key 0))))))

(test tracks-sort-keys-and-interpolate
  (let* ((clip (wave-clip))
         (track (game-kit:voxel-clip-track clip "bras"))
         (q (game-kit:make-quat)))
    (is (equal '(0f0 0.5f0 1f0) (map 'list #'game-kit:voxel-key-time (game-kit:voxel-track-keys track))))
    (is (null (game-kit:voxel-clip-track clip "corps")))
    (is (points-near-p '(0f0 1f0 0f0)
                       (multiple-value-list (game-kit:voxel-track-sample track 0.25f0 q)))
        "Déplacement interpolé.")
    ;; À mi-chemin : 45° autour de -X.
    (is (points-near-p (list (- (sin (/ +half-pi+ 4))) 0f0 0f0) (subseq (coerce q 'list) 0 3)))
    (game-kit:voxel-track-sample track 2f0 q)
    (is (points-near-p '(0f0 0f0 0f0) (subseq (coerce q 'list) 0 3)) "Après la fin : la dernière clé.")
    (is (= 1f0 (game-kit:voxel-clip-time clip 3.5)) "Sans boucle : borné.")
    (is (= 0.5f0 (game-kit:voxel-clip-time (wave-clip :loop t) 3.5)) "En boucle : modulo.")
    (is (= 0f0 (game-kit:voxel-clip-time (wave-clip :loop t) 1)))))

(test interpolation-modes
  (flet ((track (mode)
           (game-kit:make-voxel-track "bras" (list (game-kit:make-voxel-key 0 :interpolation mode)
                                                   (game-kit:make-voxel-key 1 :offset '(4 0 0)))))
         (x-at (track time)
           (values (game-kit:voxel-track-sample track time (game-kit:make-quat)))))
    (is (= 1f0 (x-at (track :linear) 0.25f0)))
    (is (= 0f0 (x-at (track :step) 0.99f0)) "Palier : la valeur de la clé jusqu'à la suivante.")
    (is (= 4f0 (x-at (track :step) 1f0)))
    (is (< (abs (- 0.625f0 (x-at (track :smooth) 0.25f0))) 1e-5) "Doux : 4 × smoothstep(0.25).")
    (is (= 2f0 (x-at (track :smooth) 0.5f0)))
    (signals error (game-kit:make-voxel-key 0 :interpolation :cubic))))

(test evaluated-pose-moves-animated-parts
  (let* ((model (arm-model))
         (pose (game-kit:make-voxel-pose))
         (clip (wave-clip)))
    (game-kit:voxel-pose-evaluate! pose model clip 0.5)
    ;; Le pivot monte de 2, le bas du bras passe devant.
    (is (points-near-p '(14.5f0 7f0 0.5f0) (point (game-kit:voxel-pose-matrix pose 1) 0.5f0 4f0 0.5f0)))
    (is (points-near-p '(14.5f0 7f0 4.5f0) (point (game-kit:voxel-pose-matrix pose 1) 0.5f0 0f0 0.5f0)))
    (is (points-near-p '(10f0 0f0 0f0) (point (game-kit:voxel-pose-matrix pose 0) 0f0 0f0 0f0))
        "Le corps, sans piste, reste au repos.")
    (game-kit:voxel-pose-evaluate! pose model nil 0.5)
    (is (points-near-p '(14f0 1f0 0f0) (point (game-kit:voxel-pose-matrix pose 1) 0f0 0f0 0f0)) "NIL : repos.")
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 1000)
        (game-kit:voxel-pose-evaluate! pose model clip (* i 0.001f0)))
      (is (< (- (sb-ext:get-bytes-consed) before) 65536) "Sans allocation."))
    (signals error (game-kit:make-voxel-clip "x" 0))
    (game-kit:voxel-model-add-clip model clip)
    (is (eq clip (game-kit:voxel-model-clip model "salut")))
    (is (eq clip (game-kit:voxel-model-clip model 0)))
    (signals error (game-kit:voxel-model-add-clip model (game-kit:copy-voxel-clip clip)))
    (is (string= "x" (game-kit:voxel-clip-name (game-kit:copy-voxel-clip clip :name "x"))))))

;;; Rayon

(test raycast-finds-the-first-voxel
  (let ((part (game-kit:make-voxel-part "p" 8 8 8)))
    (setf (game-kit:voxel-part-voxel part 3 2 5) 4
          (game-kit:voxel-part-voxel part 6 2 5) 4)
    ;; Depuis -X, le long de la rangée Y = 2.5, Z = 5.5 : (3 2 5), entrée par -X.
    (is (equal '(t 13f0 3 2 5 -1 0 0)
               (multiple-value-list
                (game-kit:voxel-part-raycast part -10f0 2.5f0 5.5f0 1f0 0f0 0f0 100f0))))
    ;; Depuis le haut : manque la rangée, rien.
    (is (null (game-kit:voxel-part-raycast part 0.5f0 20f0 0.5f0 0f0 -1f0 0f0 100f0)))
    ;; Droit vers le bas sur (6 2 5) : entrée par le dessus, normale +Y.
    (multiple-value-bind (hit distance x y z nx ny nz)
        (game-kit:voxel-part-raycast part 6.5f0 20f0 5.5f0 0f0 -1f0 0f0 100f0)
      (is (eq t hit)) (is (near-p 17f0 distance))
      (is (equal '(6 2 5 0 1 0) (list x y z nx ny nz))))
    ;; Trop court.
    (is (null (game-kit:voxel-part-raycast part -10f0 2.5f0 5.5f0 1f0 0f0 0f0 12f0)))
    ;; En diagonale, de l'intérieur de la boîte.
    (multiple-value-bind (dx dy dz) (game-kit:vec3-normalize 1f0 0f0 1f0)
      (multiple-value-bind (hit distance x y z) (game-kit:voxel-part-raycast part 0.5f0 2.5f0 2.5f0 dx dy dz 100f0)
        (declare (ignore distance))
        (is (eq t hit))
        (is (equal '(3 2 5) (list x y z)))))))

(test raycast-does-not-allocate
  (let ((part (game-kit:make-voxel-part "p" 64 64 64)) (sum 0))
    (setf (game-kit:voxel-part-voxel part 60 60 60) 1)
    (multiple-value-bind (dx dy dz) (game-kit:vec3-normalize 1f0 1f0 1f0)
      (game-kit:voxel-part-raycast part -1f0 -1f0 -1f0 dx dy dz 500f0)
      (let ((before (sb-ext:get-bytes-consed)))
        (dotimes (i 20000)
          (multiple-value-bind (hit distance x) (game-kit:voxel-part-raycast part -1f0 -1f0 -1f0 dx dy dz 500f0)
            (declare (ignore distance))
            (when hit (incf sum x))))
        (is (< (- (sb-ext:get-bytes-consed) before) 131072))))
    (is (= (* 20000 60) sum))))

;;; Format .vxl

(defun sample-model ()
  (let* ((model (game-kit:make-voxel-model))
         (body (game-kit:make-voxel-part "corps" 5 3 2 :pivot '(2.5 0 1) :offset '(-2.5 0 -1)))
         (head (game-kit:make-voxel-part "tête" 2 2 2 :offset '(1.5 3 0))))
    (setf (aref (game-kit:voxel-model-palette model) 200) #xff123456)
    (dotimes (x 5) (setf (game-kit:voxel-part-voxel body x 0 0) (if (< x 3) 200 7)))
    (setf (game-kit:voxel-part-voxel body 4 2 1) 255
          (game-kit:voxel-part-voxel head 1 1 1) 1)
    (game-kit:quat-from-axis-angle! (game-kit:voxel-part-rotation head) 0f0 1f0 0f0 0.5f0)
    (setf (game-kit:voxel-part-visible-p head) nil
          (game-kit:voxel-part-resolution head) 2)
    (game-kit:voxel-model-add-part model body)
    (game-kit:voxel-model-add-part model head "corps")
    (game-kit:voxel-model-add-clip
     model (game-kit:make-voxel-clip
            "hoche" 1 :loop t
            :tracks (list (game-kit:make-voxel-track
                           "tête" (list (game-kit:make-voxel-key 0)
                                        (game-kit:make-voxel-key 0.5 :offset '(0 1 0)
                                                                     :rotation '(0.5 0 0 0.8660254)
                                                                     :interpolation :step)
                                        (game-kit:make-voxel-key 1))))))
    model))

(defun model-text (model)
  (with-output-to-string (s) (game-kit:write-voxel-model model s)))

(defun read-model-text (text)
  (with-input-from-string (s text) (game-kit:read-voxel-model s)))

(test vxl-round-trip
  (let* ((model (sample-model))
         (text (model-text model))
         (copy (read-model-text text)))
    (is (search "(0 0 (0 3 200) (3 2 7))" text) "Suites par rangée.")
    (is (equalp (game-kit:voxel-model-palette model) (game-kit:voxel-model-palette copy)))
    (is (= 2 (game-kit:voxel-model-part-count copy)))
    (loop for a across (game-kit:voxel-model-parts model)
          for b across (game-kit:voxel-model-parts copy)
          do (is (string= (game-kit:voxel-part-name a) (game-kit:voxel-part-name b)))
             (is (= (game-kit:voxel-part-parent a) (game-kit:voxel-part-parent b)))
             (is (equalp (game-kit:voxel-part-voxels a) (game-kit:voxel-part-voxels b)))
             (is (points-near-p (coerce (game-kit:voxel-part-rotation a) 'list)
                                (coerce (game-kit:voxel-part-rotation b) 'list)))
             (is (eq (game-kit:voxel-part-visible-p a) (game-kit:voxel-part-visible-p b)))
             (is (= (game-kit:voxel-part-pivot-x a) (game-kit:voxel-part-pivot-x b)))
             (is (= (game-kit:voxel-part-offset-y a) (game-kit:voxel-part-offset-y b)))
             (is (= (game-kit:voxel-part-resolution a) (game-kit:voxel-part-resolution b))))
    (is (search ":resolution 2" text))
    (is (= 1 (count-if (lambda (i) (search ":resolution" text :start2 i))
                       (list 0 (1+ (search ":resolution" text)))))
        "La finesse 1 n'est pas écrite.")
    ;; Un fichier version 1 (sans finesse) se lit, toute pièce à 1.
    (let ((old (read-model-text (substitute-string (substitute-string text "(:voxelite 2" "(:voxelite 1")
                                                   " :resolution 2" ""))))
      (is (every (lambda (p) (= 1 (game-kit:voxel-part-resolution p))) (game-kit:voxel-model-parts old))))
    (let ((clip (game-kit:voxel-model-clip copy "hoche")))
      (is (game-kit:voxel-clip-loop-p clip))
      (is (= 1 (game-kit:voxel-clip-duration clip)))
      (is (= 3 (length (game-kit:voxel-track-keys (game-kit:voxel-clip-track clip "tête")))))
      (is (eq :step (game-kit:voxel-key-interpolation
                     (aref (game-kit:voxel-track-keys (game-kit:voxel-clip-track clip "tête")) 1)))))
    (is (string= text (model-text copy)) "Relu puis réécrit : le même texte.")))

(test vxl-rejects-bad-files
  (let ((good (model-text (sample-model))))
    (flet ((rejected-p (text)
             (handler-case (progn (read-model-text text) nil)
               (error () t))))
      (is (not (rejected-p good)))
      (is (rejected-p "(:autre 1)"))
      (is (rejected-p (substitute-string good ":voxelite 2" ":voxelite 9")))
      (is (rejected-p (substitute-string good "(0 3 200)" "(0 9 200)")) "Suite hors de la pièce.")
      (is (rejected-p (substitute-string good ":parent \"corps\"" ":parent \"bras\"")))
      (is (rejected-p (substitute-string good ":size (5 3 2)" ":size (500 3 2)")))
      (is (rejected-p (substitute-string good "#xFF123456" "#.(error \"x\")")) "Pas d'évaluation.")
      (is (rejected-p (substitute-string good ":visible nil" ":visible #S(foo)")))
      (is (rejected-p (substitute-string good "(\"tête\"" "(\"pied\"")) "Piste d'une pièce inconnue.")
      (is (rejected-p (substitute-string good ":duration 1.0" ":duration 0")))
      (is (rejected-p (substitute-string good ":pos (0.0 1.0 0.0)" ":pos (0.0 1.0)")))
      (is (rejected-p (substitute-string good ":interp :step" ":interp :cubic")))
      (is (rejected-p (substitute-string good ":resolution 2" ":resolution 3")))
      (is (rejected-p (substitute-string good "(:voxelite 2" "(:voxelite 3"))))))

(defun substitute-string (text old new)
  (let ((start (search old text)))
    (assert start () "~s absent." old)
    (concatenate 'string (subseq text 0 start) new (subseq text (+ start (length old))))))
