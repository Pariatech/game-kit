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
