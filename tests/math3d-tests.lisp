(in-package #:game-kit/tests)

(def-suite math3d :description "Maths 3D et constructeur de maillage, sans allocation.")
(in-suite math3d)

(defun near-p (a b &optional (epsilon 1f-4))
  (< (abs (- a b)) epsilon))

(defun point (m x y z)
  "M × (X Y Z 1), divisé par W."
  (multiple-value-bind (px py pz pw) (game-kit:mat4-transform-point m x y z)
    (list (/ px pw) (/ py pw) (/ pz pw))))

(defun points-near-p (a b)
  (every #'near-p a b))

(test identity-and-product
  (let ((a (game-kit:make-mat4)) (b (game-kit:make-mat4)) (out (game-kit:make-mat4)))
    (game-kit:mat4-translation! a 1f0 2f0 3f0)
    (game-kit:mat4-rotation-y! b (float (/ pi 2) 1f0))
    ;; A × B : rotation d'abord, puis translation. +Z tourne vers +X.
    (game-kit:mat4-mul! out a b)
    (is (points-near-p '(2f0 2f0 3f0) (point out 0f0 0f0 1f0)))
    (game-kit:mat4-identity! a)
    (game-kit:mat4-mul! out a b)
    (is (every #'near-p b out))))

(test look-at-puts-target-in-front
  "La cible est devant (Z négatif en vue), la droite vers +X de la vue."
  (let ((view (game-kit:make-mat4)))
    ;; Œil en (0 1 5) qui regarde l'origine : yaw 0, vers -Z.
    (game-kit:mat4-look-at! view 0f0 1f0 5f0 0f0 1f0 0f0 0f0 1f0 0f0)
    (is (points-near-p '(0f0 0f0 -5f0) (point view 0f0 1f0 0f0)))
    (is (points-near-p '(1f0 0f0 -5f0) (point view 1f0 1f0 0f0)))
    (is (points-near-p '(0f0 1f0 -5f0) (point view 0f0 2f0 0f0)))))

(test perspective-maps-near-and-far
  (let ((projection (game-kit:make-mat4)))
    (game-kit:mat4-perspective! projection 1.2f0 1.5f0 0.1f0 50f0)
    (is (near-p -1f0 (third (point projection 0f0 0f0 -0.1f0))))
    (is (near-p 1f0 (third (point projection 0f0 0f0 -50f0)) 1f-3))))

(test yaw-turns-right
  (multiple-value-bind (x y z) (game-kit:yaw-pitch-forward 0f0 0f0)
    (is (points-near-p '(0f0 0f0 -1f0) (list x y z))))
  (multiple-value-bind (x y z) (game-kit:yaw-pitch-forward (float (/ pi 2) 1f0) 0f0)
    (is (points-near-p '(1f0 0f0 0f0) (list x y z))))
  (multiple-value-bind (x y z) (game-kit:yaw-pitch-forward 0f0 (float (/ pi 2) 1f0))
    (is (points-near-p '(0f0 1f0 0f0) (list x y z)))))

(defun quad-normal (builder quad)
  "Normale du quad numéro QUAD, d'après ses coins 0, 1 et 3 (sens trigonométrique)."
  (let ((v (game-kit::builder-vertices builder))
        (base (* quad 4 8)))
    (flet ((corner (k) (loop for i below 3 collect (aref v (+ base (* k 8) i)))))
      (destructuring-bind ((ax ay az) (bx by bz) (dx dy dz)) (list (corner 0) (corner 1) (corner 3))
        (multiple-value-list
         (multiple-value-call #'game-kit:vec3-normalize
           (game-kit:vec3-cross (- bx ax) (- by ay) (- bz az) (- dx ax) (- dy ay) (- dz az))))))))

(test faces-wind-towards-their-normal
  (let ((builder (game-kit:make-mesh-builder 6))
        (normals '((1f0 0f0 0f0) (-1f0 0f0 0f0) (0f0 1f0 0f0)
                   (0f0 -1f0 0f0) (0f0 0f0 1f0) (0f0 0f0 -1f0))))
    (loop for (nx ny nz) in normals
          do (game-kit:builder-face builder 0f0 0f0 0f0 nx ny nz 1f0 1f0
                                    0f0 0f0 1f0 1f0 1f0 1f0 1f0))
    (is (= 24 (game-kit:builder-vertex-count builder)))
    (is (= 36 (game-kit:builder-index-count builder)))
    (loop for normal in normals
          for quad from 0
          do (is (points-near-p normal (quad-normal builder quad))
                 "Face ~a : normale ~a" normal (quad-normal builder quad)))))

(test subdivided-face-covers-the-same-square
  "Une face découpée en 2 × 2 donne 4 quads qui couvrent le carré et l'atlas
d'origine, chacun tourné vers la normale."
  (let ((builder (game-kit:make-mesh-builder 4)))
    (game-kit:builder-face builder 0f0 0f0 0f0 1f0 0f0 0f0 1f0 1f0
                           0f0 0f0 1f0 1f0 1f0 1f0 1f0 2)
    (let* ((v (game-kit::builder-vertices builder))
           (xs (loop for k below 16 collect (aref v (+ (* k 8) 2))))
           (ys (loop for k below 16 collect (aref v (+ (* k 8) 1))))
           (us (loop for k below 16 collect (aref v (+ (* k 8) 3))))
           (vs (loop for k below 16 collect (aref v (+ (* k 8) 4)))))
      (is (= 16 (game-kit:builder-vertex-count builder)))
      (is (equal '(-1f0 1f0) (list (reduce #'min xs) (reduce #'max xs))))
      (is (equal '(-1f0 1f0) (list (reduce #'min ys) (reduce #'max ys))))
      (is (equal '(0f0 1f0) (list (reduce #'min us) (reduce #'max us))))
      (is (equal '(0f0 1f0) (list (reduce #'min vs) (reduce #'max vs))))
      ;; Le haut de la face (Y max) prend le haut de la texture (V min).
      (loop for k below 16
            when (= 1f0 (nth k ys)) do (is (= 0f0 (nth k vs)))
            when (= -1f0 (nth k ys)) do (is (= 1f0 (nth k vs))))
      (dotimes (quad 4)
        (is (points-near-p '(1f0 0f0 0f0) (quad-normal builder quad))))))
  (let ((builder (game-kit:make-mesh-builder 4)))
    (game-kit:builder-face builder 0f0 0f0 0f0 0f0 1f0 0f0 1f0 1f0
                           0f0 0f0 1f0 1f0 0.2f0 0.4f0 0.6f0 2)
    (let ((v (game-kit::builder-vertices builder)))
      (is (every (lambda (k) (equal '(0.2f0 0.4f0 0.6f0)
                                    (loop for c from 5 below 8 collect (aref v (+ (* k 8) c)))))
                 (loop for k below 16 collect k))
          "La couleur passe telle quelle à chaque sommet."))))

(test builder-is-bounded
  (let ((builder (game-kit:make-mesh-builder 1)))
    (game-kit:builder-face builder 0f0 0f0 0f0 0f0 1f0 0f0 1f0 1f0 0f0 0f0 1f0 1f0 1f0 1f0 1f0)
    (signals error
      (game-kit:builder-face builder 0f0 0f0 0f0 0f0 1f0 0f0 1f0 1f0 0f0 0f0 1f0 1f0 1f0 1f0 1f0))))

(test no-allocation
  (let ((a (game-kit:make-mat4)) (b (game-kit:make-mat4)) (out (game-kit:make-mat4))
        (builder (game-kit:make-mesh-builder 1000))
        (sum 0f0))
    (declare (type single-float sum))
    (flet ((work (i)
             (let ((angle (* 0.001f0 i)))
               (game-kit:mat4-perspective! a 1.2f0 1.7f0 0.05f0 100f0)
               (game-kit:mat4-look-at! b 0f0 1f0 angle 1f0 1f0 0f0 0f0 1f0 0f0)
               (game-kit:mat4-mul! out a b)
               (game-kit:mat4-rotation-y! b angle)
               (multiple-value-bind (x y z w) (game-kit:mat4-transform-point out 1f0 2f0 3f0)
                 (setf sum (+ sum x y z w)))
               (multiple-value-bind (x y z) (game-kit:yaw-pitch-forward angle 0.2f0)
                 (setf sum (+ sum x y z)))
               (when (= (game-kit:builder-vertex-count builder) 4000)
                 (game-kit:builder-reset builder))
               (game-kit:builder-face builder angle 0f0 1f0 0f0 0f0 1f0 1f0 1f0
                                      0f0 0f0 1f0 1f0 1f0 1f0 1f0))))
      (work 0)
      (let ((before (sb-ext:get-bytes-consed)))
        (dotimes (i 200000) (work i))
        ;; get-bytes-consed avance par zones de 64 ko.
        (is (< (- (sb-ext:get-bytes-consed) before) 131072))))
    (is (not (zerop sum)))))
