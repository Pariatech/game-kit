(in-package #:game-kit)

;;; Monde en grille : cellules cubiques, requêtes sans allocation, rayon DDA et
;;; maillage par chunks.
;;;
;;; Une cellule est un (UNSIGNED-BYTE 16) : son type dans l'octet bas (0 vide,
;;; 1 mur ; le jeu en ajoute d'autres, et dit lesquels sont pleins dans
;;; *SOLID-KINDS*), son matériau dans l'octet haut (le jeu en tire la case
;;; d'atlas de chaque face). La cellule (X Y Z) est à l'indice X + W·(Y + H·Z) :
;;; X vers l'est, Y vers le haut (niveaux), Z vers le sud. Elle occupe, dans le
;;; monde, le cube de côté CELL-SIZE dont le coin bas est ORIGIN + CELL-SIZE·(X Y Z).
;;; Hors de la grille, tout est plein.

(deftype cell () '(unsigned-byte 16))
(deftype cell-array () '(simple-array (unsigned-byte 16) (*)))

(defconstant +cell-empty+ 0 "Type de cellule vide (air).")
(defconstant +cell-wall+ 1 "Type de cellule pleine : mur, sol, plafond.")

(defvar *solid-kinds*
  (let ((kinds (make-array 256 :element-type 'bit :initial-element 0)))
    (setf (sbit kinds +cell-wall+) 1)
    kinds)
  "Bit à 1 pour chaque type de cellule pleine (collisions, rayons, maillage).
Un jeu y marque ses propres types : (setf (sbit *solid-kinds* type) 1).")

(declaim (inline make-cell cell-kind cell-material))
(defun make-cell (kind &optional (material 0))
  (declare (type (unsigned-byte 8) kind material))
  (logior kind (ash material 8)))

(defun cell-kind (cell)
  (declare (type cell cell))
  (logand cell #xff))

(defun cell-material (cell)
  (declare (type cell cell))
  (ash cell -8))

(defclass grid ()
  ((width :initarg :width :reader grid-width :type fixnum)
   (height :initarg :height :reader grid-height :type fixnum)
   (depth :initarg :depth :reader grid-depth :type fixnum)
   (cell-size :initarg :cell-size :reader grid-cell-size :type single-float)
   (origin-x :initarg :origin-x :reader grid-origin-x :type single-float)
   (origin-y :initarg :origin-y :reader grid-origin-y :type single-float)
   (origin-z :initarg :origin-z :reader grid-origin-z :type single-float)
   (chunk-width :initarg :chunk-width :reader grid-chunk-width :type fixnum)
   (chunk-height :initarg :chunk-height :reader grid-chunk-height :type fixnum)
   (cells :initarg :cells :reader grid-cells :type cell-array))
  (:documentation "Grille 3D de cellules (voir le début de grid.lisp). Les chunks
font CHUNK-WIDTH × CHUNK-HEIGHT × CHUNK-WIDTH cellules."))

(defun make-grid (width height depth &key (cell-size 1f0) (origin-x 0f0) (origin-y 0f0)
                                          (origin-z 0f0) (fill +cell-empty+)
                                          (chunk-width 16) (chunk-height 4))
  "Grille de WIDTH × HEIGHT × DEPTH cellules, toutes à FILL."
  (make-instance 'grid
                 :width width :height height :depth depth
                 :cell-size (float cell-size 1f0)
                 :origin-x (float origin-x 1f0) :origin-y (float origin-y 1f0)
                 :origin-z (float origin-z 1f0)
                 :chunk-width chunk-width :chunk-height chunk-height
                 :cells (make-array (* width height depth) :element-type 'cell
                                                           :initial-element fill)))

(declaim (inline grid-in-bounds-p))
(defun grid-in-bounds-p (grid x y z)
  (declare (type fixnum x y z))
  (and (< -1 x (the fixnum (grid-width grid)))
       (< -1 y (the fixnum (grid-height grid)))
       (< -1 z (the fixnum (grid-depth grid)))))

(declaim (inline grid-cell-index))
(defun grid-cell-index (grid x y z)
  (declare (type fixnum x y z))
  (the fixnum (+ x (* (the fixnum (grid-width grid))
                      (+ y (* (the fixnum (grid-height grid)) z))))))

(declaim (ftype (function (grid fixnum fixnum fixnum) cell) grid-cell))
(defun grid-cell (grid x y z)
  "Cellule (X Y Z) ; hors de la grille, un mur."
  (declare (optimize speed) (type fixnum x y z))
  (if (grid-in-bounds-p grid x y z)
      (aref (the cell-array (grid-cells grid)) (grid-cell-index grid x y z))
      +cell-wall+))

(defun (setf grid-cell) (cell grid x y z)
  "Change la cellule (X Y Z). Le maillage du chunk n'est pas refait : à l'appelant
(GRID-CELL-CHUNK donne le chunk)."
  (declare (type cell cell) (type fixnum x y z))
  (assert (grid-in-bounds-p grid x y z) (x y z) "Cellule (~d ~d ~d) hors de la grille." x y z)
  (setf (aref (the cell-array (grid-cells grid)) (grid-cell-index grid x y z)) cell))

(declaim (inline grid-solid-p))
(defun grid-solid-p (grid x y z)
  "Vrai si la cellule (X Y Z) est pleine (hors de la grille aussi)."
  (declare (type fixnum x y z))
  (= 1 (sbit (the simple-bit-vector *solid-kinds*) (cell-kind (grid-cell grid x y z)))))

(declaim (inline grid-cell-coords))
(defun grid-cell-coords (grid x y z)
  "Cellule (valeurs X Y Z entières) qui contient le point du monde (X Y Z)."
  (declare (type single-float x y z))
  (let ((size (grid-cell-size grid)))
    (declare (type single-float size))
    ;; Coordonnées bornées (±1e9 m) : FLOOR reste un fixnum, sans branche bignum.
    (flet ((cell-of (offset)
             (declare (type single-float offset))
             (values (floor (the (single-float -1f9 1f9) (/ offset size))))))
      (values (cell-of (- x (the single-float (grid-origin-x grid))))
              (cell-of (- y (the single-float (grid-origin-y grid))))
              (cell-of (- z (the single-float (grid-origin-z grid))))))))

(defun grid-cell-center (grid x y z)
  "Centre de la cellule (X Y Z), en coordonnées du monde (trois valeurs)."
  (declare (type fixnum x y z))
  (let ((size (grid-cell-size grid)))
    (values (+ (grid-origin-x grid) (* size (+ x 0.5f0)))
            (+ (grid-origin-y grid) (* size (+ y 0.5f0)))
            (+ (grid-origin-z grid) (* size (+ z 0.5f0))))))

(defun grid-solid-at-p (grid x y z)
  "Vrai si le point du monde (X Y Z) est dans une cellule pleine."
  (multiple-value-bind (cx cy cz) (grid-cell-coords grid x y z)
    (grid-solid-p grid cx cy cz)))

;;; Rayon DDA (Amanatides et Woo)

(defun grid-raycast (grid ox oy oz dx dy dz max-distance)
  "Avance de l'origine O dans la direction D (pas forcément unitaire) jusqu'à la
première cellule pleine, à moins de MAX-DISTANCE (en longueurs de D). Renvoie
TOUCHÉ, DISTANCE, la cellule touchée (X Y Z) et la normale de la face entrée
(NX NY NZ, entiers). Sans cellule pleine : NIL et MAX-DISTANCE. Si O est déjà
dans une cellule pleine : T, 0 et une normale nulle. Sans allocation."
  (declare (optimize speed) (type single-float ox oy oz dx dy dz max-distance))
  (multiple-value-bind (x y z) (grid-cell-coords grid ox oy oz)
    (declare (type fixnum x y z))
    (when (grid-solid-p grid x y z)
      (return-from grid-raycast (values t 0f0 x y z 0 0 0)))
    (let* ((size (grid-cell-size grid))
           (step-x (if (> dx 0f0) 1 -1)) (step-y (if (> dy 0f0) 1 -1)) (step-z (if (> dz 0f0) 1 -1))
           (huge most-positive-single-float))
      (declare (type single-float size) (type fixnum step-x step-y step-z))
      (flet ((first-crossing (origin grid-origin cell direction step)
               (declare (type single-float origin grid-origin direction) (type fixnum cell step))
               ;; Distance (en longueurs de D) jusqu'au premier bord de cellule sur cet axe.
               (if (= direction 0f0)
                   huge
                   (let ((edge (+ grid-origin (* size (float (if (> step 0) (1+ cell) cell) 1f0)))))
                     (/ (- edge origin) direction))))
             (crossing-step (direction)
               (declare (type single-float direction))
               (if (= direction 0f0) huge (abs (/ size direction)))))
        (let ((next-x (first-crossing ox (grid-origin-x grid) x dx step-x))
              (next-y (first-crossing oy (grid-origin-y grid) y dy step-y))
              (next-z (first-crossing oz (grid-origin-z grid) z dz step-z))
              (delta-x (crossing-step dx)) (delta-y (crossing-step dy)) (delta-z (crossing-step dz)))
          (declare (type single-float next-x next-y next-z delta-x delta-y delta-z))
          (loop
            (let ((distance 0f0) (nx 0) (ny 0) (nz 0))
              (declare (type single-float distance) (type fixnum nx ny nz))
              (cond ((and (<= next-x next-y) (<= next-x next-z))
                     (setf distance next-x nx (- step-x))
                     (incf x step-x) (incf next-x delta-x))
                    ((<= next-y next-z)
                     (setf distance next-y ny (- step-y))
                     (incf y step-y) (incf next-y delta-y))
                    (t
                     (setf distance next-z nz (- step-z))
                     (incf z step-z) (incf next-z delta-z)))
              (when (> distance max-distance)
                (return (values nil max-distance x y z 0 0 0)))
              (when (grid-solid-p grid x y z)
                (return (values t distance x y z nx ny nz))))))))))

;;; Maillage par chunks

(defparameter *grid-face-directions*
  '((1 0 0) (-1 0 0) (0 1 0) (0 -1 0) (0 0 1) (0 0 -1))
  "Directions des faces, dans l'ordre des numéros de face : 0 +X (est), 1 -X,
2 +Y (haut), 3 -Y, 4 +Z (sud), 5 -Z.")

(defun grid-chunk-counts (grid)
  "Nombre de chunks le long de X, Y et Z (trois valeurs)."
  (values (ceiling (grid-width grid) (grid-chunk-width grid))
          (ceiling (grid-height grid) (grid-chunk-height grid))
          (ceiling (grid-depth grid) (grid-chunk-width grid))))

(defun grid-cell-chunk (grid x y z)
  "Chunk (trois valeurs) qui contient la cellule (X Y Z)."
  (values (floor x (grid-chunk-width grid))
          (floor y (grid-chunk-height grid))
          (floor z (grid-chunk-width grid))))

(defun %map-chunk-faces (grid chunk-x chunk-y chunk-z function)
  "Appelle FUNCTION (x y z face) pour chaque face visible du chunk : une face
d'une cellule pleine qui regarde une cellule vide de la grille."
  (let* ((cw (grid-chunk-width grid)) (ch (grid-chunk-height grid))
         (x0 (* chunk-x cw)) (y0 (* chunk-y ch)) (z0 (* chunk-z cw)))
    (loop for z from z0 below (min (grid-depth grid) (+ z0 cw))
          do (loop for y from y0 below (min (grid-height grid) (+ y0 ch))
                   do (loop for x from x0 below (min (grid-width grid) (+ x0 cw))
                            when (grid-solid-p grid x y z)
                              do (loop for (dx dy dz) in *grid-face-directions*
                                       for face from 0
                                       for nx = (+ x dx) for ny = (+ y dy) for nz = (+ z dz)
                                       when (and (grid-in-bounds-p grid nx ny nz)
                                                 (not (grid-solid-p grid nx ny nz)))
                                         do (funcall function x y z face)))))))

(defun grid-chunk-face-count (grid chunk-x chunk-y chunk-z)
  "Faces visibles du chunk (sans découpe)."
  (let ((count 0))
    (%map-chunk-faces grid chunk-x chunk-y chunk-z
                      (lambda (x y z face) (declare (ignore x y z face)) (incf count)))
    count))

(defun grid-max-chunk-faces (grid)
  "Plus grand nombre de faces visibles d'un chunk de GRID : la taille d'un
constructeur qui les servira tous est ce nombre × DIVISIONS²."
  (multiple-value-bind (cx cy cz) (grid-chunk-counts grid)
    (let ((most 0))
      (dotimes (z cz most)
        (dotimes (y cy)
          (dotimes (x cx)
            (setf most (max most (grid-chunk-face-count grid x y z)))))))))

(defun grid-build-chunk (builder grid chunk-x chunk-y chunk-z face-uv &key (divisions 1))
  "Remplit BUILDER (vidé d'abord) avec les faces visibles du chunk (CHUNK-X
CHUNK-Y CHUNK-Z) : chaque face d'une cellule pleine qui regarde une cellule vide.
FACE-UV reçoit la cellule et le numéro de face (voir *GRID-FACE-DIRECTIONS*) et
renvoie U0 V0 U1 V1, plus R G B en option (teinte, 1 par défaut). DIVISIONS
découpe chaque face (voir BUILDER-FACE). Renvoie BUILDER."
  (builder-reset builder)
  (let ((half (* 0.5f0 (grid-cell-size grid))))
    (%map-chunk-faces
     grid chunk-x chunk-y chunk-z
     (lambda (x y z face)
       (destructuring-bind (dx dy dz) (nth face *grid-face-directions*)
         (multiple-value-bind (cx cy cz) (grid-cell-center grid x y z)
           (multiple-value-bind (u0 v0 u1 v1 r g b)
               (funcall face-uv (grid-cell grid x y z) face)
             (builder-face builder
                           (+ cx (* dx half)) (+ cy (* dy half)) (+ cz (* dz half))
                           (float dx 1f0) (float dy 1f0) (float dz 1f0) half half
                           u0 v0 u1 v1 (or r 1f0) (or g 1f0) (or b 1f0) divisions)))))))
  builder)
