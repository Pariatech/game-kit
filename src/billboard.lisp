(in-package #:game-kit)

;;; Sprites face caméra (billboards), en un seul lot par atlas.
;;;
;;; À chaque image : SPRITE-BATCH-BEGIN avec la caméra, un SPRITE-BATCH-ADD par
;;; sprite, puis SPRITE-BATCH-DRAW. Les quads s'écrivent dans un tableau Lisp
;;; préalloué, envoyé au GPU en un appel (rlUpdateVertexBuffer) puis dessiné en un
;;; appel. Les indices, toujours le même motif, sont envoyés une fois.
;;;
;;; Les sprites tournent autour de l'axe vertical seulement (cylindriques) : ils
;;; restent droits quand la caméra regarde en haut ou en bas. Le shader écarte
;;; les texels d'alpha < 0,5 en écrivant la profondeur : pas de tri nécessaire.

(defclass sprite-batch ()
  ((builder :initarg :builder :reader batch-builder)
   (mesh :initarg :mesh :reader batch-mesh)
   (right-x :initform 1f0 :accessor batch-right-x :type single-float)
   (right-z :initform 0f0 :accessor batch-right-z :type single-float)))

(defun make-sprite-batch (capacity)
  "Lot de CAPACITY sprites au plus (16 384 au plus). Thread principal."
  (let ((builder (make-mesh-builder capacity :normals nil)))
    ;; Motif d'indices pour toute la capacité, envoyé une fois.
    (dotimes (i capacity)
      (builder-quad builder 0f0 0f0 0f0 0f0 0f0 0f0 0f0 0f0 0f0 0f0 0f0 0f0
                    0f0 0f0 0f0 0f0 0f0 0f0 0f0))
    (let ((mesh (load-mesh builder :dynamic t)))
      (builder-reset builder)
      (setf (mesh-index-count mesh) 0)
      (make-instance 'sprite-batch :builder builder :mesh mesh))))

(defun unload-sprite-batch (batch)
  (unload-mesh (batch-mesh batch)))

(defun sprite-batch-begin (batch camera)
  "Vide BATCH et l'oriente face à CAMERA."
  (builder-reset (batch-builder batch))
  (multiple-value-bind (rx rz) (camera-right camera)
    (setf (batch-right-x batch) rx
          (batch-right-z batch) rz))
  batch)

(declaim (ftype (function (sprite-batch single-float single-float single-float
                           single-float single-float
                           single-float single-float single-float single-float
                           single-float single-float single-float)
                          (values))
                sprite-batch-add))
(defun sprite-batch-add (batch x y z width height u0 v0 u1 v1 r g b)
  "Ajoute un sprite debout, la base au milieu en (X Y Z), de WIDTH × HEIGHT
mètres, avec la zone (U0 V0)–(U1 V1) de l'atlas, teinté par (R G B). Pour le
retourner en miroir, échanger U0 et U1."
  (declare (optimize speed (safety 0)))
  (let* ((half (* 0.5f0 width))
         (dx (* half (batch-right-x batch)))
         (dz (* half (batch-right-z batch)))
         (top (+ y height)))
    (builder-quad (batch-builder batch)
                  (- x dx) y (- z dz)
                  (+ x dx) y (+ z dz)
                  (+ x dx) top (+ z dz)
                  (- x dx) top (- z dz)
                  u0 v0 u1 v1 r g b))
  (values))

(defun sprite-batch-count (batch)
  (floor (builder-vertex-count (batch-builder batch)) 4))

(defun sprite-batch-draw (batch shader texture)
  "Envoie les sprites de BATCH au GPU et les dessine avec la texture TEXTURE.
Après USE-PS1-SHADER. Les sprites n'ont pas de normale : la lumière les éclaire
selon la distance seulement."
  (let ((mesh (batch-mesh batch)))
    (update-mesh mesh (batch-builder batch))
    (draw-mesh shader mesh texture)))
