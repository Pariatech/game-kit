(in-package #:game-kit)

;;; ECS en structure de tableaux (SoA), sans allocation dans les boucles.
;;;
;;; Un monde (WORLD) a une capacité fixe d'entités. Une entité est un handle
;;; fixnum : index (16 bits) + génération (16 bits) << 16. Détruire une entité
;;; incrémente la génération de son index : un handle gardé ailleurs devient
;;; périmé, ENTITY-ALIVE-P le repère. +NO-ENTITY+ (-1) n'est jamais vivant.
;;;
;;; DEFINE-COMPONENT déclare des champs typés ; chaque champ devient une colonne
;;; du monde, un tableau typé de la capacité du monde, lue par un accesseur
;;; (POSITION-X world index). Chaque entité a un masque (UNSIGNED-BYTE 62) : un
;;; bit par composant (61 au plus), et le bit 61 pour « vivante ».
;;;
;;; Rechargement : les composants et les champs gardent leur numéro d'un
;;; chargement à l'autre (par nom). Redéfinir un composant (un champ en plus, un
;;; type changé) refait les colonnes de tous les mondes vivants, en gardant les
;;; valeurs qui tiennent dans le nouveau type.

(defconstant +no-entity+ -1 "Handle d'aucune entité.")
(defconstant +max-components+ 61)
(defconstant +alive-bit+ 61
  "Bit « vivante » du masque. Les masques tiennent dans un fixnum (62 bits) :
SBCL compile mal un LOAD-TIME-VALUE déclaré (UNSIGNED-BYTE 64) par COMPILE-FILE
(la requête ne trouvait plus rien), et un fixnum reste sans allocation.")
(deftype entity-mask () '(unsigned-byte 62))

(defstruct (component-field (:constructor %make-component-field))
  (id 0 :type fixnum)
  (component nil :type symbol)
  (name nil :type symbol)
  (type t)
  (initform nil)
  (options nil :type list))

(defstruct (component-info (:constructor %make-component-info))
  (name nil :type symbol)
  (id 0 :type fixnum)
  (fields '() :type list))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defvar *components* (make-hash-table :test 'eq)
    "Composants déclarés, par nom : COMPONENT-INFO.")
  (defvar *component-fields* (make-array 0 :adjustable t :fill-pointer t)
    "Champs de tous les composants, par numéro : COMPONENT-FIELD.")
  (defvar *component-count* 0 "Numéros de composant attribués.")
  (defvar *worlds* '() "Pointeurs faibles vers les mondes vivants, pour les refaire au rechargement."))

(defclass world ()
  ((capacity :initarg :capacity :reader world-capacity :type fixnum)
   (masks :initarg :masks :reader world-masks :type (simple-array entity-mask (*)))
   (generations :initarg :generations :reader world-generations
                :type (simple-array (unsigned-byte 16) (*)))
   (free :initarg :free :reader world-free :type (simple-array fixnum (*)))
   (free-count :initform 0 :accessor world-free-count :type fixnum)
   (high-water :initform 0 :accessor world-high-water :type fixnum
               :documentation "Index jamais utilisés à partir d'ici.")
   (count :initform 0 :accessor world-entity-count :type fixnum)
   (columns :initform (vector) :accessor world-columns :type simple-vector))
  (:documentation "Entités et colonnes de composants. Voir le début de ecs.lisp."))

(defun column-type (field)
  `(simple-array ,(component-field-type field) (*)))

(defun make-column (field capacity &optional old)
  "Colonne neuve pour FIELD, à l'initform ; les valeurs de OLD qui tiennent dans
le type y sont recopiées."
  (let* ((type (component-field-type field))
         (initform (component-field-initform field))
         (column (if (typep initform type)
                     (make-array capacity :element-type type :initial-element initform)
                     (make-array capacity :element-type type))))
    (when old
      (dotimes (i (min capacity (length old)))
        (let ((value (aref old i)))
          (when (typep value type)
            (setf (aref column i) value)))))
    column))

(defun world-ensure-columns (world)
  "Une colonne par champ déclaré, du bon type : refait celles qui manquent ou dont
le type a changé (valeurs gardées si elles tiennent)."
  (let* ((fields *component-fields*)
         (old (world-columns world))
         (columns (make-array (length fields) :initial-element nil)))
    (replace columns old)
    (loop for field across fields
          for id = (component-field-id field)
          for column = (aref columns id)
          unless (and column
                      (equal (array-element-type column)
                             (upgraded-array-element-type (component-field-type field))))
            do (setf (aref columns id) (make-column field (world-capacity world) column)))
    (setf (world-columns world) columns)
    world))

(defun make-world (&key (capacity 4096))
  "Monde vide de CAPACITY entités au plus (65 536 au plus)."
  (assert (<= 1 capacity 65536) (capacity))
  (let ((world (make-instance 'world
                              :capacity capacity
                              :masks (make-array capacity :element-type 'entity-mask
                                                          :initial-element 0)
                              :generations (make-array capacity :element-type '(unsigned-byte 16)
                                                                :initial-element 0)
                              :free (make-array capacity :element-type 'fixnum
                                                         :initial-element 0))))
    (world-ensure-columns world)
    (setf *worlds* (cons (sb-ext:make-weak-pointer world)
                         (remove-if-not #'sb-ext:weak-pointer-value *worlds*)))
    world))

(defun world-clear (world)
  "Détruit toutes les entités (les handles existants deviennent périmés)."
  (let ((masks (world-masks world)) (generations (world-generations world)))
    (dotimes (i (world-high-water world))
      (unless (zerop (aref masks i))
        (setf (aref masks i) 0
              (aref generations i) (logand #xffff (1+ (aref generations i)))))))
  (setf (world-free-count world) 0
        (world-high-water world) 0
        (world-entity-count world) 0)
  world)

;;; Déclaration

(defun register-component (name field-specs)
  "Déclare (ou redéclare) le composant NAME. FIELD-SPECS : liste de
(champ type initform options). Garde les numéros déjà attribués ; refait les
colonnes des mondes vivants. Renvoie le COMPONENT-INFO."
  (let ((info (or (gethash name *components*)
                  (progn
                    (assert (< *component-count* +max-components+) ()
                            "Plus de ~d composants." +max-components+)
                    (setf (gethash name *components*)
                          (%make-component-info :name name :id (1- (incf *component-count*))))))))
    (setf (component-info-fields info)
          (loop for (field-name type initform options) in field-specs
                for existing = (find field-name (component-info-fields info)
                                     :key #'component-field-name)
                collect (let ((field (or existing
                                         (let ((new (%make-component-field
                                                     :id (fill-pointer *component-fields*)
                                                     :component name :name field-name)))
                                           (vector-push-extend new *component-fields*)
                                           new))))
                          (setf (component-field-type field) type
                                (component-field-initform field) initform
                                (component-field-options field) options)
                          field)))
    (dolist (pointer *worlds*)
      (let ((world (sb-ext:weak-pointer-value pointer)))
        (when world (world-ensure-columns world))))
    info))

(defun component-id (name)
  (let ((info (gethash name *components*)))
    (unless info (error "Composant inconnu : ~s." name))
    (component-info-id info)))

(defun field-column-id (component field)
  "Numéro de colonne du champ FIELD du composant COMPONENT."
  (let ((found (find field (component-info-fields
                            (or (gethash component *components*)
                                (error "Composant inconnu : ~s." component)))
                     :key #'component-field-name)))
    (unless found (error "Champ inconnu : ~s de ~s." field component))
    (component-field-id found)))

(defun components-mask (names)
  "Masque des composants NAMES, plus le bit « vivante »."
  (let ((mask (ash 1 +alive-bit+)))
    (dolist (name names mask)
      (setf mask (logior mask (ash 1 (component-id name)))))))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun default-initform (type)
    "Valeur par défaut d'un champ de TYPE : 0 du bon type, ou NIL."
    (cond ((subtypep type 'single-float) 0f0)
          ((subtypep type 'double-float) 0d0)
          ((subtypep type 'integer) 0)
          (t nil))))

(defmacro define-component (name &body fields)
  "Déclare le composant NAME, avec une docstring en option avant les champs. Chaque champ : (CHAMP &key (type 'single-float)
initform replicate quantize). Définit l'accesseur (NAME-CHAMP world index) et
son SETF, en ligne. Redéfinir le composant refait les colonnes des mondes
vivants ; recompiler ensuite le code qui l'utilise (game_reload le fait)."
  (when (stringp (first fields)) (pop fields))
  (let ((specs (loop for field in fields
                     collect (destructuring-bind (field-name &key (type 'single-float)
                                                               (initform (default-initform type))
                                                    &allow-other-keys)
                                 (if (listp field) field (list field))
                               (list field-name type initform
                                     (if (listp field) (cdr field) '()))))))
    `(progn
       (eval-when (:compile-toplevel :load-toplevel :execute)
         (register-component ',name
                             (list ,@(loop for (field-name type initform options) in specs
                                           collect `(list ',field-name ',type ,initform
                                                          ',options)))))
       ,@(loop for (field-name type) in specs
               for accessor = (intern (format nil "~a-~a" (symbol-name name) (symbol-name field-name))
                                      (symbol-package name))
               for column = `(the (simple-array ,type (*))
                                  (svref (the simple-vector (world-columns world))
                                         (load-time-value (field-column-id ',name ',field-name)
                                                          t)))
               append `((declaim (inline ,accessor (setf ,accessor)))
                        (defun ,accessor (world index)
                          (declare (type fixnum index))
                          (aref ,column index))
                        (defun (setf ,accessor) (value world index)
                          (declare (type fixnum index))
                          (setf (aref ,column index) value))))
       ',name)))

;;; Entités

(declaim (inline entity-index entity-generation))
(defun entity-index (handle)
  (declare (type fixnum handle))
  (logand handle #xffff))

(defun entity-generation (handle)
  (declare (type fixnum handle))
  (logand (ash handle -16) #xffff))

(declaim (inline entity-handle))
(defun entity-handle (world index)
  "Handle de l'entité qui occupe INDEX."
  (declare (type fixnum index))
  (logior index (ash (aref (the (simple-array (unsigned-byte 16) (*)) (world-generations world))
                           index)
                     16)))

(defun entity-alive-p (world handle)
  "Vrai si HANDLE désigne une entité vivante (pas périmée)."
  (declare (type fixnum handle))
  (and (>= handle 0)
       (let ((index (entity-index handle)))
         (and (< index (the fixnum (world-high-water world)))
              (logbitp +alive-bit+ (aref (the (simple-array entity-mask (*)) (world-masks world))
                                         index))
              (= (entity-generation handle)
                 (aref (the (simple-array (unsigned-byte 16) (*)) (world-generations world)) index))))))

(defun spawn-entity (world)
  "Crée une entité sans composant ; renvoie son handle. Erreur si le monde est plein."
  (let ((index (cond ((plusp (world-free-count world))
                      (aref (world-free world) (decf (world-free-count world))))
                     ((< (world-high-water world) (world-capacity world))
                      (1- (incf (world-high-water world))))
                     (t (error "Monde plein : ~d entités." (world-capacity world))))))
    (setf (aref (world-masks world) index) (ash 1 +alive-bit+))
    (incf (world-entity-count world))
    (entity-handle world index)))

(defun despawn-entity (world handle)
  "Détruit l'entité HANDLE ; ses handles deviennent périmés. Sans effet si elle
est déjà détruite."
  (when (entity-alive-p world handle)
    (let ((index (entity-index handle)))
      (setf (aref (world-masks world) index) 0
            (aref (world-generations world) index)
            (logand #xffff (1+ (aref (world-generations world) index)))
            (aref (world-free world) (world-free-count world)) index)
      (incf (world-free-count world))
      (decf (world-entity-count world))))
  nil)

(defun add-component (world handle name)
  "Ajoute le composant NAME à l'entité HANDLE, champs à leur initform. Renvoie
l'index de l'entité, pour remplir les champs."
  (assert (entity-alive-p world handle) (handle) "Entité périmée : ~d." handle)
  (let* ((info (or (gethash name *components*) (error "Composant inconnu : ~s." name)))
         (index (entity-index handle))
         (columns (world-columns world)))
    (dolist (field (component-info-fields info))
      (let ((initform (component-field-initform field))
            (column (svref columns (component-field-id field))))
        (when (typep initform (array-element-type column))
          (setf (aref column index) initform))))
    (setf (aref (world-masks world) index)
          (logior (aref (world-masks world) index) (ash 1 (component-info-id info))))
    index))

(defun remove-component (world handle name)
  (when (entity-alive-p world handle)
    (let ((index (entity-index handle)))
      (setf (aref (world-masks world) index)
            (logandc2 (aref (world-masks world) index) (ash 1 (component-id name)))))))

(defun has-component-p (world index name)
  "Vrai si l'entité vivante d'index INDEX a le composant NAME."
  (logbitp (component-id name) (aref (world-masks world) index)))

(defmacro do-entities ((index world &key with) &body body)
  "Exécute BODY pour chaque entité vivante qui a tous les composants WITH (liste
de noms, non évaluée), INDEX lié à son index. Sans allocation."
  (let ((w (gensym "WORLD")) (masks (gensym "MASKS")) (mask (gensym "MASK")))
    `(let* ((,w ,world)
            (,masks (world-masks ,w))
            (,mask (load-time-value (components-mask ',with))))
       (declare (type (simple-array entity-mask (*)) ,masks)
                (type entity-mask ,mask))
       (dotimes (,index (the fixnum (world-high-water ,w)))
         (declare (type fixnum ,index))
         (when (= ,mask (logand ,mask (aref ,masks ,index)))
           ,@body)))))
