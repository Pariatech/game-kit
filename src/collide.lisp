(in-package #:game-kit)

;;; Collisions d'acteurs contre la grille, sans allocation.
;;;
;;; Un acteur est un cylindre vertical : centre de la base (X Y Z), rayon,
;;; hauteur. Contre la grille, on le traite comme la boîte qui l'englobe : sur
;;; des cellules cubiques, c'est exact le long des murs et à peine plus
;;; prudent aux coins. Le déplacement se résout axe par axe : bloqué sur un axe,
;;; l'acteur glisse sur l'autre.

(declaim (ftype (function (grid single-float single-float single-float single-float single-float)
                          boolean)
                grid-cylinder-blocked-p))
(defun grid-cylinder-blocked-p (grid x y z radius height)
  "Vrai si le cylindre de base (X Y Z), de rayon RADIUS et de hauteur HEIGHT,
touche une cellule pleine."
  (declare (optimize speed) (type single-float x y z radius height))
  (let ((epsilon 1f-4))
    (multiple-value-bind (x0 y0 z0)
        (grid-cell-coords grid (- x radius) (+ y epsilon) (- z radius))
      (declare (type fixnum x0 y0 z0))
      (multiple-value-bind (x1 y1 z1)
          (grid-cell-coords grid (+ x radius) (- (+ y height) epsilon) (+ z radius))
        (declare (type fixnum x1 y1 z1))
        (loop for cz of-type fixnum from z0 to z1
              do (loop for cy of-type fixnum from y0 to y1
                       do (loop for cx of-type fixnum from x0 to x1
                                when (grid-solid-p grid cx cy cz)
                                  do (return-from grid-cylinder-blocked-p t))))
        nil))))

(declaim (ftype (function (grid single-float single-float single-float single-float single-float
                                single-float single-float)
                          (values single-float single-float boolean &optional))
                grid-move-cylinder))
(defun grid-move-cylinder (grid x y z radius height dx dz)
  "Déplace le cylindre de base (X Y Z) de (DX, DZ) à l'horizontale, axe par axe :
un axe bloqué par une cellule pleine est annulé, l'autre passe (glissement le
long des murs). Renvoie le nouveau X, le nouveau Z, et vrai si un axe a été
bloqué. Un pas plus long que le rayon peut traverser un mur mince : découper
les grands déplacements."
  (declare (optimize speed) (type single-float x y z radius height dx dz))
  (let ((blocked nil))
    (if (grid-cylinder-blocked-p grid (+ x dx) y z radius height)
        (setf blocked t)
        (incf x dx))
    (if (grid-cylinder-blocked-p grid x y (+ z dz) radius height)
        (setf blocked t)
        (incf z dz))
    (values x z blocked)))

;;; Acteur avec gravité

(declaim (ftype (function (grid single-float single-float single-float single-float)
                          (values single-float &optional))
                grid-support-height))
(defun grid-support-height (grid x y z radius)
  "Hauteur du sol qui porte un cylindre de rayon RADIUS posé en (X Z), cherché
sous Y : le plus haut des sols sous son centre (rampes comprises) et sous les
coins de son empreinte (dessus des cellules pleines seulement : sur un
escalier, seul le centre compte). Ainsi un acteur reste porté tant qu'un bout
de lui touche une estrade, et ne descend pas le long de son bord."
  (declare (optimize speed) (type single-float x y z radius))
  (let ((r (* 0.99f0 radius)))
    (max (grid-floor-height grid x y z)
         (grid-floor-height grid (- x r) y (- z r) 2 nil)
         (grid-floor-height grid (+ x r) y (- z r) 2 nil)
         (grid-floor-height grid (- x r) y (+ z r) 2 nil)
         (grid-floor-height grid (+ x r) y (+ z r) 2 nil))))

(defparameter *gravity* 18f0 "Accélération de la pesanteur, en m/s².")
(defparameter *step-height* 0.7f0
  "Hauteur qu'un acteur franchit sans sauter (marche, haut d'un escalier), et
qu'il redescend sans décoller (descente d'escalier).")

(declaim (ftype (function (grid single-float single-float single-float single-float
                                single-float single-float single-float single-float single-float
                                t)
                          (values single-float single-float single-float single-float boolean boolean
                                  &optional))
                grid-move-actor))
(defun grid-move-actor (grid x y z vy radius height dx dz dt on-ground)
  "Un pas d'un acteur (cylindre de base X Y Z, vitesse verticale VY) : déplacement
horizontal (DX, DZ) axe par axe, en montant au besoin une marche de
*STEP-HEIGHT* au plus ; puis pesanteur sur DT secondes, atterrissage sur le sol
(GRID-SUPPORT-HEIGHT : dessus des cellules pleines sous son empreinte, rampe
d'escalier sous son centre) et tête
contre le plafond. ON-GROUND (état précédent) colle l'acteur au sol quand il
descend une marche. Pour sauter, donner une VY positive. Renvoie X Y Z VY, vrai
s'il est au sol, et vrai si un axe horizontal a été bloqué. Sans allocation."
  (declare (optimize speed)
           (type single-float x y z vy radius height dx dz dt))
  (let ((step *step-height*) (blocked nil))
    (declare (type single-float step))
    ;; Horizontal, axe par axe ; bloqué, on essaie une marche plus haut.
    (flet ((try (nx nz)
             (declare (type single-float nx nz))
             (cond ((not (grid-cylinder-blocked-p grid nx y nz radius height))
                    (setf x nx z nz))
                   ((and on-ground
                         (not (grid-cylinder-blocked-p grid nx (+ y step) nz radius height)))
                    (let ((ground (grid-support-height grid nx (+ y step) nz radius)))
                      (declare (type single-float ground))
                      (setf x nx z nz y (max y (min (+ y step) ground)))))
                   (t (setf blocked t)))))
      (try (+ x dx) z)
      (try x (+ z dz)))
    ;; Vertical.
    (let* ((vy (- vy (* (the single-float *gravity*) dt)))
           (new-y (+ y (* vy dt)))
           (ground (grid-support-height grid x (+ (max y new-y) 0.1f0) z radius)))
      (declare (type single-float vy new-y ground))
      (cond ((and (> vy 0f0) (grid-cylinder-blocked-p grid x new-y z radius height))
             ;; Tête contre le plafond.
             (values x y z 0f0 nil blocked))
            ((<= new-y ground)
             (values x ground z 0f0 t blocked))
            ((and on-ground (<= vy 0f0) (>= ground (- y step)))
             ;; Descente d'une marche ou d'un escalier : on reste au sol.
             (values x ground z 0f0 t blocked))
            (t (values x new-y z vy nil blocked))))))
