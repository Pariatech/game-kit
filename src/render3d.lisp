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
;;; - CAMERA3D : position, lacet, tangage, et ses matrices ;
;;; - le shader PS1 : arrondi des sommets, texture affine, brouillard.
;;;
;;; Une image : BEGIN-3D, USE-PS1-SHADER, DRAW-MESH (autant que voulu), END-3D,
;;; puis BLIT-RENDER-TARGET. Thread principal seulement, comme tout raylib.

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
;;; RGB (3), soit 8 flottants. Indices sur 16 bits (rlDrawVertexArrayElements
;;; dessine en GL_UNSIGNED_SHORT) : 65 536 sommets au plus par maillage.

(defconstant +vertex-floats+ 8)
(defconstant +vertex-bytes+ (* 4 +vertex-floats+))
(defconstant +max-mesh-vertices+ 65536)

(deftype vertex-array () '(simple-array single-float (*)))
(deftype index-array () '(simple-array (unsigned-byte 16) (*)))

(defclass mesh-builder ()
  ((vertices :initarg :vertices :reader builder-vertices :type vertex-array)
   (indices :initarg :indices :reader builder-indices :type index-array)
   (vertex-count :initform 0 :accessor builder-vertex-count :type fixnum)
   (index-count :initform 0 :accessor builder-index-count :type fixnum))
  (:documentation "Sommets et indices en construction, dans des tableaux de
taille fixe alloués une fois."))

(defun make-mesh-builder (max-quads)
  "Constructeur pour MAX-QUADS quadrilatères (4 sommets et 6 indices chacun)."
  (assert (<= (* 4 max-quads) +max-mesh-vertices+) (max-quads)
          "~d quads dépassent ~d sommets." max-quads +max-mesh-vertices+)
  (make-instance 'mesh-builder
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
(defun %put-vertex (vertices base x y z u v r g b)
  (declare (type vertex-array vertices) (type fixnum base)
           (type single-float x y z u v r g b)
           (optimize speed (safety 0)))
  (setf (aref vertices base) x
        (aref vertices (+ base 1)) y
        (aref vertices (+ base 2)) z
        (aref vertices (+ base 3)) u
        (aref vertices (+ base 4)) v
        (aref vertices (+ base 5)) r
        (aref vertices (+ base 6)) g
        (aref vertices (+ base 7)) b))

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
couleur RGB (0 à 1) multiplie la texture."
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
    (%put-vertex vertices base x0 y0 z0 u0 v1 r g b)
    (%put-vertex vertices (+ base 8) x1 y1 z1 u1 v1 r g b)
    (%put-vertex vertices (+ base 16) x2 y2 z2 u1 v0 r g b)
    (%put-vertex vertices (+ base 24) x3 y3 z3 u0 v0 r g b)
    (setf (aref indices index) first
          (aref indices (+ index 1)) (+ first 1)
          (aref indices (+ index 2)) (+ first 2)
          (aref indices (+ index 3)) first
          (aref indices (+ index 4)) (+ first 2)
          (aref indices (+ index 5)) (+ first 3))
    (setf (builder-vertex-count builder) (+ first 4)
          (builder-index-count builder) (+ index 6)))
  (values))

(defun builder-face (builder cx cy cz nx ny nz half-width half-height u0 v0 u1 v1 r g b
                     &optional (divisions 1))
  "Ajoute un quadrilatère de centre C, tourné vers la normale N (un axe : un
seul de NX NY NZ vaut ±1), de demi-largeur HALF-WIDTH et demi-hauteur
HALF-HEIGHT. Une face verticale a le haut de sa texture vers +Y ; une face
horizontale, vers -Z si elle regarde en haut, vers +Z si elle regarde en bas.
DIVISIONS : la face est découpée en DIVISIONS × DIVISIONS quads, la texture
répartie entre eux (moins de déformation affine, voir *AFFINE-FADE-START*)."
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

;;; Maillage sur le GPU

(defclass mesh ()
  ((vao :initarg :vao :reader mesh-vao)
   (vbo :initarg :vbo :reader mesh-vbo)
   (ebo :initarg :ebo :reader mesh-ebo)
   (index-count :initarg :index-count :accessor mesh-index-count :type fixnum)
   (max-vertices :initarg :max-vertices :reader mesh-max-vertices)))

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
                 (%rl-load-vertex-buffer pointer (* 4 vertex-floats) dynamic))))
      (%rl-set-vertex-attribute 0 3 +rl-float+ nil +vertex-bytes+ 0)
      (%rl-enable-vertex-attribute 0)
      (%rl-set-vertex-attribute 1 2 +rl-float+ nil +vertex-bytes+ 12)
      (%rl-enable-vertex-attribute 1)
      (%rl-set-vertex-attribute 2 3 +rl-float+ nil +vertex-bytes+ 20)
      (%rl-enable-vertex-attribute 2)
      (let ((ebo (with-array-pointer (pointer indices)
                   (%rl-load-vertex-buffer-element pointer (* 2 (max 1 index-count)) nil))))
        (%rl-disable-vertex-array)
        (make-instance 'mesh :vao vao :vbo vbo :ebo ebo
                             :index-count (builder-index-count builder)
                             :max-vertices (floor (length vertices) +vertex-floats+))))))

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

