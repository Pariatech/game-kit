(in-package #:game-kit)

;;; Modèles en voxels : palette de 256 couleurs, pièces en arbre, maillage par
;;; chunks avec occlusion ambiante, pose des pièces, dessin.
;;;
;;; Un modèle (VOXEL-MODEL) a une palette de 256 couleurs ARGB (#xAARRGGBB ;
;;; l'index 0 est le vide, sa couleur ne sert pas) et des pièces (VOXEL-PART).
;;; Une pièce est une boîte de W × H × D voxels (256 au plus par axe), un octet
;;; par voxel : l'index de sa couleur. Le voxel (X Y Z) occupe le cube
;;; (X Y Z)–(X+1 Y+1 Z+1) du repère de la pièce, à l'indice X + W·(Z + D·Y) :
;;; une tranche horizontale est contiguë.
;;;
;;; Unités : le modèle compte en blocs. Une pièce a une finesse RESOLUTION (1,
;;; 2, 4 ou 8) : ses voxels mesurent 1/RESOLUTION bloc. Ce qui la place est en
;;; blocs : pivot, décalage, déplacements des clés. Le voxel (X Y Z) occupe
;;; donc (X Y Z)/r–(X+1 Y+1 Z+1)/r du repère de la pièce (en blocs).
;;;
;;; Placement d'une pièce dans son parent (ou dans le modèle) : rotation de
;;; repos ROTATION autour du pivot (PIVOT-X PIVOT-Y PIVOT-Z, en blocs depuis
;;; le coin de la pièce), puis translation OFFSET (en blocs, dans le repère du
;;; parent). Un parent vient toujours avant ses enfants.
;;;
;;; Données sans GPU (testées sans fenêtre). Le GPU est dans VOXEL-RENDERER :
;;; un maillage par chunk de 16³ non vide, refait quand le chunk est marqué sale.
;;; Modifier un voxel marque son chunk et ceux de ses voisins (faces cachées et
;;; occlusion ambiante changent de l'autre côté de la frontière).

(deftype voxel-array () '(simple-array (unsigned-byte 8) (*)))
(deftype voxel-palette () '(simple-array (unsigned-byte 32) (256)))

(defconstant +voxel-chunk+ 16 "Côté d'un chunk, en voxels.")
(defconstant +voxel-max-size+ 256 "Taille maximale d'une pièce, par axe, en voxels.")
(defparameter *voxel-resolutions* '(1 2 4 8) "Finesses permises : voxels par bloc.")
(defconstant +voxel-chunk-max-quads+ (* 6 (floor (expt +voxel-chunk+ 3) 2))
  "Faces d'un chunk au pire (damier) : 12 288, sous la limite de 16 384 quads
d'un maillage.")

;;; Palette

(declaim (inline palette-rgb))
(defun palette-rgb (argb)
  "Composantes R G B (0 à 1) d'une couleur #xAARRGGBB."
  (declare (type (unsigned-byte 32) argb))
  (values (* (/ 1f0 255f0) (ldb (byte 8 16) argb))
          (* (/ 1f0 255f0) (ldb (byte 8 8) argb))
          (* (/ 1f0 255f0) (ldb (byte 8 0) argb))))

(defun argb (r g b &optional (a 255))
  "Couleur #xAARRGGBB depuis des composantes de 0 à 255."
  (logior (ash a 24) (ash r 16) (ash g 8) b))

(defun hsv-argb (hue saturation value)
  "Couleur ARGB depuis une teinte (0 à 1), une saturation et une valeur (0 à 1)."
  (let* ((h (* 6 (mod hue 1)))
         (i (floor h))
         (f (- h i))
         (p (* value (- 1 saturation)))
         (q (* value (- 1 (* saturation f))))
         (u (* value (- 1 (* saturation (- 1 f))))))
    (multiple-value-bind (r g b)
        (case i
          (0 (values value u p)) (1 (values q value p)) (2 (values p value u))
          (3 (values p q value)) (4 (values u p value)) (t (values value p q)))
      (argb (round (* 255 r)) (round (* 255 g)) (round (* 255 b))))))

(defun default-voxel-palette ()
  "Palette par défaut : 1 à 15 gris du noir au blanc, puis 15 teintes de 16
nuances chacune (16 à 255), des plus sombres aux plus claires."
  (let ((palette (make-array 256 :element-type '(unsigned-byte 32) :initial-element 0)))
    (loop for i from 1 to 15
          for v = (round (* 255 (/ (1- i) 14)))
          do (setf (aref palette i) (argb v v v)))
    (dotimes (hue 15)
      (dotimes (shade 16)
        (let ((k (/ shade 15)))
          (setf (aref palette (+ 16 (* 16 hue) shade))
                ;; Sombre et saturé vers clair et pastel.
                (hsv-argb (/ hue 15) (- 0.72 (* 0.5 (max 0 (- k 0.45))))
                          (+ 0.16 (* 0.8 (min 1 (* 1.4 k)))))))))
    palette))

;;; Pièces

(defclass voxel-part ()
  ((name :initarg :name :accessor voxel-part-name :type string)
   (parent :initarg :parent :initform -1 :accessor voxel-part-parent :type fixnum
           :documentation "Index du parent dans le modèle, -1 pour une racine.")
   (width :initarg :width :reader voxel-part-width :type fixnum)
   (height :initarg :height :reader voxel-part-height :type fixnum)
   (depth :initarg :depth :reader voxel-part-depth :type fixnum)
   (voxels :initarg :voxels :reader voxel-part-voxels :type voxel-array)
   (pivot-x :initform 0f0 :accessor voxel-part-pivot-x :type single-float)
   (pivot-y :initform 0f0 :accessor voxel-part-pivot-y :type single-float)
   (pivot-z :initform 0f0 :accessor voxel-part-pivot-z :type single-float)
   (offset-x :initform 0f0 :accessor voxel-part-offset-x :type single-float)
   (offset-y :initform 0f0 :accessor voxel-part-offset-y :type single-float)
   (offset-z :initform 0f0 :accessor voxel-part-offset-z :type single-float)
   (rotation :initform (make-quat) :reader voxel-part-rotation :type quat
             :documentation "Rotation de repos autour du pivot.")
   (resolution :initform 1 :accessor voxel-part-resolution :type (integer 1 8)
               :documentation "Voxels par bloc, par axe (1, 2, 4 ou 8).")
   (visible :initform t :accessor voxel-part-visible-p)
   (dirty :initarg :dirty :reader voxel-part-dirty :type simple-bit-vector
          :documentation "Un bit par chunk à remailler."))
  (:documentation "Une boîte de voxels du modèle, placée dans son parent."))

(defmethod print-object ((part voxel-part) stream)
  (print-unreadable-object (part stream :type t)
    (format stream "~s ~dx~dx~d" (voxel-part-name part) (voxel-part-width part)
            (voxel-part-height part) (voxel-part-depth part))))

(declaim (inline chunk-span))
(defun chunk-span (size)
  (declare (type fixnum size))
  (ceiling size +voxel-chunk+))

(defun voxel-part-chunk-counts (part)
  "Nombre de chunks de PART selon X, Y et Z."
  (values (chunk-span (voxel-part-width part)) (chunk-span (voxel-part-height part))
          (chunk-span (voxel-part-depth part))))

(defun make-voxel-part (name width height depth &key (parent -1) (resolution 1)
                                                     (pivot '(0 0 0)) (offset '(0 0 0)))
  "Pièce vide de WIDTH × HEIGHT × DEPTH voxels (1 à 256), de finesse RESOLUTION
(voxels par bloc). PIVOT et OFFSET : listes de trois nombres, en blocs."
  (assert (member resolution *voxel-resolutions*) () "Finesse ~a hors de ~a." resolution *voxel-resolutions*)
  (dolist (size (list width height depth))
    (assert (<= 1 size +voxel-max-size+) () "Taille de pièce hors de 1 à ~d : ~a."
            +voxel-max-size+ size))
  (let ((part (make-instance 'voxel-part
                             :name name :parent parent
                             :width width :height height :depth depth
                             :voxels (make-array (* width height depth)
                                                 :element-type '(unsigned-byte 8)
                                                 :initial-element 0)
                             :dirty (make-array (* (chunk-span width) (chunk-span height)
                                                   (chunk-span depth))
                                                :element-type 'bit :initial-element 1))))
    (setf (voxel-part-resolution part) resolution)
    (destructuring-bind (px py pz) pivot
      (setf (voxel-part-pivot-x part) (float px 1f0)
            (voxel-part-pivot-y part) (float py 1f0)
            (voxel-part-pivot-z part) (float pz 1f0)))
    (destructuring-bind (ox oy oz) offset
      (setf (voxel-part-offset-x part) (float ox 1f0)
            (voxel-part-offset-y part) (float oy 1f0)
            (voxel-part-offset-z part) (float oz 1f0)))
    part))

(declaim (inline voxel-part-in-bounds-p voxel-part-voxel))
(defun voxel-part-in-bounds-p (part x y z)
  (declare (type fixnum x y z))
  (and (< -1 x (the fixnum (voxel-part-width part)))
       (< -1 y (the fixnum (voxel-part-height part)))
       (< -1 z (the fixnum (voxel-part-depth part)))))

(defun voxel-part-voxel (part x y z)
  "Index de couleur du voxel (X Y Z) ; 0 (vide) hors de la pièce."
  (declare (type fixnum x y z))
  (if (voxel-part-in-bounds-p part x y z)
      (aref (the voxel-array (voxel-part-voxels part))
            (+ x (the fixnum (* (the fixnum (voxel-part-width part))
                                (+ z (the fixnum (* (the fixnum (voxel-part-depth part)) y)))))))
      0))

(defun voxel-part-mark-dirty (part x y z)
  "Marque le chunk du voxel (X Y Z) et ceux de ses 26 voisins dans la pièce."
  (declare (type fixnum x y z) (optimize speed))
  (multiple-value-bind (cw ch) (voxel-part-chunk-counts part)
    (declare (type fixnum cw ch))
    (let ((dirty (voxel-part-dirty part))
          (w (voxel-part-width part)) (h (voxel-part-height part)) (d (voxel-part-depth part)))
      (declare (type simple-bit-vector dirty) (type fixnum w h d))
      (loop for nx fixnum from (max 0 (1- x)) to (min (1- w) (1+ x))
            do (loop for ny fixnum from (max 0 (1- y)) to (min (1- h) (1+ y))
                     do (loop for nz fixnum from (max 0 (1- z)) to (min (1- d) (1+ z))
                              do (setf (sbit dirty (+ (floor nx +voxel-chunk+)
                                                      (* cw (+ (floor ny +voxel-chunk+)
                                                               (* ch (floor nz +voxel-chunk+))))))
                                       1))))))
  (values))

(defun (setf voxel-part-voxel) (index part x y z)
  "Donne la couleur INDEX (0 : vide) au voxel (X Y Z) et marque les chunks
touchés. Erreur hors de la pièce."
  (declare (type (unsigned-byte 8) index) (type fixnum x y z))
  (unless (voxel-part-in-bounds-p part x y z)
    (error "Voxel (~d ~d ~d) hors de la pièce ~a." x y z part))
  (let ((voxels (voxel-part-voxels part))
        (i (+ x (* (voxel-part-width part) (+ z (* (voxel-part-depth part) y))))))
    (declare (type voxel-array voxels))
    (unless (= index (aref voxels i))
      (setf (aref voxels i) index)
      (voxel-part-mark-dirty part x y z)))
  index)

(defun voxel-part-mark-all-dirty (part)
  (fill (voxel-part-dirty part) 1)
  part)

(defun voxel-part-count (part)
  "Nombre de voxels pleins de PART."
  (count-if-not #'zerop (voxel-part-voxels part)))

;;; Modèle

(defclass voxel-model ()
  ((palette :initform (default-voxel-palette) :accessor voxel-model-palette :type voxel-palette)
   (parts :initform (make-array 4 :adjustable t :fill-pointer 0) :reader voxel-model-parts)
   (clips :initform (make-array 0 :adjustable t :fill-pointer 0) :reader voxel-model-clips
          :documentation "Les clips d'animation (VOXEL-CLIP), noms uniques."))
  (:documentation "Une palette, des pièces (les parents avant leurs enfants) et des clips."))

(defun make-voxel-model ()
  (make-instance 'voxel-model))

(defun voxel-model-part-count (model)
  (length (voxel-model-parts model)))

(defun voxel-model-part (model designator)
  "La pièce d'index ou de nom DESIGNATOR, ou NIL."
  (let ((parts (voxel-model-parts model)))
    (etypecase designator
      (integer (when (< -1 designator (length parts)) (aref parts designator)))
      (string (find designator parts :key #'voxel-part-name :test #'string=)))))

(defun voxel-model-part-index (model part)
  (position part (voxel-model-parts model)))

(defun voxel-model-add-part (model part &optional parent)
  "Ajoute PART au modèle, enfant de PARENT (pièce, index ou nom ; NIL : racine).
Renvoie son index."
  (let ((parent-index (etypecase parent
                        (null -1)
                        (integer parent)
                        (string (or (position parent (voxel-model-parts model)
                                              :key #'voxel-part-name :test #'string=)
                                    (error "Pas de pièce ~s." parent)))
                        (voxel-part (or (voxel-model-part-index model parent)
                                        (error "~a n'est pas dans le modèle." parent))))))
    (assert (< -2 parent-index (voxel-model-part-count model)) ()
            "Le parent doit être dans le modèle, avant la pièce.")
    (setf (voxel-part-parent part) parent-index)
    (vector-push-extend part (voxel-model-parts model))))

(defun voxel-model-mark-all-dirty (model)
  "À appeler après un changement de palette : tout est remaillé."
  (map nil #'voxel-part-mark-all-dirty (voxel-model-parts model))
  model)

;;; Maillage d'un chunk
;;;
;;; Une face est émise quand le voisin de l'autre côté est vide (ou hors de la
;;; pièce). Occlusion ambiante par sommet (méthode de 0fps) : dans la couche
;;; devant la face, les deux voisins de côté du sommet et celui du coin ; deux
;;; côtés pleins donnent le niveau 0, sinon 3 moins le nombre de pleins.

(defparameter *voxel-ao-levels*
  (make-array 4 :element-type 'single-float :initial-contents '(0.5f0 0.68f0 0.84f0 1f0))
  "Lumière d'un sommet selon son niveau d'occlusion (0 : coin fermé, 3 : libre).
Changer puis remailler (VOXEL-MODEL-MARK-ALL-DIRTY).")

(declaim (type (simple-array (signed-byte 8) (18)) +voxel-face-normals+)
         (type (simple-array (unsigned-byte 8) (72)) +voxel-face-corners+))

(sb-ext:defglobal +voxel-face-normals+
    (make-array 18 :element-type '(signed-byte 8)
                   :initial-contents '(1 0 0  -1 0 0  0 1 0  0 -1 0  0 0 1  0 0 -1))
  "Normale des faces 0 +X, 1 -X, 2 +Y, 3 -Y, 4 +Z, 5 -Z.")

(sb-ext:defglobal +voxel-face-corners+
    (make-array 72 :element-type '(unsigned-byte 8)
                   :initial-contents
                   '(1 0 1  1 0 0  1 1 0  1 1 1     ; +X
                     0 0 0  0 0 1  0 1 1  0 1 0     ; -X
                     0 1 1  1 1 1  1 1 0  0 1 0     ; +Y
                     0 0 0  1 0 0  1 0 1  0 0 1     ; -Y
                     0 0 1  1 0 1  1 1 1  0 1 1     ; +Z
                     1 0 0  0 0 0  0 1 0  1 1 0))   ; -Z
  "Coins de chaque face (décalages 0 ou 1 depuis le coin bas du voxel), en bas à
gauche, bas à droite, haut à droite, haut à gauche vus de face, comme
BUILDER-QUAD.")

(defun voxel-corner-light (part fx fy fz axis sx sy sz)
  "Lumière du sommet dont le décalage depuis le centre du voxel est (SX SY SZ)
(±1), sur une face d'axe AXIS dont la couche de devant est en (FX FY FZ)."
  (declare (type fixnum fx fy fz axis sx sy sz) (optimize speed))
  (flet ((solid (x y z) (if (zerop (the fixnum (voxel-part-voxel part x y z))) 0 1)))
    (declare (inline solid))
    ;; Les deux axes tangents : U et V.
    (multiple-value-bind (ux uy uz vx vy vz)
        (case axis
          (0 (values 0 sy 0 0 0 sz))
          (1 (values sx 0 0 0 0 sz))
          (t (values sx 0 0 0 sy 0)))
      (declare (type fixnum ux uy uz vx vy vz))
      (let* ((side1 (solid (+ fx ux) (+ fy uy) (+ fz uz)))
             (side2 (solid (+ fx vx) (+ fy vy) (+ fz vz)))
             (corner (solid (+ fx ux vx) (+ fy uy vy) (+ fz uz vz)))
             (level (if (and (= side1 1) (= side2 1)) 0 (- 3 side1 side2 corner))))
        (aref (the (simple-array single-float (4)) *voxel-ao-levels*) level)))))

(defun voxel-part-build-chunk (builder part palette cx cy cz)
  "Remplit BUILDER (vidé d'abord ; capacité +VOXEL-CHUNK-MAX-QUADS+) avec les
faces visibles du chunk (CX CY CZ) de PART, dans le repère de la pièce, couleurs
de PALETTE et occlusion ambiante par sommet. Renvoie le nombre de faces.
N'alloue pas."
  (declare (type fixnum cx cy cz) (type voxel-palette palette) (optimize speed))
  (builder-reset builder)
  (let ((normals +voxel-face-normals+)
        (corners +voxel-face-corners+)
        (x0 (* cx +voxel-chunk+)) (y0 (* cy +voxel-chunk+)) (z0 (* cz +voxel-chunk+))
        (faces 0))
    (declare (type fixnum x0 y0 z0 faces))
    (loop for y fixnum from y0 below (min (+ y0 +voxel-chunk+) (the fixnum (voxel-part-height part)))
          do (loop for z fixnum from z0 below (min (+ z0 +voxel-chunk+) (the fixnum (voxel-part-depth part)))
                   do (loop for x fixnum from x0 below (min (+ x0 +voxel-chunk+) (the fixnum (voxel-part-width part)))
                            for index fixnum = (voxel-part-voxel part x y z)
                            unless (zerop index)
                              do (multiple-value-bind (r g b) (palette-rgb (aref palette index))
                                   (dotimes (face 6)
                                     (let* ((nx (aref normals (* 3 face)))
                                            (ny (aref normals (+ 1 (* 3 face))))
                                            (nz (aref normals (+ 2 (* 3 face))))
                                            (fx (+ x nx)) (fy (+ y ny)) (fz (+ z nz)))
                                       (when (zerop (the fixnum (voxel-part-voxel part fx fy fz)))
                                         (incf faces)
                                         (let ((axis (floor face 2))
                                               (base (* 12 face)))
                                           (macrolet ((corner (k)
                                                        `(let ((ox (aref corners (+ base ,(* 3 k))))
                                                               (oy (aref corners (+ base ,(+ 1 (* 3 k)))))
                                                               (oz (aref corners (+ base ,(+ 2 (* 3 k))))))
                                                           (values (float (+ x ox) 1f0)
                                                                   (float (+ y oy) 1f0)
                                                                   (float (+ z oz) 1f0)
                                                                   (voxel-corner-light
                                                                    part fx fy fz axis
                                                                    (- (* 2 ox) 1) (- (* 2 oy) 1)
                                                                    (- (* 2 oz) 1))))))
                                             (multiple-value-bind (ax ay az al) (corner 0)
                                               (multiple-value-bind (bx by bz bl) (corner 1)
                                                 (multiple-value-bind (qx qy qz cl) (corner 2)
                                                   (multiple-value-bind (dx dy dz dl) (corner 3)
                                                     (builder-quad-colors
                                                      builder ax ay az bx by bz qx qy qz dx dy dz
                                                      0f0 0f0 1f0 1f0
                                                      (* r al) (* g al) (* b al)
                                                      (* r bl) (* g bl) (* b bl)
                                                      (* r cl) (* g cl) (* b cl)
                                                      (* r dl) (* g dl) (* b dl)))))))))))))))
    faces))

;;; Animation : clips d'images clés
;;;
;;; Un clip a un nom, une durée en secondes, une boucle, et des pistes : une
;;; par pièce animée, nommée comme la pièce. Une image clé donne, à son temps,
;;; la rotation de la pièce autour de son pivot (elle remplace la rotation de
;;; repos) et un déplacement ajouté à son décalage de repos. Entre deux images
;;; clés, selon le mode de la première (son INTERPOLATION) : :LINEAR,
;;; interpolation linéaire du déplacement, sphérique de la rotation ; :SMOOTH,
;;; de même avec un départ et une arrivée adoucis (smoothstep du temps) ;
;;; :STEP, la valeur de la première jusqu'à la suivante. Avant la première clé
;;; et après la dernière, leur valeur. Une pièce sans piste reste au repos.
;;;
;;; Clips, pistes et images clés se traitent comme des valeurs : pour changer un
;;; clip, en construire un autre (COPY-VOXEL-CLIP) ; un éditeur peut alors garder
;;; les anciens pour annuler.

(deftype voxel-interpolation () '(member :linear :smooth :step))

(defclass voxel-key ()
  ((time :initarg :time :reader voxel-key-time :type single-float)
   (x :initarg :x :reader voxel-key-x :type single-float)
   (y :initarg :y :reader voxel-key-y :type single-float)
   (z :initarg :z :reader voxel-key-z :type single-float)
   (rotation :initarg :rotation :reader voxel-key-rotation :type quat)
   (interpolation :initarg :interpolation :initform :linear :reader voxel-key-interpolation
                  :type voxel-interpolation))
  (:documentation "Une image clé (une valeur : ne pas la changer, en faire une autre)."))

(defmethod print-object ((key voxel-key) stream)
  (print-unreadable-object (key stream :type t)
    (format stream "~,3fs (~,2f ~,2f ~,2f) ~{~,3f~^ ~} ~(~a~)" (voxel-key-time key) (voxel-key-x key)
            (voxel-key-y key) (voxel-key-z key) (coerce (voxel-key-rotation key) 'list)
            (voxel-key-interpolation key))))

(defun %make-voxel-key (time x y z rotation interpolation)
  (make-instance 'voxel-key :time time :x x :y y :z z :rotation rotation :interpolation interpolation))

(defun make-voxel-key (time &key (offset '(0 0 0)) (rotation '(0 0 0 1)) (interpolation :linear))
  "Image clé au temps TIME (secondes) : OFFSET, déplacement (x y z) ajouté au
décalage de repos ; ROTATION, quaternion (x y z w) autour du pivot ;
INTERPOLATION, le mode jusqu'à la clé suivante (:LINEAR, :SMOOTH, :STEP)."
  (check-type interpolation voxel-interpolation)
  (let ((q (make-quat)))
    (destructuring-bind (qx qy qz qw) (coerce rotation 'list)
      (quat-normalize! (quat-set! q (float qx 1f0) (float qy 1f0) (float qz 1f0) (float qw 1f0))))
    (destructuring-bind (x y z) offset
      (%make-voxel-key (float time 1f0) (float x 1f0) (float y 1f0) (float z 1f0) q interpolation))))

(defclass voxel-track ()
  ((part :initarg :part :reader voxel-track-part :type string)
   (keys :initarg :keys :reader voxel-track-keys :type simple-vector))
  (:documentation "Les images clés d'une pièce, triées par temps (une valeur)."))

(defmethod print-object ((track voxel-track) stream)
  (print-unreadable-object (track stream :type t)
    (format stream "~s ~d clé~:p" (voxel-track-part track) (length (voxel-track-keys track)))))

(defun %make-voxel-track (part keys)
  (make-instance 'voxel-track :part part :keys keys))

(defun make-voxel-track (part keys)
  "Piste de la pièce nommée PART : KEYS, des VOXEL-KEY, triées par temps ici
(une seule par temps : la dernière donnée l'emporte)."
  (let ((sorted (stable-sort (copy-list (coerce keys 'list)) #'< :key #'voxel-key-time)))
    (%make-voxel-track part
                       (coerce (loop for (key . rest) on sorted
                                     unless (and rest (= (voxel-key-time key) (voxel-key-time (first rest))))
                                       collect key)
                               'simple-vector))))

(defclass voxel-clip ()
  ((name :initarg :name :reader voxel-clip-name :type string)
   (duration :initarg :duration :reader voxel-clip-duration :type single-float
             :documentation "Durée en secondes (> 0).")
   (loop :initarg :loop :initform nil :reader voxel-clip-loop-p)
   (tracks :initarg :tracks :initform #() :reader voxel-clip-tracks :type simple-vector
           :documentation "VOXEL-TRACK, une par pièce au plus."))
  (:documentation "Un clip d'animation : une valeur, à remplacer pour la changer."))

(defmethod print-object ((clip voxel-clip) stream)
  (print-unreadable-object (clip stream :type t)
    (format stream "~s ~,2fs~:[~; boucle~] ~d piste~:p" (voxel-clip-name clip) (voxel-clip-duration clip)
            (voxel-clip-loop-p clip) (length (voxel-clip-tracks clip)))))

(defun make-voxel-clip (name duration &key loop tracks)
  "Clip NAME de DURATION secondes ; TRACKS : des VOXEL-TRACK (sans doublon de pièce)."
  (assert (plusp duration) () "Durée de clip ~a : elle doit être positive." duration)
  (let ((tracks (coerce tracks 'list)))
    (assert (= (length tracks) (length (remove-duplicates tracks :key #'voxel-track-part :test #'string=)))
            () "Deux pistes pour la même pièce dans ~s." name)
    (make-instance 'voxel-clip :name name :duration (float duration 1f0) :loop (and loop t)
                               :tracks (coerce (remove-if (lambda (track) (zerop (length (voxel-track-keys track))))
                                                          tracks)
                                               'simple-vector))))

(defun copy-voxel-clip (clip &key (name (voxel-clip-name clip)) (duration (voxel-clip-duration clip))
                                  (loop (voxel-clip-loop-p clip)) (tracks (voxel-clip-tracks clip)))
  "Un nouveau clip comme CLIP, aux valeurs données près."
  (make-voxel-clip name duration :loop loop :tracks tracks))

(defun voxel-clip-track (clip part-name)
  "La piste de la pièce PART-NAME dans CLIP, ou NIL. Sans allocation."
  (find part-name (voxel-clip-tracks clip) :key #'voxel-track-part :test #'string=))

(defun voxel-clip-time (clip time)
  "TIME ramené dans le clip : modulo la durée s'il boucle, sinon borné."
  (let ((duration (voxel-clip-duration clip))
        (time (float time 1f0)))
    (declare (type single-float duration time))
    (if (voxel-clip-loop-p clip)
        (let ((wrapped (mod time duration)))
          (if (= wrapped duration) 0f0 wrapped))
        (max 0f0 (min duration time)))))

(defun voxel-track-sample (track time rotation)
  "Valeur de TRACK au temps TIME : écrit la rotation dans le quaternion
ROTATION, renvoie le déplacement x y z. Sans allocation."
  (declare (type quat rotation) (type single-float time))
  (let* ((keys (voxel-track-keys track))
         (count (length keys))
         (first (svref keys 0))
         (last (svref keys (1- count))))
    (flet ((exactly (key)
             (replace rotation (voxel-key-rotation key))
             (values (voxel-key-x key) (voxel-key-y key) (voxel-key-z key))))
      (cond ((<= time (voxel-key-time first)) (exactly first))
            ((>= time (voxel-key-time last)) (exactly last))
            (t
             (let* ((i (loop for i from 1 below count
                             when (> (voxel-key-time (svref keys i)) time) return i
                             finally (return (1- count))))
                    (a (svref keys (1- i)))
                    (b (svref keys i))
                    (k (/ (- time (voxel-key-time a)) (- (voxel-key-time b) (voxel-key-time a)))))
               (declare (type single-float k))
               (case (voxel-key-interpolation a)
                 (:step (return-from voxel-track-sample (exactly a)))
                 (:smooth (setf k (* k k (- 3f0 (* 2f0 k))))))
               (quat-slerp! rotation (voxel-key-rotation a) (voxel-key-rotation b) k)
               (values (+ (voxel-key-x a) (* k (- (voxel-key-x b) (voxel-key-x a))))
                       (+ (voxel-key-y a) (* k (- (voxel-key-y b) (voxel-key-y a))))
                       (+ (voxel-key-z a) (* k (- (voxel-key-z b) (voxel-key-z a)))))))))))

(defun voxel-model-clip (model designator)
  "Le clip d'index ou de nom DESIGNATOR, ou NIL."
  (let ((clips (voxel-model-clips model)))
    (etypecase designator
      (integer (when (< -1 designator (length clips)) (aref clips designator)))
      (string (find designator clips :key #'voxel-clip-name :test #'string=)))))

(defun voxel-model-add-clip (model clip)
  "Ajoute CLIP au modèle ; renvoie son index. Erreur si le nom est pris."
  (when (voxel-model-clip model (voxel-clip-name clip))
    (error "Il y a déjà un clip ~s." (voxel-clip-name clip)))
  (vector-push-extend clip (voxel-model-clips model)))

;;; Pose : matrice de chaque pièce dans le repère du modèle

(defclass voxel-pose ()
  ((matrices :initform (make-array 0) :accessor voxel-pose-matrices :type simple-vector
             :documentation "Une mat4 par pièce : voxels de la pièce → repère du modèle
(le repère × l'échelle 1/finesse).")
   (frames :initform (make-array 0) :accessor voxel-pose-frames :type simple-vector
           :documentation "Une mat4 par pièce : repère de la pièce, en blocs → repère du
modèle. Celui des enfants, du pivot et des clés.")
   (local :initform (make-mat4) :reader voxel-pose-local)
   (rotation :initform (make-quat) :reader voxel-pose-rotation))
  (:documentation "Matrices des pièces d'un modèle, préallouées."))

(defun make-voxel-pose ()
  (make-instance 'voxel-pose))

(defun voxel-pose-ensure (pose model)
  "Une matrice par pièce de MODEL (n'alloue que si leur nombre a changé)."
  (let ((count (voxel-model-part-count model)))
    (unless (= count (length (voxel-pose-matrices pose)) (length (voxel-pose-frames pose)))
      (let ((matrices (make-array count))
            (frames (make-array count)))
        (dotimes (i count)
          (setf (aref matrices i) (make-mat4)
                (aref frames i) (make-mat4)))
        (setf (voxel-pose-matrices pose) matrices
              (voxel-pose-frames pose) frames))))
  pose)

(defun voxel-pose-matrix (pose index)
  "Voxels de la pièce INDEX → repère du modèle."
  (aref (voxel-pose-matrices pose) index))

(defun voxel-pose-frame (pose index)
  "Repère de la pièce INDEX (en blocs, sans l'échelle de sa finesse) → repère
du modèle : celui où se placent ses enfants, son pivot et ses clés."
  (aref (voxel-pose-frames pose) index))

(defun voxel-pose-evaluate! (pose model clip time)
  "Pose de MODEL au temps TIME (secondes) de CLIP : chaque pièce animée prend
la rotation et le déplacement de sa piste, les autres restent au repos ; CLIP
NIL : la pose de repos. Le temps boucle ou est borné (VOXEL-CLIP-TIME). Sans
allocation (sauf si le nombre de pièces a changé). Renvoie POSE."
  (voxel-pose-ensure pose model)
  (let ((parts (voxel-model-parts model))
        (matrices (voxel-pose-matrices pose))
        (frames (voxel-pose-frames pose))
        (local (voxel-pose-local pose))
        (rotation (voxel-pose-rotation pose))
        (time (if clip (voxel-clip-time clip time) 0f0)))
    (dotimes (i (length parts))
      (let* ((part (aref parts i))
             (parent (voxel-part-parent part))
             (out (aref frames i))
             (track (and clip (voxel-clip-track clip (voxel-part-name part)))))
        (multiple-value-bind (dx dy dz)
            (if track
                (voxel-track-sample track time rotation)
                (progn (replace rotation (voxel-part-rotation part))
                       (values 0f0 0f0 0f0)))
          (mat4-from-quat-pivot! (if (minusp parent) out local)
                                 rotation
                                 (voxel-part-pivot-x part) (voxel-part-pivot-y part)
                                 (voxel-part-pivot-z part)
                                 (+ (voxel-part-offset-x part) dx) (+ (voxel-part-offset-y part) dy)
                                 (+ (voxel-part-offset-z part) dz)))
        (unless (minusp parent)
          (mat4-mul! out (aref frames parent) local))
        ;; Voxels : le repère × l'échelle 1/r (les trois premières colonnes).
        (let ((voxels (aref matrices i))
              (k (/ 1f0 (float (the fixnum (voxel-part-resolution part)) 1f0))))
          (replace voxels out)
          (dotimes (e 12)
            (setf (aref voxels e) (* k (aref voxels e))))))))
  pose)

(defun voxel-pose-rest! (pose model)
  "Pose de repos : chaque pièce tournée autour de son pivot par sa rotation de
repos, décalée de son OFFSET, dans le repère de son parent. Renvoie POSE."
  (voxel-pose-evaluate! pose model nil 0f0))

(defun voxel-model-bounds (model pose)
  "Boîte englobante des pièces visibles (leurs boîtes entières, pleines ou non)
dans le repère du modèle, selon POSE : min-x min-y min-z max-x max-y max-z.
Une boîte vide autour de l'origine sans pièce."
  (let ((min-x most-positive-single-float) (min-y most-positive-single-float)
        (min-z most-positive-single-float) (max-x most-negative-single-float)
        (max-y most-negative-single-float) (max-z most-negative-single-float))
    (loop for part across (voxel-model-parts model)
          for i from 0
          when (voxel-part-visible-p part)
            do (let ((m (voxel-pose-matrix pose i)))
                 (dolist (cx (list 0f0 (float (voxel-part-width part) 1f0)))
                   (dolist (cy (list 0f0 (float (voxel-part-height part) 1f0)))
                     (dolist (cz (list 0f0 (float (voxel-part-depth part) 1f0)))
                       (multiple-value-bind (x y z) (mat4-transform-point m cx cy cz)
                         (setf min-x (min min-x x) min-y (min min-y y) min-z (min min-z z)
                               max-x (max max-x x) max-y (max max-y y) max-z (max max-z z))))))))
    (if (> min-x max-x)
        (values 0f0 0f0 0f0 0f0 0f0 0f0)
        (values min-x min-y min-z max-x max-y max-z))))

;;; Rendu : maillages des chunks sur le GPU

(defclass voxel-part-meshes ()
  ((part :initarg :part :reader meshes-part)
   (meshes :initarg :meshes :reader meshes-vector :type simple-vector
           :documentation "Un maillage par chunk, NIL pour un chunk vide."))
  (:documentation "Les maillages d'une pièce."))

(defclass voxel-renderer ()
  ((builder :initform (make-mesh-builder +voxel-chunk-max-quads+) :reader renderer-builder)
   (entries :initform (make-array 0 :adjustable t :fill-pointer 0) :reader renderer-entries)
   (matrix :initform (make-mat4) :reader renderer-matrix))
  (:documentation "Maillages GPU d'un modèle, chunk par chunk. Thread principal."))

(defun make-voxel-renderer ()
  (make-instance 'voxel-renderer))

(defun unload-part-meshes (entry)
  (let ((meshes (meshes-vector entry)))
    (dotimes (i (length meshes))
      (when (aref meshes i)
        (unload-mesh (aref meshes i))
        (setf (aref meshes i) nil)))))

(defun unload-voxel-renderer (renderer)
  "Libère tous les maillages de RENDERER."
  (let ((entries (renderer-entries renderer)))
    (map nil #'unload-part-meshes entries)
    (setf (fill-pointer entries) 0))
  renderer)

(defun voxel-renderer-sync (renderer model &optional (max-chunks most-positive-fixnum))
  "Refait les maillages des chunks sales de MODEL, au plus MAX-CHUNKS (les autres
restent sales pour l'image suivante). Suit l'ajout, le retrait ou le
remplacement de pièces. Renvoie le nombre de chunks refaits."
  (let ((entries (renderer-entries renderer))
        (parts (voxel-model-parts model))
        (builder (renderer-builder renderer))
        (palette (voxel-model-palette model))
        (rebuilt 0))
    ;; Pièces changées : nouvelle entrée, tout à refaire.
    (dotimes (i (length parts))
      (let ((part (aref parts i)))
        (unless (and (< i (length entries)) (eq part (meshes-part (aref entries i))))
          (let ((entry (make-instance 'voxel-part-meshes
                                      :part part
                                      :meshes (make-array (length (voxel-part-dirty part))
                                                          :initial-element nil))))
            (voxel-part-mark-all-dirty part)
            (if (< i (length entries))
                (progn (unload-part-meshes (aref entries i))
                       (setf (aref entries i) entry))
                (vector-push-extend entry entries))))))
    (loop while (> (length entries) (length parts))
          do (unload-part-meshes (vector-pop entries)))
    ;; Chunks sales.
    (loop for entry across entries
          for part = (meshes-part entry)
          for dirty = (voxel-part-dirty part)
          for meshes = (meshes-vector entry)
          do (multiple-value-bind (cw ch) (voxel-part-chunk-counts part)
               (loop for chunk = (position 1 dirty)
                     while (and chunk (< rebuilt max-chunks))
                     do (let ((cx (mod chunk cw))
                              (cy (mod (floor chunk cw) ch))
                              (cz (floor chunk (* cw ch))))
                          (setf (sbit dirty chunk) 0)
                          (incf rebuilt)
                          (when (aref meshes chunk)
                            (unload-mesh (aref meshes chunk))
                            (setf (aref meshes chunk) nil))
                          (when (plusp (voxel-part-build-chunk builder part palette cx cy cz))
                            (setf (aref meshes chunk) (load-mesh builder)))))))
    rebuilt))

(defun draw-voxel-model (shader renderer pose &optional root)
  "Dessine les pièces visibles du modèle de RENDERER (après VOXEL-RENDERER-SYNC),
placées par POSE puis par la matrice ROOT (NIL : le modèle est déjà dans le
monde). Après USE-FLAT-SHADER ou USE-PS1-SHADER."
  (let ((entries (renderer-entries renderer))
        (matrix (renderer-matrix renderer))
        (white (white-texture)))
    (dotimes (i (min (length entries) (length (voxel-pose-matrices pose))))
      (let ((entry (aref entries i)))
        (when (voxel-part-visible-p (meshes-part entry))
          (let ((part-matrix (voxel-pose-matrix pose i)))
            (if root
                (mat4-mul! matrix root part-matrix)
                (replace matrix part-matrix))
            (loop for mesh across (the simple-vector (meshes-vector entry))
                  when mesh do (draw-mesh shader mesh white matrix))))))))

(defun draw-voxel-part (shader renderer pose index &optional root)
  "Dessine la seule pièce INDEX du modèle de RENDERER (même si elle est cachée),
comme DRAW-VOXEL-MODEL : pour isoler une pièce dans un éditeur."
  (let ((entries (renderer-entries renderer))
        (matrix (renderer-matrix renderer)))
    (when (and (< -1 index (length entries)) (< index (length (voxel-pose-matrices pose))))
      (let ((part-matrix (voxel-pose-matrix pose index)))
        (if root
            (mat4-mul! matrix root part-matrix)
            (replace matrix part-matrix))
        (loop for mesh across (the simple-vector (meshes-vector (aref entries index)))
              when mesh do (draw-mesh shader mesh (white-texture) matrix))))))

;;; Rayon dans une pièce

(defun voxel-part-raycast (part ox oy oz dx dy dz max-distance)
  "Premier voxel plein de PART sur le rayon d'origine (OX OY OZ) et de direction
(DX DY DZ) (de longueur 1), dans le repère de la pièce, à moins de MAX-DISTANCE.
Renvoie : touché ? distance x y z et la normale nx ny nz de la face d'entrée
(nulle si l'origine est dans le voxel). Parcours DDA sans allocation."
  (declare (type single-float ox oy oz dx dy dz max-distance) (optimize speed))
  (let ((w (voxel-part-width part)) (h (voxel-part-height part)) (d (voxel-part-depth part))
        (t0 0f0) (t1 max-distance) (axis -1))
    (declare (type fixnum w h d axis) (type single-float t0 t1))
    ;; Entrée et sortie de la boîte (méthode des plaques).
    (macrolet ((slab (a o dir size)
                 `(if (< (abs ,dir) 1f-12)
                      (unless (<= 0f0 ,o (float ,size 1f0))
                        (return-from voxel-part-raycast (values nil 0f0 0 0 0 0 0 0)))
                      (let* ((ta (/ (- ,o) ,dir))
                             (tb (/ (- (float ,size 1f0) ,o) ,dir))
                             (near (min ta tb)) (far (max ta tb)))
                        (when (> near t0) (setf t0 near axis ,a))
                        (when (< far t1) (setf t1 far))))))
      (slab 0 ox dx w) (slab 1 oy dy h) (slab 2 oz dz d))
    (when (> t0 t1)
      (return-from voxel-part-raycast (values nil 0f0 0 0 0 0 0 0)))
    (flet ((cell (o dir size)
             (declare (type single-float o dir) (type fixnum size))
             (max 0 (min (1- size) (the fixnum (floor (+ o (* dir t0))))))))
      (let* ((ix (cell ox dx w)) (iy (cell oy dy h)) (iz (cell oz dz d))
             (sx (if (> dx 0f0) 1 -1)) (sy (if (> dy 0f0) 1 -1)) (sz (if (> dz 0f0) 1 -1))
             (inf most-positive-single-float)
             (nx (if (= axis 0) (- sx) 0)) (ny (if (= axis 1) (- sy) 0)) (nz (if (= axis 2) (- sz) 0))
             (distance t0))
        (declare (type fixnum ix iy iz sx sy sz nx ny nz) (type single-float distance))
        (flet ((next (i o dir step)
                 (declare (type fixnum i step) (type single-float o dir))
                 (if (< (abs dir) 1f-12)
                     inf
                     (/ (- (float (if (= step 1) (1+ i) i) 1f0) o) dir)))
               (delta (dir) (declare (type single-float dir))
                 (if (< (abs dir) 1f-12) inf (abs (/ 1f0 dir)))))
          (let ((tx (next ix ox dx sx)) (ty (next iy oy dy sy)) (tz (next iz oz dz sz))
                (ddx (delta dx)) (ddy (delta dy)) (ddz (delta dz)))
            (declare (type single-float tx ty tz ddx ddy ddz))
            (loop
              (unless (zerop (the fixnum (voxel-part-voxel part ix iy iz)))
                (return (values t distance ix iy iz nx ny nz)))
              (cond ((and (<= tx ty) (<= tx tz))
                     (setf distance tx) (incf ix sx) (incf tx ddx)
                     (setf nx (- sx) ny 0 nz 0))
                    ((<= ty tz)
                     (setf distance ty) (incf iy sy) (incf ty ddy)
                     (setf nx 0 ny (- sy) nz 0))
                    (t
                     (setf distance tz) (incf iz sz) (incf tz ddz)
                     (setf nx 0 ny 0 nz (- sz))))
              (when (or (> distance t1) (not (voxel-part-in-bounds-p part ix iy iz)))
                (return (values nil 0f0 0 0 0 0 0 0))))))))))
