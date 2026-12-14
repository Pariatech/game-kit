(in-package #:game-kit)

;;; Rendu 3D sans allocation, par rlgl.
;;;
;;; BeginMode3D, DrawMesh, DrawModel et les setters de matrice de raylib prennent
;;; des structures par valeur : CFFI passe alors par libffi et cherche le symbole
;;; C à chaque appel (docs/mesures.md). Ce module n'utilise que des fonctions
;;; rlgl à arguments scalaires ou pointeurs, liées ici d'après rlgl.h de raylib 6
;;; (cl-raylib vise raylib 5 : rlLoadShaderCode y est devenu rlLoadShaderProgram,
;;; rlLoadFramebuffer ne prend plus d'arguments, rlSetVertexAttribute prend un
;;; décalage en int).
;;;
;;; Pièces :
;;; - MESH-BUILDER : sommets et indices dans des tableaux Lisp préalloués ;
;;; - MESH : VAO, VBO et EBO sur le GPU, statique ou dynamique ;
;;; - RENDER-TARGET : framebuffer basse résolution, remis à l'échelle sur la fenêtre ;
;;; - CAMERA3D : position, lacet, tangage, matrices et cône de vue ;
;;; - LIGHT-SET : lumières ponctuelles et ambiante ;
;;; - ATLAS : texture découpée en cases ;
;;; - le shader PS1 : arrondi des sommets, éclairage par sommet, brouillard,
;;;   tramage, texture affine en option.
;;;
;;; Une image : BEGIN-3D, USE-PS1-SHADER, DRAW-MESH ou DRAW-MESH-CULLED (autant
;;; que voulu), END-3D, puis BLIT-RENDER-TARGET. Thread principal seulement, comme tout raylib.

;;; Liaisons rlgl (raylib 6)
;;;
;;; Celles qui prennent un pointeur et servent à chaque image sont INLINE : sinon
;;; le pointeur (une SAP) est mis en boîte à chaque appel, 16 octets.

(declaim (inline %rl-set-uniform %rl-update-vertex-buffer %rl-draw-vertex-array-elements))

(cffi:defcfun ("rlLoadVertexArray" %rl-load-vertex-array) :uint)
(cffi:defcfun ("rlEnableVertexArray" %rl-enable-vertex-array) :bool (vao :uint))
(cffi:defcfun ("rlDisableVertexArray" %rl-disable-vertex-array) :void)
(cffi:defcfun ("rlLoadVertexBuffer" %rl-load-vertex-buffer) :uint
  (buffer :pointer) (size :int) (dynamic :bool))
(cffi:defcfun ("rlLoadVertexBufferElement" %rl-load-vertex-buffer-element) :uint
  (buffer :pointer) (size :int) (dynamic :bool))
(cffi:defcfun ("rlUpdateVertexBuffer" %rl-update-vertex-buffer) :void
  (id :uint) (data :pointer) (size :int) (offset :int))
(cffi:defcfun ("rlSetVertexAttribute" %rl-set-vertex-attribute) :void
  (index :uint) (components :int) (type :int) (normalized :bool) (stride :int) (offset :int))
(cffi:defcfun ("rlEnableVertexAttribute" %rl-enable-vertex-attribute) :void (index :uint))
(cffi:defcfun ("rlDrawVertexArrayElements" %rl-draw-vertex-array-elements) :void
  (offset :int) (count :int) (buffer :pointer))
(cffi:defcfun ("rlUnloadVertexArray" %rl-unload-vertex-array) :void (vao :uint))
(cffi:defcfun ("rlUnloadVertexBuffer" %rl-unload-vertex-buffer) :void (vbo :uint))

(cffi:defcfun ("rlLoadShaderProgram" %rl-load-shader-program) :uint
  (vertex-code :string) (fragment-code :string))
(cffi:defcfun ("rlUnloadShaderProgram" %rl-unload-shader-program) :void (id :uint))
(cffi:defcfun ("rlGetShaderIdDefault" %rl-get-shader-id-default) :uint)
(cffi:defcfun ("rlGetLocationUniform" %rl-get-location-uniform) :int
  (id :uint) (name :string))
(cffi:defcfun ("rlEnableShader" %rl-enable-shader) :void (id :uint))
(cffi:defcfun ("rlDisableShader" %rl-disable-shader) :void)
(cffi:defcfun ("rlSetUniform" %rl-set-uniform) :void
  (location :int) (value :pointer) (type :int) (count :int))

(cffi:defcfun ("rlActiveTextureSlot" %rl-active-texture-slot) :void (slot :int))
(cffi:defcfun ("rlEnableTexture" %rl-enable-texture) :void (id :uint))
(cffi:defcfun ("rlDisableTexture" %rl-disable-texture) :void)
(cffi:defcfun ("rlLoadTexture" %rl-load-texture) :uint
  (data :pointer) (width :int) (height :int) (format :int) (mipmaps :int))
(cffi:defcfun ("rlLoadTextureDepth" %rl-load-texture-depth) :uint
  (width :int) (height :int) (render-buffer :bool))
(cffi:defcfun ("rlUnloadTexture" %rl-unload-texture) :void (id :uint))
(cffi:defcfun ("rlGetTextureIdDefault" %rl-get-texture-id-default) :uint)
(cffi:defcfun ("rlTextureParameters" %rl-texture-parameters) :void
  (id :uint) (parameter :int) (value :int))

(cffi:defcfun ("rlLoadFramebuffer" %rl-load-framebuffer) :uint)
(cffi:defcfun ("rlFramebufferAttach" %rl-framebuffer-attach) :void
  (fbo :uint) (texture :uint) (attach-type :int) (texture-type :int) (mip-level :int))
(cffi:defcfun ("rlFramebufferComplete" %rl-framebuffer-complete) :bool (fbo :uint))
(cffi:defcfun ("rlUnloadFramebuffer" %rl-unload-framebuffer) :void (fbo :uint))
(cffi:defcfun ("rlEnableFramebuffer" %rl-enable-framebuffer) :void (fbo :uint))
(cffi:defcfun ("rlDisableFramebuffer" %rl-disable-framebuffer) :void)

(cffi:defcfun ("rlViewport" %rl-viewport) :void (x :int) (y :int) (width :int) (height :int))
(cffi:defcfun ("rlClearColor" %rl-clear-color) :void (r :uint8) (g :uint8) (b :uint8) (a :uint8))
(cffi:defcfun ("rlClearScreenBuffers" %rl-clear-screen-buffers) :void)
(cffi:defcfun ("rlEnableDepthTest" %rl-enable-depth-test) :void)
(cffi:defcfun ("rlDisableDepthTest" %rl-disable-depth-test) :void)
(cffi:defcfun ("rlEnableDepthMask" %rl-enable-depth-mask) :void)
(cffi:defcfun ("rlDrawRenderBatchActive" %rl-draw-render-batch-active) :void)
(cffi:defcfun ("GetRenderWidth" %get-render-width) :int)
(cffi:defcfun ("GetRenderHeight" %get-render-height) :int)

(defconstant +rl-float+ #x1406)
(defconstant +rl-texture-mag-filter+ #x2800)
(defconstant +rl-texture-min-filter+ #x2801)
(defconstant +rl-texture-wrap-s+ #x2802)
(defconstant +rl-texture-wrap-t+ #x2803)
(defconstant +rl-filter-nearest+ #x2600)
(defconstant +rl-wrap-repeat+ #x2901)
(defconstant +rl-wrap-clamp+ #x812F)
(defconstant +rl-pixelformat-rgba8+ 7)
(defconstant +rl-attachment-color0+ 0)
(defconstant +rl-attachment-depth+ 100)
(defconstant +rl-attachment-texture2d+ 100)
(defconstant +rl-attachment-renderbuffer+ 200)
(defconstant +rl-uniform-float+ 0)
(defconstant +rl-uniform-vec2+ 1)
(defconstant +rl-uniform-vec3+ 2)
(defconstant +rl-uniform-vec4+ 3)
(defconstant +rl-uniform-int+ 4)

(defmacro with-array-pointer ((pointer array) &body body)
  "Exécute BODY avec POINTER sur les données du tableau spécialisé ARRAY,
épinglé pour que le GC ne le déplace pas. N'alloue pas."
  (let ((vector (gensym "ARRAY")))
    `(let ((,vector ,array))
       (sb-sys:with-pinned-objects (,vector)
         (let ((,pointer (sb-sys:vector-sap ,vector)))
           ,@body)))))

;;; Constructeur de maillage
;;;
;;; Format de sommet unique, entrelacé : position (3 flottants), UV (2), couleur
;;; RGB (3), normale (3), soit 11 flottants. Indices sur 16 bits
;;; (rlDrawVertexArrayElements dessine en GL_UNSIGNED_SHORT) : 65 536 sommets au
;;; plus par maillage.
;;;
;;; La normale d'un quad est calculée d'après ses coins. Un constructeur sans
;;; normales (:NORMALS NIL, les sprites) écrit une normale nulle : le shader
;;; éclaire alors le sommet sans tenir compte de la direction de la lumière.

(defconstant +vertex-floats+ 11)
(defconstant +vertex-bytes+ (* 4 +vertex-floats+))
(defconstant +max-mesh-vertices+ 65536)

(deftype vertex-array () '(simple-array single-float (*)))
(deftype index-array () '(simple-array (unsigned-byte 16) (*)))

(defclass mesh-builder ()
  ((vertices :initarg :vertices :reader builder-vertices :type vertex-array)
   (indices :initarg :indices :reader builder-indices :type index-array)
   (normals :initarg :normals :initform t :reader builder-normals-p)
   (vertex-count :initform 0 :accessor builder-vertex-count :type fixnum)
   (index-count :initform 0 :accessor builder-index-count :type fixnum))
  (:documentation "Sommets et indices en construction, dans des tableaux de
taille fixe alloués une fois."))

(defun make-mesh-builder (max-quads &key (normals t))
  "Constructeur pour MAX-QUADS quadrilatères (4 sommets et 6 indices chacun).
NORMALS NIL : normales nulles (sprites, éclairés sans direction)."
  (assert (<= (* 4 max-quads) +max-mesh-vertices+) (max-quads)
          "~d quads dépassent ~d sommets." max-quads +max-mesh-vertices+)
  (make-instance 'mesh-builder
                 :normals normals
                 :vertices (make-array (* 4 max-quads +vertex-floats+)
                                       :element-type 'single-float :initial-element 0f0)
                 :indices (make-array (* 6 max-quads) :element-type '(unsigned-byte 16)
                                                      :initial-element 0)))

(defun builder-reset (builder)
  (setf (builder-vertex-count builder) 0
        (builder-index-count builder) 0)
  builder)

(defun builder-quad-capacity (builder)
  (floor (length (builder-indices builder)) 6))

(declaim (inline %put-vertex))
(defun %put-vertex (vertices base x y z u v r g b nx ny nz)
  (declare (type vertex-array vertices) (type fixnum base)
           (type single-float x y z u v r g b nx ny nz)
           (optimize speed (safety 0)))
  (setf (aref vertices base) x
        (aref vertices (+ base 1)) y
        (aref vertices (+ base 2)) z
        (aref vertices (+ base 3)) u
        (aref vertices (+ base 4)) v
        (aref vertices (+ base 5)) r
        (aref vertices (+ base 6)) g
        (aref vertices (+ base 7)) b
        (aref vertices (+ base 8)) nx
        (aref vertices (+ base 9)) ny
        (aref vertices (+ base 10)) nz))

(declaim (ftype (function (mesh-builder
                           single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float single-float
                           single-float single-float single-float)
                          (values))
                builder-quad))
(defun builder-quad (builder x0 y0 z0 x1 y1 z1 x2 y2 z2 x3 y3 z3 u0 v0 u1 v1 r g b)
  "Ajoute un quadrilatère : coins en bas à gauche (0), bas à droite (1), haut à
droite (2), haut à gauche (3), vus de face, donc dans le sens trigonométrique.
La texture va de (U0, V0) en haut à gauche à (U1, V1) en bas à droite. Une
couleur RGB (0 à 1) multiplie la texture et la lumière."
  (declare (optimize speed (safety 0)))
  (let* ((vertices (builder-vertices builder))
         (indices (builder-indices builder))
         (first (builder-vertex-count builder))
         (index (builder-index-count builder))
         (base (* first +vertex-floats+)))
    (declare (type vertex-array vertices) (type index-array indices)
             (type fixnum first index base))
    (when (> (+ index 6) (length indices))
      (error "Maillage plein : ~d quads au plus." (floor (length indices) 6)))
    (multiple-value-bind (nx ny nz)
        (if (builder-normals-p builder)
            (multiple-value-call #'vec3-normalize
              (vec3-cross (- x1 x0) (- y1 y0) (- z1 z0) (- x3 x0) (- y3 y0) (- z3 z0)))
            (values 0f0 0f0 0f0))
      (%put-vertex vertices base x0 y0 z0 u0 v1 r g b nx ny nz)
      (%put-vertex vertices (+ base +vertex-floats+) x1 y1 z1 u1 v1 r g b nx ny nz)
      (%put-vertex vertices (+ base (* 2 +vertex-floats+)) x2 y2 z2 u1 v0 r g b nx ny nz)
      (%put-vertex vertices (+ base (* 3 +vertex-floats+)) x3 y3 z3 u0 v0 r g b nx ny nz))
    (setf (aref indices index) first
          (aref indices (+ index 1)) (+ first 1)
          (aref indices (+ index 2)) (+ first 2)
          (aref indices (+ index 3)) first
          (aref indices (+ index 4)) (+ first 2)
          (aref indices (+ index 5)) (+ first 3))
    (setf (builder-vertex-count builder) (+ first 4)
          (builder-index-count builder) (+ index 6)))
  (values))

(declaim (ftype (function (mesh-builder
                           single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float
                           single-float single-float single-float)
                          (values))
                builder-quad-colors))
(defun builder-quad-colors (builder x0 y0 z0 x1 y1 z1 x2 y2 z2 x3 y3 z3 u0 v0 u1 v1
                            r0 g0 b0 r1 g1 b1 r2 g2 b2 r3 g3 b3)
  "Comme BUILDER-QUAD, avec une couleur par coin (occlusion ambiante des voxels).
Le quad est coupé en deux triangles par la diagonale dont les coins sont les
plus clairs (somme R+G+B) : l'ombre d'un coin reste dans son triangle au lieu
de s'étirer en bande. Ces quads ne suivent donc pas tous le même motif
d'indices : ne pas les passer à UPDATE-MESH."
  (declare (optimize speed (safety 0)))
  (let* ((vertices (builder-vertices builder))
         (indices (builder-indices builder))
         (first (builder-vertex-count builder))
         (index (builder-index-count builder))
         (base (* first +vertex-floats+)))
    (declare (type vertex-array vertices) (type index-array indices)
             (type fixnum first index base))
    (when (> (+ index 6) (length indices))
      (error "Maillage plein : ~d quads au plus." (floor (length indices) 6)))
    (multiple-value-bind (nx ny nz)
        (if (builder-normals-p builder)
            (multiple-value-call #'vec3-normalize
              (vec3-cross (- x1 x0) (- y1 y0) (- z1 z0) (- x3 x0) (- y3 y0) (- z3 z0)))
            (values 0f0 0f0 0f0))
      (%put-vertex vertices base x0 y0 z0 u0 v1 r0 g0 b0 nx ny nz)
      (%put-vertex vertices (+ base +vertex-floats+) x1 y1 z1 u1 v1 r1 g1 b1 nx ny nz)
      (%put-vertex vertices (+ base (* 2 +vertex-floats+)) x2 y2 z2 u1 v0 r2 g2 b2 nx ny nz)
      (%put-vertex vertices (+ base (* 3 +vertex-floats+)) x3 y3 z3 u0 v0 r3 g3 b3 nx ny nz))
    (if (< (+ r0 g0 b0 r2 g2 b2) (+ r1 g1 b1 r3 g3 b3))
        ;; Diagonale 1-3.
        (setf (aref indices index) first
              (aref indices (+ index 1)) (+ first 1)
              (aref indices (+ index 2)) (+ first 3)
              (aref indices (+ index 3)) (+ first 1)
              (aref indices (+ index 4)) (+ first 2)
              (aref indices (+ index 5)) (+ first 3))
        ;; Diagonale 0-2, comme BUILDER-QUAD.
        (setf (aref indices index) first
              (aref indices (+ index 1)) (+ first 1)
              (aref indices (+ index 2)) (+ first 2)
              (aref indices (+ index 3)) first
              (aref indices (+ index 4)) (+ first 2)
              (aref indices (+ index 5)) (+ first 3)))
    (setf (builder-vertex-count builder) (+ first 4)
          (builder-index-count builder) (+ index 6)))
  (values))

(defun builder-vertex (builder x y z u v r g b nx ny nz)
  "Ajoute un sommet seul (maillages en triangles, chargés d'un fichier) et
renvoie son numéro, pour BUILDER-TRIANGLE. Au chargement, pas à chaque image."
  (let ((first (builder-vertex-count builder))
        (vertices (builder-vertices builder)))
    (when (> (* (1+ first) +vertex-floats+) (length vertices))
      (error "Maillage plein : ~d sommets au plus." (floor (length vertices) +vertex-floats+)))
    (%put-vertex vertices (* first +vertex-floats+)
                 (float x 1f0) (float y 1f0) (float z 1f0) (float u 1f0) (float v 1f0)
                 (float r 1f0) (float g 1f0) (float b 1f0)
                 (float nx 1f0) (float ny 1f0) (float nz 1f0))
    (setf (builder-vertex-count builder) (1+ first))
    first))

(defun builder-triangle (builder a b c)
  "Ajoute le triangle des sommets A B C (numéros de BUILDER-VERTEX), de face
quand ils tournent dans le sens trigonométrique. Ces triangles ne suivent pas
le motif des quads : ne pas les passer à UPDATE-MESH."
  (let ((indices (builder-indices builder))
        (index (builder-index-count builder)))
    (when (> (+ index 3) (length indices))
      (error "Maillage plein : ~d indices au plus." (length indices)))
    (setf (aref indices index) a
          (aref indices (+ index 1)) b
          (aref indices (+ index 2)) c
          (builder-index-count builder) (+ index 3))
    (values)))

(defun builder-face (builder cx cy cz nx ny nz half-width half-height u0 v0 u1 v1 r g b
                     &optional (divisions 1))
  "Ajoute un quadrilatère de centre C, tourné vers la normale N (un axe : un
seul de NX NY NZ vaut ±1), de demi-largeur HALF-WIDTH et demi-hauteur
HALF-HEIGHT. Une face verticale a le haut de sa texture vers +Y ; une face
horizontale, vers -Z si elle regarde en haut, vers +Z si elle regarde en bas.
DIVISIONS : la face est découpée en DIVISIONS × DIVISIONS quads, la texture
répartie entre eux (éclairage par sommet plus fin ; moins de déformation
affine, voir *AFFINE-FADE-START*)."
  (declare (type single-float cx cy cz nx ny nz half-width half-height u0 v0 u1 v1)
           (type (integer 1 64) divisions))
  ;; Droite (R) et haut (U) de la face vue de face : R × U = N.
  (multiple-value-bind (rx ry rz ux uy uz)
      (if (/= ny 0f0)
          (values 1f0 0f0 0f0 0f0 0f0 (- ny))
          (values nz 0f0 (- nx) 0f0 1f0 0f0))
    (let* ((n (float divisions 1f0))
           ;; Demi-côtés d'un morceau, et pas d'un morceau à l'autre.
           (hw (/ half-width n)) (hh (/ half-height n))
           (rx (* rx hw)) (ry (* ry hw)) (rz (* rz hw))
           (ux (* ux hh)) (uy (* uy hh)) (uz (* uz hh))
           (du (/ (- u1 u0) n)) (dv (/ (- v1 v0) n)))
      (dotimes (i divisions)                ; vers la droite
        (dotimes (j divisions)              ; vers le haut
          (let* ((across (- (* 2f0 i) n -1f0)) ; centre du morceau, en demi-côtés
                 (up (- (* 2f0 j) n -1f0))
                 (x (+ cx (* across rx) (* up ux)))
                 (y (+ cy (* across ry) (* up uy)))
                 (z (+ cz (* across rz) (* up uz)))
                 (pu0 (+ u0 (* i du)))
                 ;; V croît vers le bas de la texture : le haut de la face est en V0.
                 (pv0 (+ v0 (* (- divisions j 1) dv))))
            (builder-quad builder
                          (- x rx ux) (- y ry uy) (- z rz uz)
                          (- (+ x rx) ux) (- (+ y ry) uy) (- (+ z rz) uz)
                          (+ x rx ux) (+ y ry uy) (+ z rz uz)
                          (+ (- x rx) ux) (+ (- y ry) uy) (+ (- z rz) uz)
                          pu0 pv0 (+ pu0 du) (+ pv0 dv) r g b)))))))

(defun builder-bounds (builder)
  "Boîte englobante des sommets de BUILDER : min-x min-y min-z max-x max-y max-z."
  (let ((vertices (builder-vertices builder))
        (min-x most-positive-single-float) (min-y most-positive-single-float)
        (min-z most-positive-single-float)
        (max-x most-negative-single-float) (max-y most-negative-single-float)
        (max-z most-negative-single-float))
    (dotimes (k (builder-vertex-count builder))
      (let* ((base (* k +vertex-floats+))
             (x (aref vertices base)) (y (aref vertices (+ base 1))) (z (aref vertices (+ base 2))))
        (setf min-x (min min-x x) min-y (min min-y y) min-z (min min-z z)
              max-x (max max-x x) max-y (max max-y y) max-z (max max-z z))))
    (values min-x min-y min-z max-x max-y max-z)))

;;; Maillage sur le GPU

(defclass mesh ()
  ((vao :initarg :vao :reader mesh-vao)
   (vbo :initarg :vbo :reader mesh-vbo)
   (ebo :initarg :ebo :reader mesh-ebo)
   (index-count :initarg :index-count :accessor mesh-index-count :type fixnum)
   (max-vertices :initarg :max-vertices :reader mesh-max-vertices)
   (bounds :initarg :bounds :initform nil :reader mesh-bounds
           :documentation "Boîte englobante (simple-array single-float (6)) :
min x y z, max x y z ; NIL pour un maillage dynamique."))
  (:documentation "Maillage sur le GPU : VAO, sommets, indices."))

(defun load-mesh (builder &key dynamic)
  "Envoie le contenu de BUILDER sur le GPU. DYNAMIC : le tampon de sommets a la
capacité entière de BUILDER, et UPDATE-MESH le remplace ensuite ; les indices
sont envoyés pour toute la capacité. Thread principal, au chargement."
  (let* ((vertices (builder-vertices builder))
         (indices (builder-indices builder))
         (vertex-floats (if dynamic (length vertices)
                            (* (builder-vertex-count builder) +vertex-floats+)))
         (index-count (if dynamic (length indices) (builder-index-count builder)))
         (vao (%rl-load-vertex-array)))
    (when (zerop vao) (error "Pas de VAO : OpenGL 3.3 est requis."))
    (%rl-enable-vertex-array vao)
    (let ((vbo (with-array-pointer (pointer vertices)
                 (%rl-load-vertex-buffer pointer (* 4 (max 1 vertex-floats)) dynamic))))
      (loop for (index components offset) in '((0 3 0) (1 2 12) (2 3 20) (3 3 32))
            do (%rl-set-vertex-attribute index components +rl-float+ nil +vertex-bytes+ offset)
               (%rl-enable-vertex-attribute index))
      (let ((ebo (with-array-pointer (pointer indices)
                   (%rl-load-vertex-buffer-element pointer (* 2 (max 1 index-count)) nil))))
        (%rl-disable-vertex-array)
        (make-instance 'mesh :vao vao :vbo vbo :ebo ebo
                             :index-count (builder-index-count builder)
                             :max-vertices (floor (length vertices) +vertex-floats+)
                             :bounds (unless dynamic
                                       (let ((box (make-array 6 :element-type 'single-float)))
                                         (multiple-value-bind (a b c d e f) (builder-bounds builder)
                                           (setf (aref box 0) a (aref box 1) b (aref box 2) c
                                                 (aref box 3) d (aref box 4) e (aref box 5) f))
                                         box)))))))

(defun update-mesh (mesh builder)
  "Remplace les sommets d'un maillage dynamique par ceux de BUILDER. Les indices
doivent suivre le motif déjà envoyé (quads consécutifs). N'alloue pas."
  (declare (optimize speed))
  (let ((count (builder-vertex-count builder)))
    (declare (type fixnum count))
    (when (> count (the fixnum (mesh-max-vertices mesh)))
      (error "Maillage dynamique trop petit."))
    (when (plusp count)
      (with-array-pointer (pointer (the vertex-array (builder-vertices builder)))
        (%rl-update-vertex-buffer (mesh-vbo mesh) pointer (* count +vertex-bytes+) 0)))
    (setf (mesh-index-count mesh) (builder-index-count builder))))

(defun unload-mesh (mesh)
  (%rl-unload-vertex-array (mesh-vao mesh))
  (%rl-unload-vertex-buffer (mesh-vbo mesh))
  (%rl-unload-vertex-buffer (mesh-ebo mesh)))

;;; Textures

(defun load-texture-rgba (octets width height)
  "Charge sur le GPU une texture RGBA 8 bits (OCTETS : (unsigned-byte 8), 4 par
pixel, ligne du haut d'abord), filtrée au plus proche et répétée. Renvoie son id."
  (check-type octets (simple-array (unsigned-byte 8) (*)))
  (assert (= (length octets) (* 4 width height)))
  (let ((id (with-array-pointer (pointer octets)
              (%rl-load-texture pointer width height +rl-pixelformat-rgba8+ 1))))
    (when (zerop id) (error "Échec du chargement de la texture."))
    (%rl-texture-parameters id +rl-texture-mag-filter+ +rl-filter-nearest+)
    (%rl-texture-parameters id +rl-texture-min-filter+ +rl-filter-nearest+)
    (%rl-texture-parameters id +rl-texture-wrap-s+ +rl-wrap-repeat+)
    (%rl-texture-parameters id +rl-texture-wrap-t+ +rl-wrap-repeat+)
    id))

(defun unload-texture-id (id)
  (%rl-unload-texture id))

;;; Cible de rendu basse résolution

(defclass render-target ()
  ((fbo :initform 0 :accessor target-fbo)
   (color :initform 0 :accessor target-color)
   (width :initform 0 :accessor target-width :type fixnum)
   (height :initform 0 :accessor target-height :type fixnum))
  (:documentation "Framebuffer de la scène 3D (couleur en texture, profondeur en
renderbuffer), dessiné ensuite sur la fenêtre au plus proche voisin."))

(defun release-render-target (target)
  (when (plusp (target-fbo target))
    (%rl-unload-framebuffer (target-fbo target)) ; libère aussi la profondeur
    (%rl-unload-texture (target-color target))
    (setf (target-fbo target) 0 (target-color target) 0
          (target-width target) 0 (target-height target) 0)))

(defun ensure-render-target (target width height)
  "Donne à TARGET la taille WIDTH × HEIGHT, en recréant le framebuffer si elle
change (rare : changement de taille de fenêtre). Renvoie TARGET."
  (unless (and (= width (target-width target)) (= height (target-height target))
               (plusp (target-fbo target)))
    (release-render-target target)
    (let ((fbo (%rl-load-framebuffer))
          (color (%rl-load-texture (cffi:null-pointer) width height +rl-pixelformat-rgba8+ 1))
          (depth (%rl-load-texture-depth width height t)))
      (%rl-texture-parameters color +rl-texture-mag-filter+ +rl-filter-nearest+)
      (%rl-texture-parameters color +rl-texture-min-filter+ +rl-filter-nearest+)
      (%rl-texture-parameters color +rl-texture-wrap-s+ +rl-wrap-clamp+)
      (%rl-texture-parameters color +rl-texture-wrap-t+ +rl-wrap-clamp+)
      (%rl-enable-framebuffer fbo)
      (%rl-framebuffer-attach fbo color +rl-attachment-color0+ +rl-attachment-texture2d+ 0)
      (%rl-framebuffer-attach fbo depth +rl-attachment-depth+ +rl-attachment-renderbuffer+ 0)
      (let ((complete (%rl-framebuffer-complete fbo)))
        (%rl-disable-framebuffer)
        (unless complete
          (%rl-unload-framebuffer fbo)
          (%rl-unload-texture color)
          (error "Framebuffer ~dx~d incomplet." width height)))
      (setf (target-fbo target) fbo (target-color target) color
            (target-width target) width (target-height target) height)))
  target)

(defun read-render-target-rgba (target)
  "Les pixels de TARGET en RGBA 8 bits, ligne du haut d'abord (comme
READ-IMAGE-RGBA), dans un nouveau tableau. Après END-3D ; lent : pour un export."
  (let* ((width (target-width target))
         (height (target-height target))
         (octets (make-array (* 4 width height) :element-type '(unsigned-byte 8)))
         (pixels (rlgl:read-texture-pixels (target-color target) width height +rl-pixelformat-rgba8+)))
    (when (cffi:null-pointer-p pixels) (error "Lecture de la cible impossible."))
    (unwind-protect
         ;; La texture a son origine en bas : la dernière ligne lue est le haut.
         (dotimes (row height octets)
           (let ((from (* 4 width (- height row 1)))
                 (to (* 4 width row)))
             (dotimes (i (* 4 width))
               (setf (aref octets (+ to i)) (cffi:mem-aref pixels :uint8 (+ from i))))))
      (raylib:mem-free pixels))))

(defparameter *render-height* 270
  "Hauteur de la scène 3D en pixels. La largeur suit les proportions de la fenêtre.")

(defun render-target-size ()
  "Largeur et hauteur de la cible pour la fenêtre courante."
  (let ((height *render-height*))
    (values (max 1 (round (* height *window-width*) (max 1 *window-height*))) height)))

(defun window-pixel-size ()
  "Largeur et hauteur de la fenêtre en pixels (le double des points sur un écran
Retina) : la taille d'une cible en pleine résolution."
  (values (max 1 (%get-render-width)) (max 1 (%get-render-height))))

(defun begin-3d (target r g b &optional (a 255))
  "Vide le lot 2D de rlgl, dessine désormais dans TARGET, l'efface en (R G B A)
et active le test de profondeur. A 0 : fond transparent (les shaders écrivent
un alpha de 1), pour lire l'image ensuite (READ-RENDER-TARGET-RGBA)."
  (%rl-draw-render-batch-active)
  (%rl-enable-framebuffer (target-fbo target))
  (%rl-viewport 0 0 (target-width target) (target-height target))
  (%rl-clear-color r g b a)
  (%rl-enable-depth-mask)
  (%rl-clear-screen-buffers)
  (%rl-enable-depth-test))

(defun set-depth-test (enabled)
  "Active ou coupe le test de profondeur entre BEGIN-3D et END-3D : coupé, ce
qui suit se dessine par-dessus tout (gizmos, repères)."
  (if enabled (%rl-enable-depth-test) (%rl-disable-depth-test)))

(defun end-3d ()
  "Revient au framebuffer de la fenêtre, pour le dessin 2D."
  (%rl-disable-vertex-array)
  (%rl-disable-shader)
  (%rl-disable-depth-test)
  (%rl-disable-framebuffer)
  (%rl-viewport 0 0 (%get-render-width) (%get-render-height)))

(defun blit-render-target (target x y width height)
  "Dessine TARGET dans le rectangle de la fenêtre (en points), par le lot 2D de
rlgl. Le framebuffer a son origine en bas : V est inversé."
  (let ((x0 (float x 1f0)) (y0 (float y 1f0))
        (x1 (float (+ x width) 1f0)) (y1 (float (+ y height) 1f0)))
    (rlgl:set-texture (target-color target))
    (rlgl:begin 7)                      ; RL_QUADS
    (rlgl:color-4ub 255 255 255 255)
    (rlgl::texcoord-2f 0f0 1f0) (rlgl:vertex-2f x0 y0)
    (rlgl::texcoord-2f 0f0 0f0) (rlgl:vertex-2f x0 y1)
    (rlgl::texcoord-2f 1f0 0f0) (rlgl:vertex-2f x1 y1)
    (rlgl::texcoord-2f 1f0 1f0) (rlgl:vertex-2f x1 y0)
    (rlgl:end)
    (rlgl:set-texture 0)))

(defun draw-screen-sprite (target texture x y width height u0 v0 u1 v1 r g b
                           &optional (pivot-x 0f0) (pivot-y 0f0) (angle 0f0))
  "Dessine la zone (U0 V0)–(U1 V1) de TEXTURE dans TARGET, par-dessus le rendu
3D, en pixels de la cible (origine en haut à gauche) : arme en vue subjective.
Elle prend les gros pixels de la scène. Teinte (R G B) de 0 à 1. Le point
(PIVOT-X, PIVOT-Y) du sprite, en pixels depuis son coin haut gauche, est posé en
(X, Y), et le sprite tourne de ANGLE radians autour de lui, dans le sens des
aiguilles d'une montre. Entre BEGIN-3D et END-3D, après le dessin 3D ; sans
profondeur."
  (declare (type single-float x y width height u0 v0 u1 v1 r g b pivot-x pivot-y angle))
  ;; Le lot 2D de rlgl garde la projection de la fenêtre (en points) : on
  ;; dessine en points, et le viewport de la cible ramène à ses pixels.
  (let* ((sx (/ (float *window-width* 1f0) (float (target-width target) 1f0)))
         (sy (/ (float *window-height* 1f0) (float (target-height target) 1f0)))
         (c (cos angle)) (s (sin angle))
         (left (- pivot-x)) (top (- pivot-y))
         (right (- width pivot-x)) (bottom (- height pivot-y)))
    (declare (type single-float sx sy c s left top right bottom))
    (flet ((corner (u v lx ly)
             (declare (type single-float u v lx ly))
             (rlgl::texcoord-2f u v)
             (rlgl:vertex-2f (* sx (+ x (- (* c lx) (* s ly))))
                             (* sy (+ y (* s lx) (* c ly))))))
      (declare (inline corner))
      (%rl-disable-vertex-array)
      (%rl-disable-shader)
      (%rl-disable-depth-test)
      (rlgl:set-texture texture)
      (rlgl:begin 7)                    ; RL_QUADS
      (rlgl:color-4ub (min 255 (round (* 255 r))) (min 255 (round (* 255 g)))
                      (min 255 (round (* 255 b))) 255)
      (corner u0 v0 left top)
      (corner u0 v1 left bottom)
      (corner u1 v1 right bottom)
      (corner u1 v0 right top)
      (rlgl:end)
      (rlgl:set-texture 0)
      ;; Envoyé maintenant, tant que la cible est active.
      (%rl-draw-render-batch-active)
      (values))))

;;; Caméra

(defclass camera3d ()
  ((x :initarg :x :initform 0f0 :accessor camera-x :type single-float)
   (y :initarg :y :initform 0f0 :accessor camera-y :type single-float)
   (z :initarg :z :initform 0f0 :accessor camera-z :type single-float)
   (yaw :initarg :yaw :initform 0f0 :accessor camera-yaw :type single-float)
   (pitch :initarg :pitch :initform 0f0 :accessor camera-pitch :type single-float)
   (fov :initarg :fov :initform 1.2f0 :accessor camera-fov :type single-float
        :documentation "Angle de vue vertical, en radians.")
   (near :initarg :near :initform 0.05f0 :accessor camera-near :type single-float)
   (far :initarg :far :initform 100f0 :accessor camera-far :type single-float)
   (view :initform (make-mat4) :reader camera-view)
   (projection :initform (make-mat4) :reader camera-projection)
   (view-projection :initform (make-mat4) :reader camera-view-projection)
   (planes :initform (make-array 24 :element-type 'single-float :initial-element 0f0)
           :reader camera-planes
           :documentation "Les six plans du cône de vue (a b c d), vers l'intérieur."))
  (:documentation "Caméra à la première personne. CAMERA-UPDATE calcule ses
matrices et son cône de vue pour une image."))

(defparameter *max-pitch* 1.5f0 "Tangage maximal, en radians (un peu moins de 90°).")

(defun camera-look (camera dx dy sensitivity)
  "Tourne CAMERA d'un déplacement de souris (DX vers la droite, DY vers le bas,
en pixels) à SENSITIVITY radians par pixel. Le tangage reste dans ±*MAX-PITCH*."
  (let ((limit *max-pitch*))
    (incf (camera-yaw camera) (* sensitivity dx))
    (setf (camera-pitch camera)
          (max (- limit) (min limit (- (camera-pitch camera) (* sensitivity dy)))))
    camera))

(defun camera-walk-vector (camera forward strafe)
  "Déplacement horizontal (DX DZ) pour FORWARD vers l'avant et STRAFE vers la
droite (-1 à 1 chacun), selon le lacet de CAMERA, non normalisé."
  (let ((yaw (camera-yaw camera)))
    (values (+ (* forward (sin yaw)) (* strafe (cos yaw)))
            (- (* strafe (sin yaw)) (* forward (cos yaw))))))

(defun extract-frustum-planes (planes m)
  "Plans du cône de vue de la matrice M (projection × vue), normalisés, dans
PLANES : gauche, droite, bas, haut, proche, lointain."
  (declare (type (simple-array single-float (24)) planes) (type mat4 m)
           (optimize speed (safety 0)))
  (flet ((row (r column) (aref m (+ (* 4 column) r))))
    (declare (inline row))
    (dotimes (p 6)
      (let ((r (floor p 2))
            (sign (if (evenp p) 1f0 -1f0))
            (base (* 4 p)))
        (dotimes (column 4)
          (setf (aref planes (+ base column))
                (+ (row 3 column) (* sign (row r column)))))
        (let ((length (vec3-length (aref planes base) (aref planes (+ base 1))
                                   (aref planes (+ base 2)))))
          (when (> length 1f-12)
            (dotimes (k 4)
              (setf (aref planes (+ base k)) (/ (aref planes (+ base k)) length))))))))
  planes)

(defun camera-update (camera aspect)
  "Recalcule vue, projection, leur produit et le cône de vue, pour le rapport
largeur/hauteur ASPECT."
  (declare (type single-float aspect))
  (let ((x (camera-x camera)) (y (camera-y camera)) (z (camera-z camera)))
    (multiple-value-bind (fx fy fz) (yaw-pitch-forward (camera-yaw camera) (camera-pitch camera))
      (mat4-look-at! (camera-view camera) x y z (+ x fx) (+ y fy) (+ z fz) 0f0 1f0 0f0))
    (mat4-perspective! (camera-projection camera) (camera-fov camera) aspect
                       (camera-near camera) (camera-far camera))
    (mat4-mul! (camera-view-projection camera) (camera-projection camera) (camera-view camera))
    (extract-frustum-planes (camera-planes camera) (camera-view-projection camera))
    camera))

(defun camera-sees-box-p (camera min-x min-y min-z max-x max-y max-z)
  "Vrai si la boîte touche le cône de vue de CAMERA (test prudent : une boîte
près d'un coin du cône peut passer sans être visible)."
  (declare (type single-float min-x min-y min-z max-x max-y max-z)
           (optimize speed (safety 0)))
  (let ((planes (camera-planes camera)))
    (declare (type (simple-array single-float (24)) planes))
    (dotimes (p 6 t)
      (let* ((base (* 4 p))
             (a (aref planes base)) (b (aref planes (+ base 1)))
             (c (aref planes (+ base 2))) (d (aref planes (+ base 3))))
        ;; Le coin de la boîte le plus loin vers l'intérieur du plan.
        (when (< (+ (* a (if (> a 0f0) max-x min-x))
                    (* b (if (> b 0f0) max-y min-y))
                    (* c (if (> c 0f0) max-z min-z))
                    d)
                 0f0)
          (return nil))))))

(defun camera-right (camera)
  "Vecteur droite horizontal de la caméra (X Z), de longueur 1."
  (let ((yaw (camera-yaw camera)))
    (values (cos yaw) (sin yaw))))

(defun camera-up (camera)
  "Vecteur haut de l'écran (X Y Z), de longueur 1 : perpendiculaire au regard
et à CAMERA-RIGHT."
  (let ((yaw (camera-yaw camera)) (pitch (camera-pitch camera)))
    (values (- (* (sin pitch) (sin yaw))) (cos pitch) (* (sin pitch) (cos yaw)))))

(defun camera-orbit (camera target-x target-y target-z distance)
  "Place CAMERA à DISTANCE de la cible (TARGET-X TARGET-Y TARGET-Z), du côté
opposé à son regard (lacet et tangage actuels) : CAMERA-LOOK fait alors
tourner la caméra autour de la cible. Le vol libre reprend de là sans saut."
  (declare (type single-float target-x target-y target-z distance))
  (multiple-value-bind (fx fy fz) (yaw-pitch-forward (camera-yaw camera) (camera-pitch camera))
    (setf (camera-x camera) (- target-x (* distance fx))
          (camera-y camera) (- target-y (* distance fy))
          (camera-z camera) (- target-z (* distance fz))))
  camera)

(defun camera-ray (camera aspect screen-x screen-y)
  "Rayon de la caméra par le point (SCREEN-X SCREEN-Y) de l'image, de 0 à 1
depuis le coin haut gauche, pour le rapport largeur/hauteur ASPECT : origine
X Y Z (l'œil) et direction DX DY DZ de longueur 1. Pour viser à la souris."
  (declare (type single-float aspect screen-x screen-y))
  (let* ((yaw (camera-yaw camera)) (pitch (camera-pitch camera))
         (half-height (tan (* 0.5f0 (camera-fov camera))))
         (half-width (* aspect half-height))
         (sx (* half-width (- (* 2f0 screen-x) 1f0)))
         (sy (* half-height (- 1f0 (* 2f0 screen-y)))))
    (multiple-value-bind (fx fy fz) (yaw-pitch-forward yaw pitch)
      (multiple-value-bind (ux uy uz) (camera-up camera)
        (let ((rx (cos yaw)) (rz (sin yaw)))
          (multiple-value-bind (dx dy dz)
              (vec3-normalize (+ fx (* sx rx) (* sy ux))
                              (+ fy (* sy uy))
                              (+ fz (* sx rz) (* sy uz)))
            (values (camera-x camera) (camera-y camera) (camera-z camera) dx dy dz)))))))

;;; Lumières
;;;
;;; Un LIGHT-SET tient les lumières ponctuelles d'une scène (64 par défaut) et
;;; une lumière ambiante. À chaque image, USE-PS1-SHADER envoie au shader les
;;; +MAX-SHADER-LIGHTS+ plus proches de la caméra (selon distance moins rayon).

(defconstant +max-shader-lights+ 8)

(deftype light-floats () '(simple-array single-float (*)))

(defclass light-set ()
  ((count :initform 0 :accessor lights-count :type fixnum)
   (xs :initarg :xs :reader lights-xs) (ys :initarg :ys :reader lights-ys)
   (zs :initarg :zs :reader lights-zs) (radii :initarg :radii :reader lights-radii)
   (rs :initarg :rs :reader lights-rs) (gs :initarg :gs :reader lights-gs)
   (bs :initarg :bs :reader lights-bs)
   (ambient-r :initform 0.2f0 :accessor lights-ambient-r :type single-float)
   (ambient-g :initform 0.2f0 :accessor lights-ambient-g :type single-float)
   (ambient-b :initform 0.2f0 :accessor lights-ambient-b :type single-float)
   (positions :initform (make-array (* 4 +max-shader-lights+) :element-type 'single-float
                                                              :initial-element 0f0)
              :reader lights-positions)
   (colors :initform (make-array (* 4 +max-shader-lights+) :element-type 'single-float
                                                           :initial-element 0f0)
           :reader lights-colors)
   (chosen-count :initform 0 :accessor lights-chosen-count :type fixnum))
  (:documentation "Lumières ponctuelles d'une scène, en tableaux préalloués."))

(defun make-light-set (&optional (capacity 64))
  (flet ((floats () (make-array capacity :element-type 'single-float :initial-element 0f0)))
    (make-instance 'light-set :xs (floats) :ys (floats) :zs (floats) :radii (floats)
                              :rs (floats) :gs (floats) :bs (floats))))

(defun lights-clear (lights)
  (setf (lights-count lights) 0)
  lights)

(defun lights-ambient (lights r g b)
  "Lumière ambiante (0 à 1), ajoutée partout."
  (setf (lights-ambient-r lights) r (lights-ambient-g lights) g (lights-ambient-b lights) b)
  lights)

(defun lights-add (lights x y z radius r g b)
  "Ajoute une lumière ponctuelle en (X Y Z), qui s'éteint à RADIUS mètres, de
couleur (R G B) (peut dépasser 1). Renvoie son indice, ou NIL si LIGHTS est plein."
  (declare (type single-float x y z radius r g b))
  (let ((i (lights-count lights)))
    (when (< i (length (the light-floats (lights-xs lights))))
      (setf (aref (the light-floats (lights-xs lights)) i) x
            (aref (the light-floats (lights-ys lights)) i) y
            (aref (the light-floats (lights-zs lights)) i) z
            (aref (the light-floats (lights-radii lights)) i) radius
            (aref (the light-floats (lights-rs lights)) i) r
            (aref (the light-floats (lights-gs lights)) i) g
            (aref (the light-floats (lights-bs lights)) i) b
            (lights-count lights) (1+ i))
      i)))

(defun lights-move (lights index x y z)
  "Déplace la lumière INDEX (une torche portée, par exemple)."
  (setf (aref (the light-floats (lights-xs lights)) index) x
        (aref (the light-floats (lights-ys lights)) index) y
        (aref (the light-floats (lights-zs lights)) index) z))

(defun lights-set-color (lights index r g b)
  "Change la couleur de la lumière INDEX (vacillement d'une flamme)."
  (setf (aref (the light-floats (lights-rs lights)) index) r
        (aref (the light-floats (lights-gs lights)) index) g
        (aref (the light-floats (lights-bs lights)) index) b))

(defun lights-pick-nearest (lights x y z)
  "Range dans LIGHTS-POSITIONS et LIGHTS-COLORS les +MAX-SHADER-LIGHTS+ lumières
les plus proches de (X Y Z), selon la distance moins le rayon. Renvoie leur
nombre. N'alloue pas : sélection par passes successives, en ordre (score, indice)."
  (declare (type single-float x y z) (optimize speed (safety 0)))
  (let ((xs (lights-xs lights)) (ys (lights-ys lights)) (zs (lights-zs lights))
        (radii (lights-radii lights)) (rs (lights-rs lights)) (gs (lights-gs lights))
        (bs (lights-bs lights))
        (positions (lights-positions lights)) (colors (lights-colors lights))
        (count (lights-count lights))
        (last-score most-negative-single-float) (last-index -1) (chosen 0))
    (declare (type light-floats xs ys zs radii rs gs bs positions colors)
             (type fixnum count last-index chosen) (type single-float last-score))
    (flet ((score (i)
             (- (vec3-length (- (aref xs i) x) (- (aref ys i) y) (- (aref zs i) z))
                (aref radii i))))
      (declare (inline score))
      (loop while (< chosen (min count +max-shader-lights+))
            do (let ((best -1) (best-score most-positive-single-float))
                 (declare (type fixnum best) (type single-float best-score))
                 (dotimes (i count)
                   (let ((s (score i)))
                     ;; Après le dernier choisi dans l'ordre (score, indice).
                     (when (and (or (> s last-score) (and (= s last-score) (> i last-index)))
                                (or (< s best-score) (and (= s best-score) (< i best))))
                       (setf best i best-score s))))
                 (let ((base (* 4 chosen)))
                   (setf (aref positions base) (aref xs best)
                         (aref positions (+ base 1)) (aref ys best)
                         (aref positions (+ base 2)) (aref zs best)
                         (aref positions (+ base 3)) (aref radii best)
                         (aref colors base) (aref rs best)
                         (aref colors (+ base 1)) (aref gs best)
                         (aref colors (+ base 2)) (aref bs best)
                         (aref colors (+ base 3)) 1f0))
                 (setf last-score best-score last-index best)
                 (incf chosen))))
    (setf (lights-chosen-count lights) chosen)))

;;; Atlas : une texture découpée en cases de même taille.

(defclass atlas ()
  ((texture :initarg :texture :reader atlas-texture)
   (width :initarg :width :reader atlas-width)
   (height :initarg :height :reader atlas-height)
   (columns :initarg :columns :reader atlas-columns)
   (rows :initarg :rows :reader atlas-rows))
  (:documentation "Texture en COLUMNS × ROWS cases, numérotées ligne par ligne
depuis le haut à gauche."))

(defun load-atlas (octets width height columns rows)
  "Charge OCTETS (RGBA, WIDTH × HEIGHT) en atlas de COLUMNS × ROWS cases. Thread principal."
  (make-instance 'atlas :texture (load-texture-rgba octets width height)
                        :width width :height height :columns columns :rows rows))

(defun read-image-rgba (path)
  "Lit le fichier image PATH (PNG, BMP, TGA… : ce que LoadImage de raylib
connaît) en RGBA 8 bits. Renvoie les octets (ligne du haut d'abord), la largeur
et la hauteur. N'a pas besoin de fenêtre."
  (let ((path (namestring (truename path))))
    (let* ((image (raylib:load-image path))
           (width (raylib::image-width image))
           (height (raylib::image-height image)))
      (when (or (cffi:null-pointer-p (raylib::image-data image)) (zerop width))
        (error "Image illisible : ~a" path))
      (unwind-protect
           (let ((colors (raylib:load-image-colors image))
                 (octets (make-array (* 4 width height) :element-type '(unsigned-byte 8))))
             (unwind-protect
                  (dotimes (i (length octets) (values octets width height))
                    (setf (aref octets i) (cffi:mem-aref colors :uint8 i)))
               (raylib:unload-image-colors colors)))
        (raylib:unload-image image)))))

(defun load-atlas-file (path columns rows)
  "Charge le fichier image PATH en atlas de COLUMNS × ROWS cases. Thread principal."
  (multiple-value-bind (octets width height) (read-image-rgba path)
    (unless (and (zerop (mod width columns)) (zerop (mod height rows)))
      (error "~a : ~a × ~a pixels ne se découpent pas en ~a × ~a cases."
             path width height columns rows))
    (load-atlas octets width height columns rows)))

(defun unload-atlas (atlas)
  (unload-texture-id (atlas-texture atlas)))

(defun atlas-uv (atlas index)
  "UV de la case INDEX : U0 V0 (haut gauche) U1 V1 (bas droite), rentrés d'un
demi-texel pour que l'arrondi ne lise jamais la case voisine."
  (let* ((columns (atlas-columns atlas)) (rows (atlas-rows atlas))
         (column (mod index columns)) (row (floor index columns))
         (du (/ 1f0 columns)) (dv (/ 1f0 rows))
         (half-u (/ 0.5f0 (atlas-width atlas))) (half-v (/ 0.5f0 (atlas-height atlas))))
    (values (+ (* column du) half-u) (+ (* row dv) half-v)
            (- (* (1+ column) du) half-u) (- (* (1+ row) dv) half-v))))

;;; Shader PS1
;;;
;;; Les matrices passent en quatre vec4 (colonnes) : rlSetUniformMatrix prend une
;;; Matrix par valeur, et glUniformMatrix4fv n'est pas exporté par la
;;; bibliothèque OpenGL de Windows.
;;;
;;; Éclairage par sommet (Gouraud) : ambiante + lumières ponctuelles à
;;; atténuation quadratique ; une normale nulle (sprites) ignore la direction.
;;; Tramage ordonné (Bayer 4×4) et réduction à *COLOR-LEVELS* niveaux par canal,
;;; comme les 15 bits de la PS1.

(defparameter *ps1-vertex-shader* "#version 330
layout(location = 0) in vec3 a_position;
layout(location = 1) in vec2 a_uv;
layout(location = 2) in vec3 a_color;
layout(location = 3) in vec3 a_normal;
uniform vec4 u_view_projection[4];
uniform vec4 u_model[4];
uniform vec2 u_snap;
uniform vec2 u_fog;
uniform vec3 u_ambient;
uniform int u_light_count;
uniform vec4 u_light_position[8];
uniform vec4 u_light_color[8];
out vec2 v_uv;
out vec3 v_uv_affine;
out vec3 v_color;
out float v_fog;
void main() {
  mat4 model = mat4(u_model[0], u_model[1], u_model[2], u_model[3]);
  mat4 view_projection = mat4(u_view_projection[0], u_view_projection[1],
                              u_view_projection[2], u_view_projection[3]);
  vec4 world = model * vec4(a_position, 1.0);
  vec4 clip = view_projection * world;
  // Sommets arrondis à la grille des pixels de la cible.
  if (clip.w > 0.0) {
    vec2 ndc = clip.xy / clip.w;
    clip.xy = floor(ndc * u_snap + 0.5) / u_snap * clip.w;
  }
  gl_Position = clip;
  // Éclairage par sommet.
  // Le test « sommet sans normale » avant la matrice : une échelle (pièce
  // fine d'un modèle en voxels) raccourcit la normale transformée.
  bool directional = dot(a_normal, a_normal) > 0.25;
  vec3 normal = directional ? normalize(mat3(model) * a_normal) : vec3(0.0);
  vec3 light = u_ambient;
  for (int i = 0; i < 8; i++) {
    if (i >= u_light_count) break;
    vec3 to_light = u_light_position[i].xyz - world.xyz;
    float distance = length(to_light);
    float attenuation = clamp(1.0 - distance / u_light_position[i].w, 0.0, 1.0);
    attenuation *= attenuation;
    float lambert = directional ? max(dot(normal, to_light / max(distance, 1e-4)), 0.0) : 1.0;
    light += u_light_color[i].rgb * attenuation * lambert;
  }
  v_color = a_color * light;
  v_uv = a_uv;
  // Texture affine : UV × w et w, interpolés en perspective puis divisés,
  // donnent l'interpolation linéaire à l'écran ; z garde la profondeur vraie.
  v_uv_affine = vec3(a_uv * clip.w, clip.w);
  v_fog = clamp((clip.w - u_fog.x) / (u_fog.y - u_fog.x), 0.0, 1.0);
}
")

(defparameter *ps1-fragment-shader* "#version 330
in vec2 v_uv;
in vec3 v_uv_affine;
in vec3 v_color;
in float v_fog;
uniform sampler2D u_texture;
uniform vec3 u_fog_color;
uniform float u_affine;
uniform vec2 u_affine_fade;
uniform float u_dither;
uniform float u_color_levels;
out vec4 frag_color;
const float bayer[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0,
                                  3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
void main() {
  // Près de la caméra, texture correcte : un triangle dont un sommet est derrière
  // la caméra n'a pas d'interpolation affine sensée (UV extrapolés).
  float depth = v_uv_affine.z;
  float affine = u_affine * smoothstep(u_affine_fade.x, u_affine_fade.y, depth);
  vec4 texel = texture(u_texture, mix(v_uv, v_uv_affine.xy / depth, affine));
  if (texel.a < 0.5) discard;
  vec3 color = mix(min(texel.rgb * v_color, vec3(1.0)), u_fog_color, v_fog);
  if (u_dither > 0.5) {
    ivec2 cell = ivec2(mod(gl_FragCoord.xy, 4.0));
    float threshold = (bayer[cell.x + 4 * cell.y] + 0.5) / 16.0;
    float levels = u_color_levels - 1.0;
    color = floor(color * levels + threshold) / levels;
  }
  frag_color = vec4(color, 1.0);
}
")

(defclass shader-program ()
  ((id :initarg :id :reader shader-id)
   (vertex-source :initarg :vertex-source :reader shader-vertex-source)
   (fragment-source :initarg :fragment-source :reader shader-fragment-source)
   (locations :initarg :locations :reader shader-locations
              :documentation "Emplacements des uniformes, dans l'ordre de la liste
du shader (*PS1-UNIFORMS*, *FLAT-UNIFORMS*). Les deux premiers sont toujours
u_view_projection et u_model, que DRAW-MESH utilise."))
  (:documentation "Un programme compilé et ses emplacements d'uniformes."))

(defclass ps1-shader (shader-program) ()
  (:documentation "Le shader PS1 compilé et ses emplacements d'uniformes."))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defparameter *ps1-uniforms*
    '("u_view_projection" "u_model" "u_snap" "u_fog" "u_fog_color" "u_affine"
    "u_affine_fade" "u_texture" "u_ambient" "u_light_count" "u_light_position"
    "u_light_color" "u_dither" "u_color_levels")
    "Uniformes du shader PS1, dans l'ordre de SHADER-LOCATIONS."))

(defmacro uniform (shader name)
  "Emplacement de l'uniforme NAME (chaîne littérale de *PS1-UNIFORMS*)."
  (let ((index (or (position name *ps1-uniforms* :test #'string=)
                   (error "Uniforme inconnu : ~a." name))))
    `(aref (the (simple-array fixnum (*)) (shader-locations ,shader)) ,index)))

(defvar *ps1-shader* nil "Shader PS1 compilé, ou NIL.")

(defun compile-shader-program (vertex-source fragment-source)
  "Compile et lie un programme ; erreur si raylib retombe sur son shader par défaut."
  (let ((id (%rl-load-shader-program vertex-source fragment-source)))
    (when (or (zerop id) (= id (%rl-get-shader-id-default)))
      (error "Échec de la compilation du shader (détails dans le journal de raylib)."))
    id))

(defun ps1-shader ()
  "Le shader PS1, compilé au premier appel et recompilé quand ses sources
changent (rechargement de ce fichier)."
  (let ((shader *ps1-shader*))
    (if (and shader
             (eq (shader-vertex-source shader) *ps1-vertex-shader*)
             (eq (shader-fragment-source shader) *ps1-fragment-shader*)
             (= (length (shader-locations shader)) (length *ps1-uniforms*)))
        shader
        (let ((id (compile-shader-program *ps1-vertex-shader* *ps1-fragment-shader*)))
          (when shader (%rl-unload-shader-program (shader-id shader)))
          (setf *ps1-shader*
                (make-instance 'ps1-shader
                               :id id
                               :vertex-source *ps1-vertex-shader*
                               :fragment-source *ps1-fragment-shader*
                               :locations (map '(simple-array fixnum (*))
                                               (lambda (name) (%rl-get-location-uniform id name))
                                               *ps1-uniforms*)))))))

(defvar *uniform-scratch* (make-array 4 :element-type 'single-float :initial-element 0f0)
  "Tampon des petits uniformes (vec2, vec3, float).")
(defvar *uniform-int-scratch* (make-array 1 :element-type '(signed-byte 32) :initial-element 0))
(defvar *identity-matrix* (mat4-identity! (make-mat4))
  "Matrice de modèle des maillages déjà placés dans le monde.")

(defun set-uniform-floats (location type x &optional (y 0f0) (z 0f0) (w 0f0))
  (let ((values *uniform-scratch*))
    (declare (type (simple-array single-float (4)) values))
    (setf (aref values 0) x (aref values 1) y (aref values 2) z (aref values 3) w)
    (with-array-pointer (pointer values)
      (%rl-set-uniform location pointer type 1))))

(defun set-uniform-int (location value)
  (let ((slot *uniform-int-scratch*))
    (declare (type (simple-array (signed-byte 32) (1)) slot))
    (setf (aref slot 0) value)
    (with-array-pointer (pointer slot)
      (%rl-set-uniform location pointer +rl-uniform-int+ 1))))

(defun set-uniform-vec4s (location floats count)
  "Envoie COUNT vec4 de FLOATS (tableau de single-float) à un uniforme vec4[]."
  (declare (type (simple-array single-float (*)) floats))
  (with-array-pointer (pointer floats)
    (%rl-set-uniform location pointer +rl-uniform-vec4+ count)))

(defparameter *fog-start* 6f0 "Distance où le brouillard commence, en mètres.")
(defparameter *fog-end* 22f0 "Distance où le brouillard couvre tout.")
(defparameter *affine-textures* 0f0
  "0 : textures correctes en perspective ; 1 : affines (déformées comme sur PS1).")
(defparameter *affine-fade-start* 2f0
  "En deçà de cette distance (mètres), textures correctes en perspective.")
(defparameter *affine-fade-end* 3.5f0
  "Au-delà, textures entièrement affines. Les faces doivent être découpées en
morceaux plus petits que *AFFINE-FADE-START* : un triangle coupé par le plan
proche reste alors dans la zone correcte.")
(defparameter *dithering* 1f0 "1 : tramage et couleurs réduites ; 0 : couleurs pleines.")
(defparameter *color-levels* 32f0 "Niveaux par canal avec le tramage (32 : 15 bits, comme la PS1).")

(defun use-ps1-shader (target camera lights fog-r fog-g fog-b)
  "Active le shader PS1 pour dessiner dans TARGET vu par CAMERA (après
CAMERA-UPDATE), éclairé par LIGHTS (un LIGHT-SET, ou NIL : lumière pleine),
avec un brouillard de couleur FOG (0 à 1). Renvoie le shader, à passer à
DRAW-MESH."
  (let ((shader (ps1-shader)))
    (%rl-enable-shader (shader-id shader))
    (set-uniform-vec4s (uniform shader "u_view_projection") (camera-view-projection camera) 4)
    (set-uniform-floats (uniform shader "u_snap") +rl-uniform-vec2+
                        (* 0.5f0 (target-width target)) (* 0.5f0 (target-height target)))
    (set-uniform-floats (uniform shader "u_fog") +rl-uniform-vec2+
                        (float *fog-start* 1f0) (float *fog-end* 1f0))
    (set-uniform-floats (uniform shader "u_fog_color") +rl-uniform-vec3+ fog-r fog-g fog-b)
    (set-uniform-floats (uniform shader "u_affine") +rl-uniform-float+
                        (float *affine-textures* 1f0))
    (set-uniform-floats (uniform shader "u_affine_fade") +rl-uniform-vec2+
                        (float *affine-fade-start* 1f0) (float *affine-fade-end* 1f0))
    (set-uniform-floats (uniform shader "u_dither") +rl-uniform-float+ (float *dithering* 1f0))
    (set-uniform-floats (uniform shader "u_color_levels") +rl-uniform-float+
                        (float *color-levels* 1f0))
    (set-uniform-int (uniform shader "u_texture") 0)
    (if lights
        (let ((count (lights-pick-nearest lights (camera-x camera) (camera-y camera)
                                          (camera-z camera))))
          (set-uniform-floats (uniform shader "u_ambient") +rl-uniform-vec3+
                              (lights-ambient-r lights) (lights-ambient-g lights)
                              (lights-ambient-b lights))
          (set-uniform-int (uniform shader "u_light_count") count)
          (when (plusp count)
            (set-uniform-vec4s (uniform shader "u_light_position") (lights-positions lights) count)
            (set-uniform-vec4s (uniform shader "u_light_color") (lights-colors lights) count)))
        (progn
          (set-uniform-floats (uniform shader "u_ambient") +rl-uniform-vec3+ 1f0 1f0 1f0)
          (set-uniform-int (uniform shader "u_light_count") 0)))
    (%rl-active-texture-slot 0)
    shader))

(defun draw-mesh (shader mesh texture &optional model)
  "Dessine MESH avec la texture d'id TEXTURE, placé par la matrice MODEL (NIL :
déjà dans le monde). Après USE-PS1-SHADER ou USE-FLAT-SHADER."
  (let ((count (mesh-index-count mesh)))
    (when (plusp count)
      (set-uniform-vec4s (uniform shader "u_model") (or model *identity-matrix*) 4)
      (%rl-enable-texture texture)
      (%rl-enable-vertex-array (mesh-vao mesh))
      (%rl-draw-vertex-array-elements 0 count (cffi:null-pointer)))))

(defun draw-mesh-culled (shader mesh texture camera)
  "Comme DRAW-MESH pour un maillage statique déjà dans le monde, s'il touche le
cône de vue de CAMERA. Renvoie vrai s'il a été dessiné."
  (let ((box (mesh-bounds mesh)))
    (declare (type (or null (simple-array single-float (6))) box))
    (when (or (null box)
              (camera-sees-box-p camera (aref box 0) (aref box 1) (aref box 2)
                                 (aref box 3) (aref box 4) (aref box 5)))
      (draw-mesh shader mesh texture)
      t)))

;;; Shader « propre »
;;;
;;; Couleurs pleines, sans tramage ni sommets arrondis : couleur du sommet ×
;;; texture × (ambiante + une lumière directionnelle, selon la normale). Pour un
;;; éditeur ou un jeu qui ne veut pas le rendu PS1. Il prend les maillages du
;;; même constructeur ; DRAW-MESH et DRAW-MESH-CULLED servent aux deux shaders.
;;; Sans texture, passer (WHITE-TEXTURE).

(defparameter *flat-vertex-shader* "#version 330
layout(location = 0) in vec3 a_position;
layout(location = 1) in vec2 a_uv;
layout(location = 2) in vec3 a_color;
layout(location = 3) in vec3 a_normal;
uniform vec4 u_view_projection[4];
uniform vec4 u_model[4];
uniform vec3 u_light_dir;
uniform vec3 u_light_color;
uniform vec3 u_ambient;
out vec2 v_uv;
out vec3 v_color;
void main() {
  mat4 model = mat4(u_model[0], u_model[1], u_model[2], u_model[3]);
  mat4 view_projection = mat4(u_view_projection[0], u_view_projection[1],
                              u_view_projection[2], u_view_projection[3]);
  gl_Position = view_projection * (model * vec4(a_position, 1.0));
  // Le test « sommet sans normale » avant la matrice (une échelle la raccourcit).
  float lambert = dot(a_normal, a_normal) > 0.25
                  ? max(dot(normalize(mat3(model) * a_normal), u_light_dir), 0.0) : 1.0;
  v_color = a_color * (u_ambient + u_light_color * lambert);
  v_uv = a_uv;
}
")

(defparameter *flat-fragment-shader* "#version 330
in vec2 v_uv;
in vec3 v_color;
uniform sampler2D u_texture;
out vec4 frag_color;
void main() {
  vec4 texel = texture(u_texture, v_uv);
  if (texel.a < 0.5) discard;
  frag_color = vec4(min(texel.rgb * v_color, vec3(1.0)), 1.0);
}
")

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defparameter *flat-uniforms*
    '("u_view_projection" "u_model" "u_light_dir" "u_light_color" "u_ambient" "u_texture")
    "Uniformes du shader propre, dans l'ordre de SHADER-LOCATIONS. Les deux
premiers à la même place que dans *PS1-UNIFORMS*, pour DRAW-MESH.")
  (assert (equal (subseq *flat-uniforms* 0 2) (subseq *ps1-uniforms* 0 2))))

(defmacro flat-uniform (shader name)
  "Emplacement de l'uniforme NAME (chaîne littérale de *FLAT-UNIFORMS*)."
  (let ((index (or (position name *flat-uniforms* :test #'string=)
                   (error "Uniforme inconnu : ~a." name))))
    `(aref (the (simple-array fixnum (*)) (shader-locations ,shader)) ,index)))

(defclass flat-shader (shader-program) ()
  (:documentation "Le shader propre compilé et ses emplacements d'uniformes."))

(defvar *flat-shader* nil "Shader propre compilé, ou NIL.")

(defun flat-shader ()
  "Le shader propre, compilé au premier appel et recompilé quand ses sources
changent (rechargement de ce fichier)."
  (let ((shader *flat-shader*))
    (if (and shader
             (eq (shader-vertex-source shader) *flat-vertex-shader*)
             (eq (shader-fragment-source shader) *flat-fragment-shader*)
             (= (length (shader-locations shader)) (length *flat-uniforms*)))
        shader
        (let ((id (compile-shader-program *flat-vertex-shader* *flat-fragment-shader*)))
          (when shader (%rl-unload-shader-program (shader-id shader)))
          (setf *flat-shader*
                (make-instance 'flat-shader
                               :id id
                               :vertex-source *flat-vertex-shader*
                               :fragment-source *flat-fragment-shader*
                               :locations (map '(simple-array fixnum (*))
                                               (lambda (name) (%rl-get-location-uniform id name))
                                               *flat-uniforms*)))))))

(defun white-texture ()
  "Id de la texture blanche de 1 × 1 de raylib : pour dessiner sans texture."
  (%rl-get-texture-id-default))

(defun use-flat-shader (camera light-x light-y light-z &optional (light 0.75f0) (ambient 0.35f0))
  "Active le shader propre pour CAMERA (après CAMERA-UPDATE). La lumière vient
de la direction (LIGHT-X LIGHT-Y LIGHT-Z) (vers la lumière, normalisée ici),
d'intensité LIGHT, plus une ambiante AMBIENT (gris, de 0 à 1). Renvoie le
shader, à passer à DRAW-MESH."
  (declare (type single-float light-x light-y light-z light ambient))
  (let ((shader (flat-shader)))
    (%rl-enable-shader (shader-id shader))
    (set-uniform-vec4s (flat-uniform shader "u_view_projection") (camera-view-projection camera) 4)
    (multiple-value-bind (x y z) (vec3-normalize light-x light-y light-z)
      (set-uniform-floats (flat-uniform shader "u_light_dir") +rl-uniform-vec3+ x y z))
    (set-uniform-floats (flat-uniform shader "u_light_color") +rl-uniform-vec3+ light light light)
    (set-uniform-floats (flat-uniform shader "u_ambient") +rl-uniform-vec3+ ambient ambient ambient)
    (set-uniform-int (flat-uniform shader "u_texture") 0)
    (%rl-active-texture-slot 0)
    shader))