(defparameter *render-height* 270
  "Hauteur de la scène 3D en pixels. La largeur suit les proportions de la fenêtre.")

(defun render-target-size ()
  "Largeur et hauteur de la cible pour la fenêtre courante."
  (let ((height *render-height*))
    (values (max 1 (round (* height *window-width*) (max 1 *window-height*))) height)))

(defun begin-3d (target r g b)
  "Vide le lot 2D de rlgl, dessine désormais dans TARGET, l'efface en (R G B) et
active le test de profondeur."
  (%rl-draw-render-batch-active)
  (%rl-enable-framebuffer (target-fbo target))
  (%rl-viewport 0 0 (target-width target) (target-height target))
  (%rl-clear-color r g b 255)
  (%rl-enable-depth-mask)
  (%rl-clear-screen-buffers)
  (%rl-enable-depth-test))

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
   (view-projection :initform (make-mat4) :reader camera-view-projection))
  (:documentation "Caméra à la première personne. CAMERA-UPDATE calcule ses
matrices pour une image."))

(defun camera-update (camera aspect)
  "Recalcule vue, projection et leur produit pour le rapport largeur/hauteur ASPECT."
  (declare (type single-float aspect))
  (let ((x (camera-x camera)) (y (camera-y camera)) (z (camera-z camera)))
    (multiple-value-bind (fx fy fz) (yaw-pitch-forward (camera-yaw camera) (camera-pitch camera))
      (mat4-look-at! (camera-view camera) x y z (+ x fx) (+ y fy) (+ z fz) 0f0 1f0 0f0))
    (mat4-perspective! (camera-projection camera) (camera-fov camera) aspect
                       (camera-near camera) (camera-far camera))
    (mat4-mul! (camera-view-projection camera) (camera-projection camera) (camera-view camera))
    camera))

(defun camera-right (camera)
  "Vecteur droite horizontal de la caméra (X Z), de longueur 1."
  (let ((yaw (camera-yaw camera)))
    (values (cos yaw) (sin yaw))))

;;; Shader PS1
;;;
;;; Les matrices passent en quatre vec4 (colonnes) : rlSetUniformMatrix prend une
;;; Matrix par valeur, et glUniformMatrix4fv n'est pas exporté par la
;;; bibliothèque OpenGL de Windows.

(defparameter *ps1-vertex-shader* "#version 330
layout(location = 0) in vec3 a_position;
layout(location = 1) in vec2 a_uv;
layout(location = 2) in vec3 a_color;
uniform vec4 u_mvp[4];
uniform vec2 u_snap;
uniform vec2 u_fog;
out vec2 v_uv;
out vec3 v_uv_affine;
out vec3 v_color;
out float v_fog;
void main() {
  mat4 mvp = mat4(u_mvp[0], u_mvp[1], u_mvp[2], u_mvp[3]);
  vec4 clip = mvp * vec4(a_position, 1.0);
  // Sommets arrondis à la grille des pixels de la cible.
  if (clip.w > 0.0) {
    vec2 ndc = clip.xy / clip.w;
    clip.xy = floor(ndc * u_snap + 0.5) / u_snap * clip.w;
  }
  gl_Position = clip;
  v_uv = a_uv;
  // Texture affine : UV × w et w, interpolés en perspective puis divisés,
  // donnent l'interpolation linéaire à l'écran ; z garde la profondeur vraie.
  v_uv_affine = vec3(a_uv * clip.w, clip.w);
  v_color = a_color;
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
out vec4 frag_color;
void main() {
  // Près de la caméra, texture correcte : un triangle dont un sommet est derrière
  // la caméra n'a pas d'interpolation affine sensée (UV extrapolés).
  float depth = v_uv_affine.z;
  float affine = u_affine * smoothstep(u_affine_fade.x, u_affine_fade.y, depth);
  vec4 texel = texture(u_texture, mix(v_uv, v_uv_affine.xy / depth, affine));
  if (texel.a < 0.5) discard;
  frag_color = vec4(mix(texel.rgb * v_color, u_fog_color, v_fog), 1.0);
}
")

(defclass ps1-shader ()
  ((id :initarg :id :reader shader-id)
   (vertex-source :initarg :vertex-source :reader shader-vertex-source)
   (fragment-source :initarg :fragment-source :reader shader-fragment-source)
   (mvp :initarg :mvp :reader shader-mvp-location)
   (snap :initarg :snap :reader shader-snap-location)
   (fog :initarg :fog :reader shader-fog-location)
   (fog-color :initarg :fog-color :reader shader-fog-color-location)
   (affine :initarg :affine :reader shader-affine-location)
   (affine-fade :initarg :affine-fade :reader shader-affine-fade-location)
   (texture :initarg :texture :reader shader-texture-location)))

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
             (eq (shader-fragment-source shader) *ps1-fragment-shader*))
        shader
        (let ((id (compile-shader-program *ps1-vertex-shader* *ps1-fragment-shader*)))
          (when shader (%rl-unload-shader-program (shader-id shader)))
          (flet ((location (name) (%rl-get-location-uniform id name)))
            (setf *ps1-shader*
                  (make-instance 'ps1-shader
                                 :id id
                                 :vertex-source *ps1-vertex-shader*
                                 :fragment-source *ps1-fragment-shader*
                                 :mvp (location "u_mvp") :snap (location "u_snap")
                                 :fog (location "u_fog") :fog-color (location "u_fog_color")
                                 :affine (location "u_affine")
                                 :affine-fade (location "u_affine_fade")
                                 :texture (location "u_texture"))))))))

