(in-package #:game-kit)

;;; Maths 3D sans allocation.
;;;
;;; Une matrice est un (SIMPLE-ARRAY SINGLE-FLOAT (16)) rangé par colonnes, comme
;;; OpenGL l'attend : l'élément (ligne R, colonne C) est à l'indice 4C + R. Chaque
;;; fonction écrit son résultat dans un argument de sortie (suffixe !) et le
;;; renvoie : rien n'est alloué. Les vecteurs passent en arguments séparés et
;;; reviennent en valeurs multiples.
;;;
;;; Repère : main droite, Y vers le haut. Le lacet (yaw) 0 regarde vers -Z et
;;; croît vers la droite (vers +X) ; le tangage (pitch) positif regarde en haut.

;;; Vecteurs en valeurs multiples

(declaim (inline vec3-dot vec3-cross vec3-length vec3-normalize yaw-pitch-forward))

(defun vec3-dot (ax ay az bx by bz)
  (declare (type single-float ax ay az bx by bz))
  (+ (* ax bx) (* ay by) (* az bz)))

(defun vec3-cross (ax ay az bx by bz)
  (declare (type single-float ax ay az bx by bz))
  (values (- (* ay bz) (* az by))
          (- (* az bx) (* ax bz))
          (- (* ax by) (* ay bx))))

(defun vec3-length (x y z)
  (declare (type single-float x y z))
  (sqrt (the (single-float 0f0) (+ (* x x) (* y y) (* z z)))))

(defun vec3-normalize (x y z)
  "X Y Z ramené à la longueur 1 ; le vecteur nul reste nul."
  (declare (type single-float x y z))
  (let ((length (vec3-length x y z)))
    (if (> length 1f-12)
        (let ((k (/ 1f0 length))) (values (* x k) (* y k) (* z k)))
        (values 0f0 0f0 0f0))))

(defun yaw-pitch-forward (yaw pitch)
  "Direction du regard pour YAW et PITCH (radians), de longueur 1."
  (declare (type single-float yaw pitch))
  (let ((cp (cos pitch)))
    (values (* cp (sin yaw)) (sin pitch) (- (* cp (cos yaw))))))

;;; Matrices

(deftype mat4 () '(simple-array single-float (16)))

(declaim (inline make-mat4))
(defun make-mat4 ()
  "Nouvelle matrice nulle. À allouer au chargement, pas dans une boucle."
  (make-array 16 :element-type 'single-float :initial-element 0f0))

(defmacro m@ (m row column)
  `(aref ,m ,(+ (* 4 column) row)))

(declaim (ftype (function (mat4) mat4) mat4-identity!)
         (ftype (function (mat4 mat4 mat4) mat4) mat4-mul!)
         (ftype (function (mat4 single-float single-float single-float single-float) mat4)
                mat4-perspective!)
         (ftype (function (mat4 single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float) mat4)
                mat4-look-at!)
         (ftype (function (mat4 single-float single-float single-float) mat4)
                mat4-translation!)
         (ftype (function (mat4 single-float) mat4) mat4-rotation-y!))

(defun mat4-identity! (m)
  (declare (optimize speed (safety 0)) (type mat4 m))
  (fill m 0f0)
  (setf (m@ m 0 0) 1f0 (m@ m 1 1) 1f0 (m@ m 2 2) 1f0 (m@ m 3 3) 1f0)
  m)

(defun mat4-mul! (out a b)
  "OUT = A × B (B s'applique d'abord). OUT doit être distinct de A et de B."
  (declare (optimize speed (safety 0)) (type mat4 out a b))
  (dotimes (c 4)
    (dotimes (r 4)
      (setf (aref out (+ (* 4 c) r))
            (+ (* (aref a r) (aref b (* 4 c)))
               (* (aref a (+ 4 r)) (aref b (+ (* 4 c) 1)))
               (* (aref a (+ 8 r)) (aref b (+ (* 4 c) 2)))
               (* (aref a (+ 12 r)) (aref b (+ (* 4 c) 3)))))))
  out)

(defun mat4-perspective! (m fovy aspect near far)
  "Projection en perspective d'OpenGL (profondeur de -1 à 1). FOVY en radians."
  (declare (optimize speed (safety 0)) (type mat4 m)
           (type single-float fovy aspect near far))
  (let ((f (/ 1f0 (tan (* 0.5f0 fovy))))
        (depth (- near far)))
    (fill m 0f0)
    (setf (m@ m 0 0) (/ f aspect)
          (m@ m 1 1) f
          (m@ m 2 2) (/ (+ far near) depth)
          (m@ m 3 2) -1f0
          (m@ m 2 3) (/ (* 2f0 far near) depth)))
  m)

(defun mat4-look-at! (m eye-x eye-y eye-z target-x target-y target-z up-x up-y up-z)
  "Matrice de vue : œil en EYE, qui regarde TARGET, UP vers le haut."
  (declare (optimize speed (safety 0)) (type mat4 m)
           (type single-float eye-x eye-y eye-z target-x target-y target-z up-x up-y up-z))
  (multiple-value-bind (fx fy fz)
      (vec3-normalize (- target-x eye-x) (- target-y eye-y) (- target-z eye-z))
    (multiple-value-bind (sx sy sz)
        (multiple-value-call #'vec3-normalize (vec3-cross fx fy fz up-x up-y up-z))
      (multiple-value-bind (ux uy uz) (vec3-cross sx sy sz fx fy fz)
        (setf (m@ m 0 0) sx (m@ m 0 1) sy (m@ m 0 2) sz
              (m@ m 0 3) (- (vec3-dot sx sy sz eye-x eye-y eye-z))
              (m@ m 1 0) ux (m@ m 1 1) uy (m@ m 1 2) uz
              (m@ m 1 3) (- (vec3-dot ux uy uz eye-x eye-y eye-z))
              (m@ m 2 0) (- fx) (m@ m 2 1) (- fy) (m@ m 2 2) (- fz)
              (m@ m 2 3) (vec3-dot fx fy fz eye-x eye-y eye-z)
              (m@ m 3 0) 0f0 (m@ m 3 1) 0f0 (m@ m 3 2) 0f0 (m@ m 3 3) 1f0))))
  m)

(defun mat4-translation! (m x y z)
  (declare (optimize speed (safety 0)) (type mat4 m) (type single-float x y z))
  (mat4-identity! m)
  (setf (m@ m 0 3) x (m@ m 1 3) y (m@ m 2 3) z)
  m)

(defun mat4-rotation-y! (m angle)
  "Rotation de ANGLE radians autour de Y (de +Z vers +X)."
  (declare (optimize speed (safety 0)) (type mat4 m) (type single-float angle))
  (let ((c (cos angle)) (s (sin angle)))
    (mat4-identity! m)
    (setf (m@ m 0 0) c (m@ m 0 2) s
          (m@ m 2 0) (- s) (m@ m 2 2) c))
  m)

(declaim (inline mat4-transform-point))
(defun mat4-transform-point (m x y z)
  "M × (X Y Z 1) : coordonnées homogènes X Y Z W en valeurs multiples."
  (declare (optimize speed (safety 0)) (type mat4 m) (type single-float x y z))
  (values (+ (* (m@ m 0 0) x) (* (m@ m 0 1) y) (* (m@ m 0 2) z) (m@ m 0 3))
          (+ (* (m@ m 1 0) x) (* (m@ m 1 1) y) (* (m@ m 1 2) z) (m@ m 1 3))
          (+ (* (m@ m 2 0) x) (* (m@ m 2 1) y) (* (m@ m 2 2) z) (m@ m 2 3))
          (+ (* (m@ m 3 0) x) (* (m@ m 3 1) y) (* (m@ m 3 2) z) (m@ m 3 3))))

(declaim (ftype (function (mat4 single-float) mat4) mat4-rotation-x! mat4-rotation-z!))

(defun mat4-rotation-x! (m angle)
  "Rotation de ANGLE radians autour de X (de +Y vers +Z)."
  (declare (optimize speed (safety 0)) (type mat4 m) (type single-float angle))
  (let ((c (cos angle)) (s (sin angle)))
    (mat4-identity! m)
    (setf (m@ m 1 1) c (m@ m 1 2) (- s)
          (m@ m 2 1) s (m@ m 2 2) c))
  m)

(defun mat4-rotation-z! (m angle)
  "Rotation de ANGLE radians autour de Z (de +X vers +Y)."
  (declare (optimize speed (safety 0)) (type mat4 m) (type single-float angle))
  (let ((c (cos angle)) (s (sin angle)))
    (mat4-identity! m)
    (setf (m@ m 0 0) c (m@ m 0 1) (- s)
          (m@ m 1 0) s (m@ m 1 1) c))
  m)

;;; Quaternions
;;;
;;; Un quaternion est un (SIMPLE-ARRAY SINGLE-FLOAT (4)) : X Y Z (partie
;;; vectorielle) puis W. Une rotation est un quaternion de longueur 1. Mêmes
;;; règles que les matrices : résultat écrit dans le premier argument et renvoyé.

(deftype quat () '(simple-array single-float (4)))

(declaim (inline make-quat))
(defun make-quat ()
  "Nouveau quaternion identité. À allouer au chargement, pas dans une boucle."
  (let ((q (make-array 4 :element-type 'single-float :initial-element 0f0)))
    (setf (aref q 3) 1f0)
    q))

(declaim (ftype (function (quat) quat) quat-identity! quat-normalize!)
         (ftype (function (quat single-float single-float single-float single-float) quat)
                quat-set! quat-from-axis-angle!)
         (ftype (function (quat quat quat) quat) quat-mul!)
         (ftype (function (quat quat quat single-float) quat) quat-slerp!)
         (ftype (function (mat4 quat single-float single-float single-float
                           single-float single-float single-float)
                          mat4)
                mat4-from-quat-pivot!))

(defun quat-set! (q x y z w)
  (declare (optimize speed (safety 0)) (type quat q) (type single-float x y z w))
  (setf (aref q 0) x (aref q 1) y (aref q 2) z (aref q 3) w)
  q)

(defun quat-identity! (q)
  (quat-set! q 0f0 0f0 0f0 1f0))

(defun quat-normalize! (q)
  "Q ramené à la longueur 1 ; un quaternion nul devient l'identité."
  (declare (optimize speed (safety 0)) (type quat q))
  (let ((length (sqrt (the (single-float 0f0)
                           (+ (* (aref q 0) (aref q 0)) (* (aref q 1) (aref q 1))
                              (* (aref q 2) (aref q 2)) (* (aref q 3) (aref q 3)))))))
    (if (> length 1f-12)
        (let ((k (/ 1f0 length)))
          (dotimes (i 4 q) (setf (aref q i) (* k (aref q i)))))
        (quat-identity! q))))

(defun quat-from-axis-angle! (q ax ay az angle)
  "Rotation de ANGLE radians autour de l'axe (AX AY AZ), normalisé ici. Sens
trigonométrique vu depuis la pointe de l'axe, comme MAT4-ROTATION-X!."
  (declare (optimize speed (safety 0)) (type quat q) (type single-float ax ay az angle))
  (multiple-value-bind (x y z) (vec3-normalize ax ay az)
    (let ((s (sin (* 0.5f0 angle))))
      (quat-set! q (* s x) (* s y) (* s z) (cos (* 0.5f0 angle))))))

(defun quat-mul! (out a b)
  "OUT = A × B : B s'applique d'abord, puis A. OUT peut être A ou B."
  (declare (optimize speed (safety 0)) (type quat out a b))
  (let ((ax (aref a 0)) (ay (aref a 1)) (az (aref a 2)) (aw (aref a 3))
        (bx (aref b 0)) (by (aref b 1)) (bz (aref b 2)) (bw (aref b 3)))
    (quat-set! out
               (+ (* aw bx) (* ax bw) (* ay bz) (- (* az by)))
               (+ (* aw by) (- (* ax bz)) (* ay bw) (* az bx))
               (+ (* aw bz) (* ax by) (- (* ay bx)) (* az bw))
               (- (* aw bw) (* ax bx) (* ay by) (* az bz)))))

(defun quat-slerp! (out a b amount)
  "OUT = interpolation sphérique de A (AMOUNT 0) à B (AMOUNT 1), par le plus
court chemin. OUT peut être A ou B."
  (declare (optimize speed (safety 0)) (type quat out a b) (type single-float amount))
  (let* ((ax (aref a 0)) (ay (aref a 1)) (az (aref a 2)) (aw (aref a 3))
         (bx (aref b 0)) (by (aref b 1)) (bz (aref b 2)) (bw (aref b 3))
         (dot (+ (* ax bx) (* ay by) (* az bz) (* aw bw))))
    (declare (type single-float dot))
    ;; Q et -Q sont la même rotation : prendre celui qui est du même côté que A.
    (when (< dot 0f0)
      (setf bx (- bx) by (- by) bz (- bz) bw (- bw) dot (- dot)))
    (multiple-value-bind (ka kb)
        (if (> dot 0.9995f0)
            ;; Presque égaux : interpolation linéaire, renormalisée plus bas.
            (values (- 1f0 amount) amount)
            (let* ((theta (acos (min 1f0 dot)))
                   (s (/ 1f0 (sin theta))))
              (values (* s (sin (* (- 1f0 amount) theta)))
                      (* s (sin (* amount theta))))))
      (declare (type single-float ka kb))
      (quat-set! out (+ (* ka ax) (* kb bx)) (+ (* ka ay) (* kb by))
                 (+ (* ka az) (* kb bz)) (+ (* ka aw) (* kb bw)))
      (quat-normalize! out))))

(declaim (inline quat-rotate))
(defun quat-rotate (q x y z)
  "Le point (X Y Z) tourné par Q (de longueur 1), en valeurs multiples."
  (declare (optimize speed (safety 0)) (type quat q) (type single-float x y z))
  (let ((qx (aref q 0)) (qy (aref q 1)) (qz (aref q 2)) (qw (aref q 3)))
    ;; v + 2w (q × v) + 2 q × (q × v)
    (multiple-value-bind (tx ty tz) (vec3-cross qx qy qz x y z)
      (let ((tx (* 2f0 tx)) (ty (* 2f0 ty)) (tz (* 2f0 tz)))
        (multiple-value-bind (cx cy cz) (vec3-cross qx qy qz tx ty tz)
          (values (+ x (* qw tx) cx) (+ y (* qw ty) cy) (+ z (* qw tz) cz)))))))

(defun mat4-from-quat-pivot! (m q px py pz tx ty tz)
  "M = translation (TX TY TZ) × rotation Q autour du pivot (PX PY PZ) : le
point P reste en place sous la rotation, puis tout est décalé de T. Avec un
pivot nul, M = translation × rotation."
  (declare (optimize speed (safety 0)) (type mat4 m) (type quat q)
           (type single-float px py pz tx ty tz))
  (let* ((x (aref q 0)) (y (aref q 1)) (z (aref q 2)) (w (aref q 3))
         (xx (* x x)) (yy (* y y)) (zz (* z z))
         (xy (* x y)) (xz (* x z)) (yz (* y z))
         (wx (* w x)) (wy (* w y)) (wz (* w z)))
    (setf (m@ m 0 0) (- 1f0 (* 2f0 (+ yy zz)))
          (m@ m 0 1) (* 2f0 (- xy wz))
          (m@ m 0 2) (* 2f0 (+ xz wy))
          (m@ m 1 0) (* 2f0 (+ xy wz))
          (m@ m 1 1) (- 1f0 (* 2f0 (+ xx zz)))
          (m@ m 1 2) (* 2f0 (- yz wx))
          (m@ m 2 0) (* 2f0 (- xz wy))
          (m@ m 2 1) (* 2f0 (+ yz wx))
          (m@ m 2 2) (- 1f0 (* 2f0 (+ xx yy)))
          (m@ m 3 0) 0f0 (m@ m 3 1) 0f0 (m@ m 3 2) 0f0 (m@ m 3 3) 1f0)
    ;; Colonne de translation : T + P - R P.
    (setf (m@ m 0 3) (- (+ tx px) (+ (* (m@ m 0 0) px) (* (m@ m 0 1) py) (* (m@ m 0 2) pz)))
          (m@ m 1 3) (- (+ ty py) (+ (* (m@ m 1 0) px) (* (m@ m 1 1) py) (* (m@ m 1 2) pz)))
          (m@ m 2 3) (- (+ tz pz) (+ (* (m@ m 2 0) px) (* (m@ m 2 1) py) (* (m@ m 2 2) pz)))))
  m)

(declaim (ftype (function (mat4 mat4) mat4) mat4-rigid-inverse!))
(defun mat4-rigid-inverse! (out m)
  "OUT = inverse de M, une rotation suivie d'une translation (sans échelle) :
transposée de la rotation et translation ramenée. OUT doit être distinct de M."
  (declare (optimize speed (safety 0)) (type mat4 out m))
  (dotimes (r 3)
    (dotimes (c 3)
      (setf (aref out (+ (* 4 c) r)) (aref m (+ (* 4 r) c)))))
  (let ((tx (m@ m 0 3)) (ty (m@ m 1 3)) (tz (m@ m 2 3)))
    (dotimes (r 3)
      (setf (aref out (+ 12 r))
            (- (+ (* (aref out r) tx) (* (aref out (+ 4 r)) ty) (* (aref out (+ 8 r)) tz))))))
  (setf (m@ out 3 0) 0f0 (m@ out 3 1) 0f0 (m@ out 3 2) 0f0 (m@ out 3 3) 1f0)
  out)

(declaim (ftype (function (mat4 mat4) mat4) mat4-similarity-inverse!))
(defun mat4-similarity-inverse! (out m)
  "OUT = inverse de M, une rotation et une échelle uniforme suivies d'une
translation (la pose des voxels d'une pièce fine) : transposée divisée par le
carré de l'échelle, translation ramenée. OUT doit être distinct de M."
  (declare (optimize speed (safety 0)) (type mat4 out m))
  (let ((k (/ 1f0 (max 1f-30 (+ (* (aref m 0) (aref m 0)) (* (aref m 1) (aref m 1))
                                (* (aref m 2) (aref m 2)))))))
    (dotimes (r 3)
      (dotimes (c 3)
        (setf (aref out (+ (* 4 c) r)) (* k (aref m (+ (* 4 r) c)))))))
  (let ((tx (m@ m 0 3)) (ty (m@ m 1 3)) (tz (m@ m 2 3)))
    (dotimes (r 3)
      (setf (aref out (+ 12 r))
            (- (+ (* (aref out r) tx) (* (aref out (+ 4 r)) ty) (* (aref out (+ 8 r)) tz))))))
  (setf (m@ out 3 0) 0f0 (m@ out 3 1) 0f0 (m@ out 3 2) 0f0 (m@ out 3 3) 1f0)
  out)
