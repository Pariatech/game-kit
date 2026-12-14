(in-package #:game-kit)

;;; Modèles glTF 2.0 (.glb, ou .gltf avec ses tampons en fichiers ou en data:)
;;; : lecture, pose animée, dessin.
;;;
;;; READ-GLTF lit le fichier en mémoire, sans GPU (testable sans fenêtre) : un
;;; GLTF-SCENE (nœuds, maillages, matières, images, animations).
;;; LOAD-GLTF-MODEL en fait des maillages et des textures sur le GPU ;
;;; GLTF-POSE-EVALUATE! pose les nœuds à un temps d'une animation, sans
;;; allocation ; DRAW-GLTF-MODEL dessine, avec le shader PS1 ou propre.
;;;
;;; Pris en charge : triangles (indexés ou non), POSITION, NORMAL, TEXCOORD_0,
;;; COLOR_0 ; couleur de base (facteur et texture, filtrée au plus proche) ;
;;; hiérarchie des nœuds (translation, rotation, échelle, ou matrice) ;
;;; animations de translation, rotation et échelle en LINEAR, STEP et
;;; CUBICSPLINE. Ignorés : peau (skinning), morphes, caméras, lumières,
;;; matières PBR au-delà de la couleur de base. La boucle d'une animation vient
;;; de ses « extras » (loop, écrit par voxelite), vraie par défaut.
;;; Repère : celui de glTF (Y en haut, main droite, mètres), le même que game-kit.

;;; Données lues

(defclass gltf-primitive ()
  ((positions :initarg :positions :reader gltf-primitive-positions
              :documentation "x y z par sommet, (simple-array single-float (*)).")
   (normals :initarg :normals :initform nil :reader gltf-primitive-normals)
   (uvs :initarg :uvs :initform nil :reader gltf-primitive-uvs)
   (colors :initarg :colors :initform nil :reader gltf-primitive-colors
           :documentation "r g b a par sommet, ou NIL.")
   (indices :initarg :indices :reader gltf-primitive-indices
            :documentation "Trois par triangle, (simple-array fixnum (*)).")
   (material :initarg :material :initform nil :reader gltf-primitive-material))
  (:documentation "Un morceau de maillage en triangles, d'une seule matière."))

(defun gltf-primitive-vertex-count (primitive)
  (floor (length (gltf-primitive-positions primitive)) 3))

(defclass gltf-material ()
  ((name :initarg :name :initform "" :reader gltf-material-name)
   (color :initarg :color :initform '(1 1 1 1) :reader gltf-material-color
          :documentation "Facteur de couleur de base (r g b a).")
   (image :initarg :image :initform nil :reader gltf-material-image
          :documentation "Numéro de l'image de la texture de base, ou NIL.")))

(defclass gltf-image ()
  ((octets :initarg :octets :reader gltf-image-octets :documentation "RGBA, ligne du haut d'abord.")
   (width :initarg :width :reader gltf-image-width)
   (height :initarg :height :reader gltf-image-height)))

(defclass gltf-node ()
  ((name :initarg :name :reader gltf-node-name)
   (parent :initarg :parent :initform -1 :accessor gltf-node-parent)
   (children :initarg :children :initform '() :reader gltf-node-children)
   (mesh :initarg :mesh :initform nil :reader gltf-node-mesh)
   (translation :initarg :translation :reader gltf-node-translation
                :documentation "(simple-array single-float (3)), au repos.")
   (rotation :initarg :rotation :reader gltf-node-rotation :documentation "Quaternion, au repos.")
   (scale :initarg :scale :reader gltf-node-scale)))

(defclass gltf-channel ()
  ((node :initarg :node :reader gltf-channel-node)
   (path :initarg :path :reader gltf-channel-path :documentation ":TRANSLATION, :ROTATION ou :SCALE.")
   (interpolation :initarg :interpolation :reader gltf-channel-interpolation
                  :documentation ":LINEAR, :STEP ou :CUBICSPLINE.")
   (times :initarg :times :reader gltf-channel-times :type (simple-array single-float (*)))
   (values :initarg :values :reader gltf-channel-values :type (simple-array single-float (*))
           :documentation "Une valeur par temps (trois en CUBICSPLINE : tangente d'entrée, valeur, tangente de sortie).")))

(defclass gltf-animation ()
  ((name :initarg :name :reader gltf-animation-name)
   (duration :initarg :duration :accessor gltf-animation-duration :type single-float)
   (loop :initarg :loop :initform t :accessor gltf-animation-loop)
   (channels :initarg :channels :reader gltf-animation-channels :type simple-vector)))

(defclass gltf-scene ()
  ((nodes :initarg :nodes :reader gltf-scene-nodes :type simple-vector)
   (order :initarg :order :reader gltf-scene-order :type simple-vector
          :documentation "Numéros des nœuds, chaque parent avant ses enfants.")
   (meshes :initarg :meshes :reader gltf-scene-meshes :type simple-vector
           :documentation "Par maillage : un vecteur de GLTF-PRIMITIVE.")
   (materials :initarg :materials :reader gltf-scene-materials :type simple-vector)
   (images :initarg :images :reader gltf-scene-images :type simple-vector)
   (animations :initarg :animations :reader gltf-scene-animations :type simple-vector))
  (:documentation "Le contenu d'un fichier glTF, en mémoire."))

(defun gltf-scene-node (scene name)
  "Numéro du nœud nommé NAME, ou NIL."
  (position name (gltf-scene-nodes scene) :key #'gltf-node-name :test #'equal))

(defun gltf-scene-animation (scene name)
  "L'animation nommée NAME, ou NIL."
  (find name (gltf-scene-animations scene) :key #'gltf-animation-name :test #'equal))

(defun gltf-animation-names (scene)
  (map 'list #'gltf-animation-name (gltf-scene-animations scene)))

;;; Lecture

(define-condition gltf-error (simple-error) ()
  (:documentation "Fichier glTF illisible ou non pris en charge."))

(defun gltf-error (format &rest arguments)
  (error 'gltf-error :format-control format :format-arguments arguments))

(defun octets-u32 (octets offset)
  (logior (aref octets offset) (ash (aref octets (+ offset 1)) 8)
          (ash (aref octets (+ offset 2)) 16) (ash (aref octets (+ offset 3)) 24)))

(defun decode-base64 (string &key (start 0))
  "Les octets du texte base64 STRING (depuis START)."
  (let ((out (make-array (floor (* 3 (- (length string) start)) 4)
                         :element-type '(unsigned-byte 8) :fill-pointer 0))
        (bits 0) (count 0))
    (loop for i from start below (length string)
          for c = (char string i)
          for value = (cond ((char<= #\A c #\Z) (- (char-code c) 65))
                            ((char<= #\a c #\z) (+ 26 (- (char-code c) 97)))
                            ((char<= #\0 c #\9) (+ 52 (- (char-code c) 48)))
                            ((char= c #\+) 62)
                            ((char= c #\/) 63)
                            (t nil))
          when value
            do (setf bits (logior (ash bits 6) value))
               (incf count 6)
               (when (>= count 8)
                 (decf count 8)
                 (vector-push (ldb (byte 8 count) bits) out)
                 (setf bits (ldb (byte count 0) bits))))
    (coerce out '(simple-array (unsigned-byte 8) (*)))))

(defun read-file-octets (path)
  (with-open-file (in path :element-type '(unsigned-byte 8))
    (let ((octets (make-array (file-length in) :element-type '(unsigned-byte 8))))
      (read-sequence octets in)
      octets)))

(defun uri-octets (uri directory)
  "Les octets d'une URI de tampon ou d'image : data:…;base64,… ou un fichier
relatif à DIRECTORY."
  (if (and (> (length uri) 5) (string= "data:" uri :end2 5))
      (let ((comma (position #\, uri)))
        (unless (and comma (search ";base64" uri :end2 comma))
          (gltf-error "URI data: non base64 : ~a…" (subseq uri 0 (min 40 (length uri)))))
        (decode-base64 uri :start (1+ comma)))
      (read-file-octets (merge-pathnames (url-decode uri) directory))))

(defun url-decode (string)
  "Les %XX d'une URI relative remis en caractères (octets UTF-8)."
  (if (not (find #\% string))
      string
      (let ((octets (make-array 0 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer 0)))
        (loop with i = 0
              while (< i (length string))
              do (if (and (char= (char string i) #\%) (< (+ i 2) (length string)))
                     (progn (vector-push-extend (parse-integer string :start (1+ i) :end (+ i 3) :radix 16)
                                                octets)
                            (incf i 3))
                     (progn (loop for o across (sb-ext:string-to-octets (string (char string i))
                                                                       :external-format :utf-8)
                                  do (vector-push-extend o octets))
                            (incf i))))
        (sb-ext:octets-to-string (coerce octets '(simple-array (unsigned-byte 8) (*)))
                                 :external-format :utf-8))))

(defun read-glb (octets)
  "Le JSON (texte) et le tampon binaire (ou NIL) d'un .glb."
  (unless (and (>= (length octets) 20) (= (octets-u32 octets 0) #x46546C67))
    (gltf-error "Ce n'est pas un fichier glb."))
  (unless (= 2 (octets-u32 octets 4))
    (gltf-error "glb version ~d : seule la 2 est prise en charge." (octets-u32 octets 4)))
  (let ((json nil) (bin nil) (offset 12))
    (loop while (<= (+ offset 8) (length octets))
          do (let ((length (octets-u32 octets offset))
                   (type (octets-u32 octets (+ offset 4)))
                   (start (+ offset 8)))
               (when (> (+ start length) (length octets))
                 (gltf-error "glb tronqué."))
               (case type
                 (#x4E4F534A (setf json (sb-ext:octets-to-string octets :start start :end (+ start length)
                                                                        :external-format :utf-8)))
                 (#x004E4942 (setf bin (subseq octets start (+ start length)))))
               (setf offset (+ start length))))
    (unless json (gltf-error "glb sans JSON."))
    (values json bin)))

(defun json-get (object key &optional default)
  (multiple-value-bind (value found) (gethash key object)
    (if found value default)))

(defun json-nth (json key index)
  (let ((list (json-get json key)))
    (or (and (integerp index) (< -1 index (length list)) (nth index list))
        (gltf-error "~a ~a absent." key index))))

(defparameter *component-sizes* '((5120 . 1) (5121 . 1) (5122 . 2) (5123 . 2) (5125 . 4) (5126 . 4)))
(defparameter *type-components* '(("SCALAR" . 1) ("VEC2" . 2) ("VEC3" . 3) ("VEC4" . 4) ("MAT4" . 16)))

(defun read-component (octets offset component normalized)
  "Une composante d'un accesseur, en nombre (flottant si FLOAT ou NORMALIZED)."
  (flet ((signed (value bits) (if (logbitp (1- bits) value) (- value (ash 1 bits)) value)))
    (let ((raw (ecase component
                 ((5120 5121) (aref octets offset))
                 ((5122 5123) (logior (aref octets offset) (ash (aref octets (1+ offset)) 8)))
                 ((5125 5126) (octets-u32 octets offset)))))
      (ecase component
        (5126 (sb-kernel:make-single-float (signed raw 32)))
        (5125 raw)
        (5121 (if normalized (/ raw 255f0) raw))
        (5123 (if normalized (/ raw 65535f0) raw))
        (5120 (let ((v (signed raw 8))) (if normalized (max -1f0 (/ v 127f0)) v)))
        (5122 (let ((v (signed raw 16))) (if normalized (max -1f0 (/ v 32767f0)) v)))))))

(defun read-accessor (json buffers index &key (element-type 'single-float))
  "Les valeurs de l'accesseur INDEX, à plat, dans un tableau de ELEMENT-TYPE
(single-float ou fixnum), et leur nombre de composantes."
  (let* ((accessor (json-nth json "accessors" index))
         (count (json-get accessor "count"))
         (component (json-get accessor "componentType"))
         (size (or (cdr (assoc component *component-sizes*))
                   (gltf-error "Type de composante inconnu : ~a." component)))
         (components (or (cdr (assoc (json-get accessor "type") *type-components* :test #'string=))
                         (gltf-error "Type d'accesseur inconnu : ~a." (json-get accessor "type"))))
         (normalized (json-get accessor "normalized"))
         (out (make-array (* count components) :element-type element-type
                                               :initial-element (coerce 0 element-type))))
    (when (json-get accessor "sparse")
      (gltf-error "Accesseurs creux (sparse) non pris en charge."))
    (let ((view-index (json-get accessor "bufferView")))
      (when view-index                  ; sans vue : des zéros
        (let* ((view (json-nth json "bufferViews" view-index))
               (octets (or (aref buffers (json-get view "buffer"))
                           (gltf-error "Tampon ~a absent." (json-get view "buffer"))))
               (start (+ (json-get view "byteOffset" 0) (json-get accessor "byteOffset" 0)))
               (stride (or (json-get view "byteStride") (* size components))))
          (when (> (+ start (* stride (max 0 (1- count))) (* size components)) (length octets))
            (gltf-error "Accesseur ~a hors de son tampon." index))
          (dotimes (i count)
            (dotimes (c components)
              (setf (aref out (+ (* i components) c))
                    (coerce (read-component octets (+ start (* i stride) (* c size)) component normalized)
                            element-type)))))))
    (values out components)))

(defun decode-image-octets (octets mime)
  "Une image PNG ou JPEG en mémoire, décodée par raylib : RGBA, largeur, hauteur."
  (let ((type (cond ((search "jpeg" mime) ".jpg") ((search "jpg" mime) ".jpg") (t ".png"))))
    (cffi:with-pointer-to-vector-data (pointer octets)
      (let* ((image (raylib:load-image-from-memory type pointer (length octets)))
             (width (raylib::image-width image))
             (height (raylib::image-height image)))
        (when (or (cffi:null-pointer-p (raylib::image-data image)) (zerop width))
          (gltf-error "Image ~a illisible." type))
        (unwind-protect
             (let ((colors (raylib:load-image-colors image))
                   (rgba (make-array (* 4 width height) :element-type '(unsigned-byte 8))))
               (unwind-protect
                    (dotimes (i (length rgba) (values rgba width height))
                      (setf (aref rgba i) (cffi:mem-aref colors :uint8 i)))
                 (raylib:unload-image-colors colors)))
          (raylib:unload-image image))))))

(defun read-gltf-image (json buffers image directory)
  (let ((octets (let ((view-index (json-get image "bufferView")))
                  (if view-index
                      (let* ((view (json-nth json "bufferViews" view-index))
                             (start (json-get view "byteOffset" 0)))
                        (subseq (aref buffers (json-get view "buffer")) start
                                (+ start (json-get view "byteLength"))))
                      (uri-octets (or (json-get image "uri") (gltf-error "Image sans données.")) directory))))
        (mime (or (json-get image "mimeType") (json-get image "uri") "")))
    (multiple-value-bind (rgba width height) (decode-image-octets octets mime)
      (make-instance 'gltf-image :octets rgba :width width :height height))))

(defun floats (list n default)
  (let ((out (make-array n :element-type 'single-float)))
    (dotimes (i n out)
      (setf (aref out i) (float (or (nth i list) (nth i default)) 1f0)))))

(defun matrix-trs (list)
  "Translation, rotation et échelle d'une matrice glTF (16 nombres, par colonnes)."
  (let* ((m (floats list 16 '(1 0 0 0 0 1 0 0 0 0 1 0 0 0 0 1)))
         (sx (vec3-length (aref m 0) (aref m 1) (aref m 2)))
         (sy (vec3-length (aref m 4) (aref m 5) (aref m 6)))
         (sz (vec3-length (aref m 8) (aref m 9) (aref m 10))))
    ;; Rotation de la matrice sans échelle, en quaternion.
    (flet ((r (row col) (/ (aref m (+ (* 4 col) row)) (case col (0 sx) (1 sy) (t sz)))))
      (let* ((trace (+ (r 0 0) (r 1 1) (r 2 2)))
             (q (make-quat)))
        (cond ((> trace 0)
               (let ((s (* 2 (sqrt (+ 1 trace)))))
                 (quat-set! q (/ (- (r 2 1) (r 1 2)) s) (/ (- (r 0 2) (r 2 0)) s)
                            (/ (- (r 1 0) (r 0 1)) s) (* 0.25f0 s))))
              ((and (> (r 0 0) (r 1 1)) (> (r 0 0) (r 2 2)))
               (let ((s (* 2 (sqrt (max 1f-12 (- (+ 1 (r 0 0)) (r 1 1) (r 2 2)))))))
                 (quat-set! q (* 0.25f0 s) (/ (+ (r 0 1) (r 1 0)) s) (/ (+ (r 0 2) (r 2 0)) s)
                            (/ (- (r 2 1) (r 1 2)) s))))
              ((> (r 1 1) (r 2 2))
               (let ((s (* 2 (sqrt (max 1f-12 (- (+ 1 (r 1 1)) (r 0 0) (r 2 2)))))))
                 (quat-set! q (/ (+ (r 0 1) (r 1 0)) s) (* 0.25f0 s) (/ (+ (r 1 2) (r 2 1)) s)
                            (/ (- (r 0 2) (r 2 0)) s))))
              (t
               (let ((s (* 2 (sqrt (max 1f-12 (- (+ 1 (r 2 2)) (r 0 0) (r 1 1)))))))
                 (quat-set! q (/ (+ (r 0 2) (r 2 0)) s) (/ (+ (r 1 2) (r 2 1)) s) (* 0.25f0 s)
                            (/ (- (r 1 0) (r 0 1)) s)))))
        (values (floats (list (aref m 12) (aref m 13) (aref m 14)) 3 '(0 0 0))
                (quat-normalize! q)
                (floats (list sx sy sz) 3 '(1 1 1)))))))

(defun read-gltf-primitive (json buffers primitive)
  (let ((mode (json-get primitive "mode" 4))
        (attributes (json-get primitive "attributes")))
    (unless (= mode 4)
      (gltf-error "Primitive en mode ~a : seuls les triangles (4) sont pris en charge." mode))
    (let ((position (or (json-get attributes "POSITION") (gltf-error "Primitive sans POSITION."))))
      (flet ((attribute (name)
               (let ((index (json-get attributes name)))
                 (and index (read-accessor json buffers index)))))
        (let* ((positions (read-accessor json buffers position))
               (count (floor (length positions) 3))
               (colors (let ((index (json-get attributes "COLOR_0")))
                         (when index
                           (multiple-value-bind (values components) (read-accessor json buffers index)
                             (if (= components 4)
                                 values
                                 ;; RGB : alpha 1.
                                 (let ((rgba (make-array (* 4 count) :element-type 'single-float
                                                                     :initial-element 1f0)))
                                   (dotimes (i count rgba)
                                     (dotimes (c 3)
                                       (setf (aref rgba (+ (* 4 i) c)) (aref values (+ (* 3 i) c)))))))))))
               (indices (let ((index (json-get primitive "indices")))
                          (if index
                              (read-accessor json buffers index :element-type 'fixnum)
                              (let ((sequence (make-array count :element-type 'fixnum)))
                                (dotimes (i count sequence) (setf (aref sequence i) i)))))))
          (when (find-if (lambda (i) (>= i count)) indices)
            (gltf-error "Indice hors des sommets."))
          (make-instance 'gltf-primitive
                         :positions positions :normals (attribute "NORMAL") :uvs (attribute "TEXCOORD_0")
                         :colors colors
                         :indices (subseq indices 0 (* 3 (floor (length indices) 3)))
                         :material (json-get primitive "material")))))))

(defun read-gltf-node (node index)
  (multiple-value-bind (translation rotation scale)
      (if (json-get node "matrix")
          (matrix-trs (json-get node "matrix"))
          (values (floats (json-get node "translation") 3 '(0 0 0))
                  (quat-normalize! (floats (json-get node "rotation") 4 '(0 0 0 1)))
                  (floats (json-get node "scale") 3 '(1 1 1))))
    (make-instance 'gltf-node
                   :name (json-get node "name" (format nil "nœud ~d" index))
                   :children (json-get node "children")
                   :mesh (json-get node "mesh")
                   :translation translation :rotation rotation :scale scale)))

(defun read-gltf-animation (json buffers animation index)
  (let* ((samplers (json-get animation "samplers"))
         (channels '())
         (duration 0f0))
    (dolist (channel (json-get animation "channels"))
      (let* ((target (json-get channel "target"))
             (path (let ((name (json-get target "path")))
                     (cond ((equal name "translation") :translation)
                           ((equal name "rotation") :rotation)
                           ((equal name "scale") :scale)))))
        ;; Morphes (weights) et pointeurs d'extensions : ignorés.
        (when (and path (json-get target "node"))
          (let* ((sampler (or (nth (json-get channel "sampler") samplers) (gltf-error "Sampler absent.")))
                 (interpolation (let ((name (json-get sampler "interpolation" "LINEAR")))
                                  (cond ((equal name "STEP") :step)
                                        ((equal name "CUBICSPLINE") :cubicspline)
                                        (t :linear))))
                 (times (read-accessor json buffers (json-get sampler "input")))
                 (values (read-accessor json buffers (json-get sampler "output")))
                 (components (if (eq path :rotation) 4 3)))
            (unless (= (length values) (* (length times) components (if (eq interpolation :cubicspline) 3 1)))
              (gltf-error "Animation ~a : ~d valeurs pour ~d temps." index (length values) (length times)))
            (when (plusp (length times))
              (setf duration (max duration (aref times (1- (length times)))))
              (push (make-instance 'gltf-channel :node (json-get target "node") :path path
                                                 :interpolation interpolation :times times :values values)
                    channels))))))
    (let ((extras (json-get animation "extras")))
      (make-instance 'gltf-animation
                     :name (json-get animation "name" (format nil "animation ~d" index))
                     :duration (max duration
                                    (if (and extras (realp (json-get extras "duration")))
                                        (float (json-get extras "duration") 1f0)
                                        0f0))
                     :loop (if (and extras (nth-value 1 (gethash "loop" extras)))
                               (and (json-get extras "loop") t)
                               t)
                     :channels (coerce (nreverse channels) 'simple-vector)))))

(defun read-gltf (path)
  "Lit le fichier glTF PATH (.glb, ou .gltf et ses tampons) en GLTF-SCENE, sans
GPU. Signale GLTF-ERROR s'il est illisible ou hors de ce qui est pris en charge."
  (let* ((path (merge-pathnames path))
         (octets (read-file-octets path))
         (directory (make-pathname :name nil :type nil :defaults path)))
    (multiple-value-bind (text bin)
        (if (and (>= (length octets) 4) (= (octets-u32 octets 0) #x46546C67))
            (read-glb octets)
            (values (sb-ext:octets-to-string octets :external-format :utf-8) nil))
      (let* ((json (handler-case (yason:parse text)
                     (error (e) (gltf-error "JSON invalide : ~a" e))))
             (version (json-get (json-get json "asset" (make-hash-table :test 'equal)) "version" "")))
        (unless (and (stringp version) (plusp (length version)) (char= #\2 (char version 0)))
          (gltf-error "glTF version ~s : seule la 2 est prise en charge." version))
        (let* ((buffers (coerce (loop for buffer in (json-get json "buffers")
                                      for i from 0
                                      collect (let ((uri (json-get buffer "uri")))
                                                (cond (uri (uri-octets uri directory))
                                                      ((and (zerop i) bin) bin)
                                                      (t nil))))
                                'simple-vector))
               (nodes (coerce (loop for node in (json-get json "nodes")
                                    for i from 0
                                    collect (read-gltf-node node i))
                              'simple-vector)))
          ;; Parents, et l'ordre parent avant enfants.
          (loop for node across nodes
                for i from 0
                do (dolist (child (gltf-node-children node))
                     (unless (< -1 child (length nodes))
                       (gltf-error "Enfant ~a absent." child))
                     (unless (minusp (gltf-node-parent (aref nodes child)))
                       (gltf-error "Le nœud ~a a deux parents." child))
                     (setf (gltf-node-parent (aref nodes child)) i)))
          (let ((order '()))
            (labels ((visit (i depth)
                       (when (> depth (length nodes)) (gltf-error "Nœuds en cycle."))
                       (push i order)
                       (dolist (child (gltf-node-children (aref nodes i)))
                         (visit child (1+ depth)))))
              (dotimes (i (length nodes))
                (when (minusp (gltf-node-parent (aref nodes i)))
                  (visit i 0))))
            (unless (= (length order) (length nodes)) (gltf-error "Nœuds en cycle."))
            (make-instance
             'gltf-scene
             :nodes nodes
             :order (coerce (nreverse order) 'simple-vector)
             :meshes (coerce (loop for mesh in (json-get json "meshes")
                                   collect (coerce (loop for primitive in (json-get mesh "primitives")
                                                         collect (read-gltf-primitive json buffers primitive))
                                                   'simple-vector))
                             'simple-vector)
             :materials (coerce (loop for material in (json-get json "materials")
                                      collect (let* ((pbr (json-get material "pbrMetallicRoughness"
                                                                    (make-hash-table :test 'equal)))
                                                     (texture (json-get pbr "baseColorTexture")))
                                                (make-instance
                                                 'gltf-material
                                                 :name (json-get material "name" "")
                                                 :color (coerce (floats (json-get pbr "baseColorFactor") 4 '(1 1 1 1))
                                                                'list)
                                                 :image (and texture
                                                             (json-get (json-nth json "textures"
                                                                                 (json-get texture "index"))
                                                                       "source")))))
                                'simple-vector)
             :images (coerce (loop for image in (json-get json "images")
                                   collect (read-gltf-image json buffers image directory))
                             'simple-vector)
             :animations (coerce (loop for animation in (json-get json "animations")
                                       for i from 0
                                       collect (read-gltf-animation json buffers animation i))
                                 'simple-vector))))))))

;;; Pose

(defclass gltf-pose ()
  ((translations :reader gltf-pose-translations :type (simple-array single-float (*)))
   (rotations :reader gltf-pose-rotations :type (simple-array single-float (*)))
   (scales :reader gltf-pose-scales :type (simple-array single-float (*)))
   (matrices :reader gltf-pose-matrices :type simple-vector
             :documentation "Par nœud : repère du nœud → repère du modèle.")
   (local :initform (make-mat4) :reader gltf-pose-local)
   (a :initform (make-quat) :reader gltf-pose-a)
   (b :initform (make-quat) :reader gltf-pose-b)
   (out :initform (make-mat4) :reader gltf-pose-out :documentation "Matrice de dessin."))
  (:documentation "Translation, rotation, échelle et matrice de chaque nœud, préallouées."))

(defun make-gltf-pose (scene)
  "Une pose pour SCENE, au repos."
  (let* ((n (length (gltf-scene-nodes scene)))
         (pose (make-instance 'gltf-pose)))
    (setf (slot-value pose 'translations) (make-array (* 3 n) :element-type 'single-float)
          (slot-value pose 'rotations) (make-array (* 4 n) :element-type 'single-float)
          (slot-value pose 'scales) (make-array (* 3 n) :element-type 'single-float)
          (slot-value pose 'matrices) (let ((m (make-array n)))
                                        (dotimes (i n m) (setf (aref m i) (make-mat4)))))
    (gltf-pose-evaluate! pose scene nil 0f0)))

(defun gltf-pose-matrix (pose node)
  "Matrice du nœud NODE (numéro) : son repère → celui du modèle."
  (aref (gltf-pose-matrices pose) node))

(defun gltf-animation-time (animation time)
  "TIME ramené dans l'animation : modulo sa durée si elle boucle, sinon borné."
  (declare (type single-float time))
  (let ((duration (gltf-animation-duration animation)))
    (declare (type single-float duration))
    (cond ((<= duration 0f0) 0f0)
          ((gltf-animation-loop animation)
           (let ((wrapped (- time (* duration (ffloor time duration)))))
             (if (>= wrapped duration) 0f0 wrapped)))
          (t (max 0f0 (min time duration))))))

(defun sample-channel (pose channel time)
  "Écrit dans POSE la valeur de CHANNEL au temps TIME. Sans allocation."
  (declare (optimize speed) (type single-float time))
  (let* ((times (gltf-channel-times channel))
         (values (gltf-channel-values channel))
         (count (length times))
         (path (gltf-channel-path channel))
         (components (if (eq path :rotation) 4 3))
         (cubic (eq (gltf-channel-interpolation channel) :cubicspline))
         ;; Pas d'une clé dans VALUES, et décalage de la valeur dans ce pas.
         (stride (if cubic (* 3 components) components))
         (value-offset (if cubic components 0))
         (node (gltf-channel-node channel))
         (out (ecase path
                (:translation (gltf-pose-translations pose))
                (:rotation (gltf-pose-rotations pose))
                (:scale (gltf-pose-scales pose))))
         (base (* node components)))
    (declare (type (simple-array single-float (*)) times values out)
             (type fixnum count components stride value-offset node base))
    (flet ((copy-key (k)
             (declare (type fixnum k))
             (dotimes (c components)
               (setf (aref out (+ base c)) (aref values (+ (* k stride) value-offset c))))))
      (cond ((or (= count 1) (<= time (aref times 0))) (copy-key 0))
            ((>= time (aref times (1- count))) (copy-key (1- count)))
            (t
             (let ((k 0))
               (declare (type fixnum k))
               (loop while (and (< (+ k 2) count) (>= time (aref times (1+ k)))) do (incf k))
               (let* ((t0 (aref times k))
                      (dt (- (aref times (1+ k)) t0))
                      (s (if (> dt 0f0) (/ (- time t0) dt) 0f0)))
                 (declare (type single-float t0 dt s))
                 (ecase (gltf-channel-interpolation channel)
                   (:step (copy-key k))
                   (:linear
                    (if (eq path :rotation)
                        (let ((a (gltf-pose-a pose)) (b (gltf-pose-b pose)))
                          (dotimes (c 4)
                            (setf (aref a c) (aref values (+ (* k 4) c))
                                  (aref b c) (aref values (+ (* (1+ k) 4) c))))
                          (quat-slerp! a a b s)
                          (dotimes (c 4) (setf (aref out (+ base c)) (aref a c))))
                        (dotimes (c 3)
                          (let ((v0 (aref values (+ (* k 3) c))) (v1 (aref values (+ (* (1+ k) 3) c))))
                            (setf (aref out (+ base c)) (+ v0 (* s (- v1 v0))))))))
                   (:cubicspline
                    ;; Hermite : valeur et tangente de sortie de K, tangente
                    ;; d'entrée et valeur de K + 1.
                    (let* ((s2 (* s s)) (s3 (* s2 s))
                           (h00 (+ (* 2 s3) (* -3 s2) 1f0))
                           (h10 (* dt (+ s3 (* -2 s2) s)))
                           (h01 (+ (* -2 s3) (* 3 s2)))
                           (h11 (* dt (- s3 s2)))
                           (k0 (* k stride))
                           (k1 (* (1+ k) stride)))
                      (declare (type single-float s2 s3 h00 h10 h01 h11) (type fixnum k0 k1))
                      (dotimes (c components)
                        (setf (aref out (+ base c))
                              (+ (* h00 (aref values (+ k0 components c)))
                                 (* h10 (aref values (+ k0 (* 2 components) c)))
                                 (* h01 (aref values (+ k1 components c)))
                                 (* h11 (aref values (+ k1 c))))))
                      (when (eq path :rotation)
                        (let ((a (gltf-pose-a pose)))
                          (dotimes (c 4) (setf (aref a c) (aref out (+ base c))))
                          (quat-normalize! a)
                          (dotimes (c 4) (setf (aref out (+ base c)) (aref a c)))))))))))))))

(defun gltf-pose-evaluate! (pose scene animation time)
  "Pose les nœuds de SCENE au temps TIME (secondes) de ANIMATION (NIL : le
repos) ; le temps boucle ou est borné (GLTF-ANIMATION-TIME). Sans allocation.
Renvoie POSE."
  (declare (type single-float time))
  (let ((nodes (gltf-scene-nodes scene))
        (translations (gltf-pose-translations pose))
        (rotations (gltf-pose-rotations pose))
        (scales (gltf-pose-scales pose))
        (a (gltf-pose-a pose)))
    (declare (type simple-vector nodes)
             (type (simple-array single-float (*)) translations rotations scales))
    ;; Repos.
    (dotimes (i (length nodes))
      (let ((node (aref nodes i)))
        (replace translations (the (simple-array single-float (3)) (gltf-node-translation node)) :start1 (* 3 i))
        (replace rotations (the quat (gltf-node-rotation node)) :start1 (* 4 i))
        (replace scales (the (simple-array single-float (3)) (gltf-node-scale node)) :start1 (* 3 i))))
    ;; Canaux de l'animation.
    (when animation
      (let ((time (gltf-animation-time animation time))
            (channels (gltf-animation-channels animation)))
        (declare (type simple-vector channels))
        (dotimes (i (length channels))
          (sample-channel pose (aref channels i) time))))
    ;; Matrices, parents d'abord : M = parent × T × R × S.
    (let ((order (gltf-scene-order scene))
          (matrices (gltf-pose-matrices pose))
          (local (gltf-pose-local pose)))
      (declare (type simple-vector order matrices))
      (dotimes (k (length order))
        (let* ((i (aref order k))
               (parent (gltf-node-parent (aref nodes i)))
               (out (aref matrices i)))
          (declare (type fixnum i parent))
          (dotimes (c 4) (setf (aref a c) (aref rotations (+ (* 4 i) c))))
          (let ((m (if (minusp parent) out local)))
            (mat4-from-quat-pivot! m a 0f0 0f0 0f0
                                   (aref translations (* 3 i)) (aref translations (+ (* 3 i) 1))
                                   (aref translations (+ (* 3 i) 2)))
            ;; Échelle : les trois premières colonnes.
            (dotimes (c 3)
              (let ((s (aref scales (+ (* 3 i) c))))
                (dotimes (r 3)
                  (setf (aref m (+ (* 4 c) r)) (* s (aref m (+ (* 4 c) r))))))))
          (unless (minusp parent)
            (mat4-mul! out (aref matrices parent) local))))))
  pose)

(defun gltf-scene-bounds (scene pose)
  "Boîte englobante des sommets de SCENE posée par POSE, dans le repère du
modèle : min-x min-y min-z max-x max-y max-z. Lent : au chargement."
  (let ((lo (list most-positive-single-float most-positive-single-float most-positive-single-float))
        (hi (list most-negative-single-float most-negative-single-float most-negative-single-float)))
    (loop for node across (gltf-scene-nodes scene)
          for i from 0
          when (gltf-node-mesh node)
            do (loop for primitive across (aref (gltf-scene-meshes scene) (gltf-node-mesh node))
                     for positions = (gltf-primitive-positions primitive)
                     do (loop for k from 0 below (length positions) by 3
                              do (multiple-value-bind (x y z)
                                     (mat4-transform-point (gltf-pose-matrix pose i) (aref positions k)
                                                           (aref positions (+ k 1)) (aref positions (+ k 2)))
                                   (setf lo (mapcar #'min lo (list x y z))
                                         hi (mapcar #'max hi (list x y z)))))))
    (if (> (first lo) (first hi))
        (values 0f0 0f0 0f0 0f0 0f0 0f0)
        (values-list (append lo hi)))))

;;; Sur le GPU

(defun fill-primitive-builder (builder primitive material)
  "Les sommets et triangles de PRIMITIVE dans BUILDER (vidé d'abord) : couleur =
couleur du sommet × facteur de la matière. Sans GPU."
  (builder-reset builder)
  (let ((positions (gltf-primitive-positions primitive))
        (normals (gltf-primitive-normals primitive))
        (uvs (gltf-primitive-uvs primitive))
        (colors (gltf-primitive-colors primitive))
        (indices (gltf-primitive-indices primitive))
        (factor (if material (gltf-material-color material) '(1 1 1 1))))
    (dotimes (i (gltf-primitive-vertex-count primitive))
      (flet ((at (array k default) (if array (aref array k) default)))
        (builder-vertex builder
                        (aref positions (* 3 i)) (aref positions (+ 1 (* 3 i))) (aref positions (+ 2 (* 3 i)))
                        (at uvs (* 2 i) 0f0) (at uvs (+ 1 (* 2 i)) 0f0)
                        (* (first factor) (at colors (* 4 i) 1f0))
                        (* (second factor) (at colors (+ 1 (* 4 i)) 1f0))
                        (* (third factor) (at colors (+ 2 (* 4 i)) 1f0))
                        (at normals (* 3 i) 0f0) (at normals (+ 1 (* 3 i)) 0f0) (at normals (+ 2 (* 3 i)) 0f0))))
    (loop for k from 0 below (length indices) by 3
          do (builder-triangle builder (aref indices k) (aref indices (+ k 1)) (aref indices (+ k 2)))))
  builder)

(defun primitive-builder (primitive)
  "Un constructeur assez grand pour PRIMITIVE."
  (let ((vertices (gltf-primitive-vertex-count primitive))
        (indices (length (gltf-primitive-indices primitive))))
    (when (> vertices +max-mesh-vertices+)
      (gltf-error "~d sommets dans une primitive : ~d au plus." vertices +max-mesh-vertices+))
    (make-mesh-builder (max 1 (ceiling vertices 4) (ceiling indices 6)))))

(defclass gltf-model ()
  ((scene :initarg :scene :reader gltf-model-scene)
   (meshes :initarg :meshes :reader gltf-model-meshes :type simple-vector
           :documentation "Par maillage de la scène : un vecteur de (MESH . TEXTURE).")
   (textures :initarg :textures :reader gltf-model-textures :documentation "Ids des textures chargées."))
  (:documentation "Une scène glTF sur le GPU."))

(defun load-gltf-model (scene)
  "Maillages et textures de SCENE (un GLTF-SCENE, ou un chemin à lire) sur le
GPU. Thread principal, au chargement. Libérer avec UNLOAD-GLTF-MODEL."
  (let* ((scene (if (typep scene 'gltf-scene) scene (read-gltf scene)))
         (textures (map 'vector (lambda (image)
                                  (load-texture-rgba (gltf-image-octets image)
                                                     (gltf-image-width image) (gltf-image-height image)))
                        (gltf-scene-images scene)))
         (materials (gltf-scene-materials scene)))
    (make-instance
     'gltf-model
     :scene scene
     :textures textures
     :meshes (map 'simple-vector
                  (lambda (primitives)
                    (map 'simple-vector
                         (lambda (primitive)
                           (let* ((material (let ((m (gltf-primitive-material primitive)))
                                              (and m (< m (length materials)) (aref materials m))))
                                  (image (and material (gltf-material-image material))))
                             (cons (load-mesh (fill-primitive-builder (primitive-builder primitive)
                                                                      primitive material))
                                   (if (and image (< image (length textures)))
                                       (aref textures image)
                                       (white-texture)))))
                         primitives))
                  (gltf-scene-meshes scene)))))

(defun unload-gltf-model (model)
  (loop for primitives across (gltf-model-meshes model)
        do (loop for entry across primitives do (unload-mesh (car entry))))
  (map nil #'unload-texture-id (gltf-model-textures model))
  model)

(defun draw-gltf-model (shader model pose &optional base)
  "Dessine MODEL posé par POSE (GLTF-POSE-EVALUATE!), placé dans le monde par la
matrice BASE (NIL : à l'origine). Après USE-PS1-SHADER ou USE-FLAT-SHADER.
Sans allocation."
  (let* ((scene (gltf-model-scene model))
         (nodes (gltf-scene-nodes scene))
         (meshes (gltf-model-meshes model))
         (out (gltf-pose-out pose)))
    (declare (type simple-vector nodes meshes))
    (dotimes (i (length nodes))
      (let ((mesh (gltf-node-mesh (aref nodes i))))
        (when mesh
          (let ((matrix (gltf-pose-matrix pose i)))
            (when base
              (mat4-mul! out base matrix)
              (setf matrix out))
            (let ((primitives (aref meshes mesh)))
              (declare (type simple-vector primitives))
              (dotimes (k (length primitives))
                (let ((entry (aref primitives k)))
                  (draw-mesh shader (car entry) (cdr entry) matrix)))))))))
  model)