(defvar *uniform-scratch* (make-array 4 :element-type 'single-float :initial-element 0f0)
  "Tampon des petits uniformes (vec2, vec3, float).")
(defvar *uniform-int-scratch* (make-array 1 :element-type '(signed-byte 32) :initial-element 0))

(defun set-uniform-floats (location type x &optional (y 0f0) (z 0f0) (w 0f0))
  (let ((values *uniform-scratch*))
    (declare (type (simple-array single-float (4)) values))
    (setf (aref values 0) x (aref values 1) y (aref values 2) z (aref values 3) w)
    (with-array-pointer (pointer values)
      (%rl-set-uniform location pointer type 1))))

(defun set-uniform-matrix (location matrix)
  "Envoie MATRIX (MAT4) à un uniforme vec4[4]."
  (declare (type mat4 matrix))
  (with-array-pointer (pointer matrix)
    (%rl-set-uniform location pointer +rl-uniform-vec4+ 4)))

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

(defun use-ps1-shader (target fog-r fog-g fog-b)
  "Active le shader PS1 pour TARGET, avec un brouillard de couleur FOG (0 à 1).
Renvoie le shader, à passer à DRAW-MESH."
  (let ((shader (ps1-shader)))
    (%rl-enable-shader (shader-id shader))
    (set-uniform-floats (shader-snap-location shader) +rl-uniform-vec2+
                        (* 0.5f0 (target-width target)) (* 0.5f0 (target-height target)))
    (set-uniform-floats (shader-fog-location shader) +rl-uniform-vec2+
                        (float *fog-start* 1f0) (float *fog-end* 1f0))
    (set-uniform-floats (shader-fog-color-location shader) +rl-uniform-vec3+ fog-r fog-g fog-b)
    (set-uniform-floats (shader-affine-location shader) +rl-uniform-float+
                        (float *affine-textures* 1f0))
    (set-uniform-floats (shader-affine-fade-location shader) +rl-uniform-vec2+
                        (float *affine-fade-start* 1f0) (float *affine-fade-end* 1f0))
    (let ((slot *uniform-int-scratch*))
      (setf (aref slot 0) 0)
      (with-array-pointer (pointer slot)
        (%rl-set-uniform (shader-texture-location shader) pointer +rl-uniform-int+ 1)))
    (%rl-active-texture-slot 0)
    shader))

(defun draw-mesh (shader mesh texture mvp)
  "Dessine MESH avec la texture d'id TEXTURE et la matrice MVP (projection × vue
× modèle). Après USE-PS1-SHADER."
  (let ((count (mesh-index-count mesh)))
    (when (plusp count)
      (set-uniform-matrix (shader-mvp-location shader) mvp)
      (%rl-enable-texture texture)
      (%rl-enable-vertex-array (mesh-vao mesh))
      (%rl-draw-vertex-array-elements 0 count (cffi:null-pointer)))))
