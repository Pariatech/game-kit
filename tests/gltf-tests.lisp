(in-package #:game-kit/tests)

(def-suite gltf :description "Lecture glTF, pose animée.")
(in-suite gltf)

;;; Un petit glTF écrit à la main : « corps » (un triangle, à (0 1 0)) et son
;;; enfant « bras » (à +1 en X, sans maillage) ; l'animation « salut » tourne le
;;; bras de 90° autour de Z en LINEAR (0 à 1 s) et monte le corps d'un palier à
;;; 0,5 s (STEP) ; « rebond » monte le corps en CUBICSPLINE.

(defun le-floats (values)
  (let ((out (make-array (* 4 (length values)) :element-type '(unsigned-byte 8))))
    (loop for v in values
          for i from 0 by 4
          do (let ((bits (ldb (byte 32 0) (sb-kernel:single-float-bits (float v 1f0)))))
               (dotimes (k 4) (setf (aref out (+ i k)) (ldb (byte 8 (* 8 k)) bits)))))
    out))

(defun le-u16s (values)
  (let ((out (make-array (* 2 (length values)) :element-type '(unsigned-byte 8))))
    (loop for v in values
          for i from 0 by 2
          do (setf (aref out i) (ldb (byte 8 0) v) (aref out (1+ i)) (ldb (byte 8 8) v)))
    out))

(defun encode-base64 (octets)
  (let ((alphabet "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"))
    (with-output-to-string (out)
      (loop for i from 0 below (length octets) by 3
            do (let* ((n (min 3 (- (length octets) i)))
                      (bits (loop for k below 3
                                  sum (ash (if (< k n) (aref octets (+ i k)) 0) (* 8 (- 2 k))))))
                 (dotimes (k 4)
                   (write-char (if (<= k n) (char alphabet (ldb (byte 6 (* 6 (- 3 k))) bits)) #\=) out)))))))

(defun sample-gltf-parts ()
  "Le tampon binaire et la liste des vues (début longueur) du glTF d'essai."
  (let* ((s (float (sqrt 0.5d0) 1f0))
         (chunks (list (le-floats '(0 0 0  1 0 0  0 1 0))          ; 0 positions
                       (le-floats '(1 0 0  0 1 0  0 0 1))          ; 1 couleurs
                       (le-u16s '(0 1 2 0))                        ; 2 indices (+ bourrage)
                       (le-floats '(0 1))                          ; 3 temps du bras
                       (le-floats (list 0 0 0 1  0 0 s s))         ; 4 rotations
                       (le-floats '(0 0.5))                        ; 5 temps du corps
                       (le-floats '(0 1 0  0 2 0))                 ; 6 translations
                       ;; 7 rebond : (entrée valeur sortie) × 2 clés, tangentes nulles.
                       (le-floats '(0 0 0  0 1 0  0 0 0   0 0 0  0 3 0  0 0 0))))
         (bin (apply #'concatenate '(vector (unsigned-byte 8)) chunks))
         (views (loop with start = 0
                      for chunk in chunks
                      collect (list start (length chunk))
                      do (incf start (length chunk)))))
    (values (coerce bin '(simple-array (unsigned-byte 8) (*))) views)))

(defun sample-gltf-json (uri)
  (multiple-value-bind (bin views) (sample-gltf-parts)
    (format nil "{\"asset\":{\"version\":\"2.0\"},
\"buffers\":[{~@[\"uri\":\"~a\",~]\"byteLength\":~d}],
\"bufferViews\":[~{~{{\"buffer\":0,\"byteOffset\":~d,\"byteLength\":~d}~}~^,~}],
\"accessors\":[
 {\"bufferView\":0,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\"},
 {\"bufferView\":1,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\"},
 {\"bufferView\":2,\"componentType\":5123,\"count\":3,\"type\":\"SCALAR\"},
 {\"bufferView\":3,\"componentType\":5126,\"count\":2,\"type\":\"SCALAR\"},
 {\"bufferView\":4,\"componentType\":5126,\"count\":2,\"type\":\"VEC4\"},
 {\"bufferView\":5,\"componentType\":5126,\"count\":2,\"type\":\"SCALAR\"},
 {\"bufferView\":6,\"componentType\":5126,\"count\":2,\"type\":\"VEC3\"},
 {\"bufferView\":7,\"componentType\":5126,\"count\":6,\"type\":\"VEC3\"}],
\"materials\":[{\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.5,1,1,1]}}],
\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"COLOR_0\":1},\"indices\":2,\"material\":0}]}],
\"nodes\":[{\"name\":\"corps\",\"translation\":[0,1,0],\"mesh\":0,\"children\":[1]},
           {\"name\":\"bras\",\"translation\":[1,0,0]}],
\"animations\":[
 {\"name\":\"salut\",\"extras\":{\"loop\":false},
  \"samplers\":[{\"input\":3,\"output\":4},{\"input\":5,\"output\":6,\"interpolation\":\"STEP\"}],
  \"channels\":[{\"sampler\":0,\"target\":{\"node\":1,\"path\":\"rotation\"}},
                {\"sampler\":1,\"target\":{\"node\":0,\"path\":\"translation\"}}]},
 {\"name\":\"rebond\",
  \"samplers\":[{\"input\":3,\"output\":7,\"interpolation\":\"CUBICSPLINE\"}],
  \"channels\":[{\"sampler\":0,\"target\":{\"node\":0,\"path\":\"translation\"}}]}]}"
            uri (length bin) views)))

(defun scratch-file (name)
  (let ((path (merge-pathnames name (uiop:ensure-directory-pathname
                                     (merge-pathnames "game-kit-tests/" (uiop:temporary-directory))))))
    (ensure-directories-exist path)
    path))

(defun write-octets (path octets)
  (with-open-file (out path :element-type '(unsigned-byte 8) :direction :output :if-exists :supersede)
    (write-sequence octets out))
  path)

(defun u32 (n) (let ((o (make-array 4 :element-type '(unsigned-byte 8))))
                 (dotimes (k 4 o) (setf (aref o k) (ldb (byte 8 (* 8 k)) n)))))

(defun write-sample-glb (path)
  (let* ((json (sb-ext:string-to-octets (sample-gltf-json nil) :external-format :utf-8))
         (json (concatenate '(vector (unsigned-byte 8)) json
                            (make-array (mod (- (length json)) 4) :initial-element 32)))
         (bin (sample-gltf-parts))
         (bin (concatenate '(vector (unsigned-byte 8)) bin (make-array (mod (- (length bin)) 4) :initial-element 0))))
    (write-octets path (concatenate '(vector (unsigned-byte 8))
                                    (u32 #x46546C67) (u32 2) (u32 (+ 12 8 (length json) 8 (length bin)))
                                    (u32 (length json)) (u32 #x4E4F534A) json
                                    (u32 (length bin)) (u32 #x004E4942) bin))))

(defun gltf-near-p (expected actual &optional (epsilon 1e-4))
  (every (lambda (a b) (< (abs (- a b)) epsilon)) expected actual))

(defun posed-point (pose node x y z)
  (multiple-value-list (game-kit:mat4-transform-point (game-kit:gltf-pose-matrix pose node)
                                                     (float x 1f0) (float y 1f0) (float z 1f0))))

(defun check-sample-scene (scene)
  (is (equal '("corps" "bras") (map 'list #'game-kit:gltf-node-name (game-kit:gltf-scene-nodes scene))))
  (is (= 0 (game-kit:gltf-node-parent (aref (game-kit:gltf-scene-nodes scene) 1))))
  (let ((primitive (aref (aref (game-kit:gltf-scene-meshes scene) 0) 0)))
    (is (= 3 (game-kit:gltf-primitive-vertex-count primitive)))
    (is (equalp #(0 1 2) (game-kit:gltf-primitive-indices primitive)))
    (is (gltf-near-p '(0 1 0 1) (coerce (subseq (game-kit:gltf-primitive-colors primitive) 4 8) 'list))
        "COLOR_0 en RGB : alpha 1."))
  (is (equal '("salut" "rebond") (game-kit:gltf-animation-names scene)))
  (is (= 1f0 (game-kit:gltf-animation-duration (game-kit:gltf-scene-animation scene "salut")))))

(test gltf-reads-embedded-and-glb
  (let ((json (scratch-file "essai.gltf")))
    (multiple-value-bind (bin) (sample-gltf-parts)
      (with-open-file (out json :direction :output :if-exists :supersede :external-format :utf-8)
        (write-string (sample-gltf-json (format nil "data:application/octet-stream;base64,~a"
                                                (encode-base64 bin)))
                      out))
      (check-sample-scene (game-kit:read-gltf json))
      ;; Tampon dans un fichier à côté.
      (write-octets (scratch-file "essai donnees.bin") bin)
      (with-open-file (out json :direction :output :if-exists :supersede :external-format :utf-8)
        (write-string (sample-gltf-json "essai%20donnees.bin") out))
      (check-sample-scene (game-kit:read-gltf json))))
  (check-sample-scene (game-kit:read-gltf (write-sample-glb (scratch-file "essai.glb")))))

(test gltf-rejects-bad-files
  (flet ((rejected-p (text)
           (let ((path (scratch-file "mauvais.gltf")))
             (with-open-file (out path :direction :output :if-exists :supersede)
               (write-string text out))
             (handler-case (progn (game-kit:read-gltf path) nil)
               (game-kit:gltf-error () t)))))
    (is (rejected-p "pas du json"))
    (is (rejected-p "{\"asset\":{\"version\":\"1.0\"}}"))
    (is (rejected-p "{\"asset\":{\"version\":\"2.0\"},\"nodes\":[{\"children\":[0]}]}"))
    (is (not (rejected-p "{\"asset\":{\"version\":\"2.0\"}}")) "Vide, mais valide.")))

(test gltf-pose-follows-animations
  (let* ((scene (game-kit:read-gltf (write-sample-glb (scratch-file "essai.glb"))))
         (pose (game-kit:make-gltf-pose scene))
         (salut (game-kit:gltf-scene-animation scene "salut"))
         (rebond (game-kit:gltf-scene-animation scene "rebond")))
    (is (gltf-near-p '(1 1 0) (posed-point pose 1 0 0 0)) "Au repos : le bras en (1 1 0).")
    ;; À 1 s : corps monté (palier depuis 0,5 s), bras tourné de 90° autour de Z.
    (game-kit:gltf-pose-evaluate! pose scene salut 1f0)
    (is (gltf-near-p '(1 3 0) (posed-point pose 1 1 0 0)))
    (game-kit:gltf-pose-evaluate! pose scene salut 0.49f0)
    (is (gltf-near-p '(0 1 0) (posed-point pose 0 0 0 0)) "Palier : la valeur de la clé jusqu'à la suivante.")
    (game-kit:gltf-pose-evaluate! pose scene salut 0.5f0)
    (multiple-value-bind (x y) (values-list (posed-point pose 1 1 0 0))
      (is (gltf-near-p (list (+ 1 (cos (/ pi 4))) (+ 2 (sin (/ pi 4)))) (list x y)) "45° à mi-chemin."))
    (game-kit:gltf-pose-evaluate! pose scene salut 3f0)
    (is (gltf-near-p '(1 3 0) (posed-point pose 1 1 0 0)) "Sans boucle : bornée à la fin.")
    (is (game-kit:gltf-animation-loop rebond) "Boucle par défaut.")
    ;; Hermite à tangentes nulles : 1 + 2 × smoothstep.
    (game-kit:gltf-pose-evaluate! pose scene rebond 1.25f0)
    (is (gltf-near-p (list 0 (+ 1 (* 2 0.15625)) 0) (posed-point pose 0 0 0 0)))
    (is (gltf-near-p '(0 1.3125 0 1 2.3125 0) (multiple-value-list (game-kit:gltf-scene-bounds scene pose))))
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 1000)
        (game-kit:gltf-pose-evaluate! pose scene salut (* i 0.01f0)))
      (is (< (- (sb-ext:get-bytes-consed) before) 65536) "Sans allocation."))))

(test gltf-primitive-fills-a-builder
  (let* ((scene (game-kit:read-gltf (write-sample-glb (scratch-file "essai.glb"))))
         (primitive (aref (aref (game-kit:gltf-scene-meshes scene) 0) 0))
         (builder (game-kit:make-mesh-builder 1)))
    (game-kit:fill-primitive-builder builder primitive (aref (game-kit:gltf-scene-materials scene) 0))
    (is (= 3 (game-kit:builder-vertex-count builder)))
    (is (= 3 (game-kit:builder-index-count builder)))
    ;; Couleur du premier sommet : (1 0 0) × facteur (0,5 1 1).
    (is (gltf-near-p '(0.5 0 0) (coerce (subseq (game-kit::builder-vertices builder) 5 8) 'list)))))
