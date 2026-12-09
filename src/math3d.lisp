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
