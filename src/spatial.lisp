(in-package #:game-kit)

;;; Hachage spatial préalloué : des éléments (des entiers : index d'entités) rangés
;;; par case d'une grille 2D (X, Z) de cases carrées, pour trouver les voisins sans
;;; tout parcourir. On le vide et on le remplit à chaque tick ; ni l'un ni
;;; l'autre n'alloue. Hors de la zone couverte, un point compte dans la case du
;;; bord la plus proche.

(deftype fixnum-array () '(simple-array fixnum (*)))

(defclass spatial-hash ()
  ((cell-size :initarg :cell-size :reader spatial-hash-cell-size :type single-float)
   (columns :initarg :columns :reader spatial-hash-columns :type fixnum)
   (rows :initarg :rows :reader spatial-hash-rows :type fixnum)
   (origin-x :initarg :origin-x :reader spatial-hash-origin-x :type single-float)
   (origin-z :initarg :origin-z :reader spatial-hash-origin-z :type single-float)
   ;; Premier élément de chaque case (-1 : vide), puis chaînage par élément.
   (heads :initarg :heads :reader spatial-hash-heads :type fixnum-array)
   (next :initarg :next :reader spatial-hash-next :type fixnum-array)
   (items :initarg :items :reader spatial-hash-items :type fixnum-array)
   (count :initform 0 :accessor spatial-hash-count :type fixnum))
  (:documentation "Voir le début de spatial.lisp."))

(defun make-spatial-hash (width depth cell-size capacity &key (origin-x 0f0) (origin-z 0f0))
  "Hachage couvrant WIDTH × DEPTH mètres depuis (ORIGIN-X ORIGIN-Z), en cases de
CELL-SIZE mètres, pour CAPACITY éléments au plus."
  (let ((columns (max 1 (ceiling width cell-size)))
        (rows (max 1 (ceiling depth cell-size))))
    (make-instance 'spatial-hash
                   :cell-size (float cell-size 1f0)
                   :columns columns :rows rows
                   :origin-x (float origin-x 1f0) :origin-z (float origin-z 1f0)
                   :heads (make-array (* columns rows) :element-type 'fixnum :initial-element -1)
                   :next (make-array capacity :element-type 'fixnum :initial-element -1)
                   :items (make-array capacity :element-type 'fixnum :initial-element 0))))

(defun spatial-hash-clear (hash)
  (fill (the fixnum-array (spatial-hash-heads hash)) -1)
  (setf (spatial-hash-count hash) 0)
  hash)

(declaim (inline %spatial-cell))
(defun %spatial-cell (hash x z)
  "Case (colonne, rangée) du point (X Z), bornée à la zone couverte."
  (declare (type single-float x z))
  (let ((size (spatial-hash-cell-size hash)))
    (declare (type single-float size))
    (flet ((clamp (value limit)
             (declare (type single-float value) (type fixnum limit))
             (max 0 (min (1- limit) (the fixnum (values (floor (the (single-float -1f9 1f9) value))))))))
      (values (clamp (/ (- x (the single-float (spatial-hash-origin-x hash))) size)
                     (spatial-hash-columns hash))
              (clamp (/ (- z (the single-float (spatial-hash-origin-z hash))) size)
                     (spatial-hash-rows hash))))))

(defun spatial-hash-insert (hash item x z)
  "Range ITEM (un fixnum) au point (X Z). Erreur si le hachage est plein."
  (declare (optimize speed) (type fixnum item) (type single-float x z))
  (let ((n (spatial-hash-count hash))
        (heads (spatial-hash-heads hash))
        (next (spatial-hash-next hash)))
    (declare (type fixnum n) (type fixnum-array heads next))
    (when (>= n (length next))
      (error "Hachage spatial plein : ~d éléments." (length next)))
    (multiple-value-bind (column row) (%spatial-cell hash x z)
      (declare (type fixnum column row))
      (let ((cell (+ column (* row (the fixnum (spatial-hash-columns hash))))))
        (setf (aref (the fixnum-array (spatial-hash-items hash)) n) item
              (aref next n) (aref heads cell)
              (aref heads cell) n
              (spatial-hash-count hash) (1+ n))))
    item))

(defmacro do-spatial-hash ((item hash x z radius) &body body)
  "Exécute BODY pour chaque élément rangé dans une case que touche le carré de
demi-côté RADIUS centré en (X Z), ITEM lié à l'élément. Les éléments sont des
candidats : à l'appelant de mesurer la vraie distance. Sans allocation."
  (let ((h (gensym "HASH")) (cx (gensym "X")) (cz (gensym "Z")) (r (gensym "R"))
        (c0 (gensym)) (r0 (gensym)) (c1 (gensym)) (r1 (gensym))
        (column (gensym)) (row (gensym)) (entry (gensym)) (heads (gensym)) (next (gensym))
        (items (gensym)))
    `(let* ((,h ,hash) (,cx ,x) (,cz ,z) (,r ,radius)
            (,heads (spatial-hash-heads ,h))
            (,next (spatial-hash-next ,h))
            (,items (spatial-hash-items ,h)))
       (declare (type single-float ,cx ,cz ,r) (type fixnum-array ,heads ,next ,items))
       (multiple-value-bind (,c0 ,r0) (%spatial-cell ,h (- ,cx ,r) (- ,cz ,r))
         (declare (type fixnum ,c0 ,r0))
         (multiple-value-bind (,c1 ,r1) (%spatial-cell ,h (+ ,cx ,r) (+ ,cz ,r))
           (declare (type fixnum ,c1 ,r1))
           (loop for ,row of-type fixnum from ,r0 to ,r1
                 do (loop for ,column of-type fixnum from ,c0 to ,c1
                          do (loop for ,entry of-type fixnum
                                     = (aref ,heads (+ ,column (* ,row (the fixnum (spatial-hash-columns ,h)))))
                                       then (aref ,next ,entry)
                                   while (>= ,entry 0)
                                   do (let ((,item (aref ,items ,entry)))
                                        (declare (type fixnum ,item) (ignorable ,item))
                                        ,@body)))))))))
