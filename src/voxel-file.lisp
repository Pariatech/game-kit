(in-package #:game-kit)

;;; Format .vxl : un modèle en S-expressions, lisible et comparable dans git.
;;;
;;; (:voxelite 2
;;;  :palette #(#xFF000000 ...)                       ; 256 couleurs ARGB
;;;  :parts ((:name "corps" :parent nil :size (8 12 4)
;;;           :pivot (4.0 0.0 2.0) :offset (0.0 6.0 0.0) :rotation (0.0 0.0 0.0 1.0)
;;;           :visible t :resolution 2                          ; finesse, omise si 1
;;;           :voxels ((y z (x0 count index) ...) ...))  ; suites par rangée ; rangées vides omises
;;;          (:name "tete" :parent "corps" ...))
;;;  :clips ((:name "marche" :duration 1.0 :loop t
;;;           :tracks (("bras" (0.0 :pos (0.0 0.0 0.0) :rot (0.0 0.0 0.0 1.0))   ; temps, déplacement,
;;;                            (0.5 :pos (0.0 1.0 0.0) :rot (0.38 0.0 0.0 0.92) :interp :step)))))
;;; (rotation ; :interp :smooth ou :step jusqu'à la clé suivante, :linear omis)
;;;
;;; Les noms de pièces sont uniques ; un parent est nommé et le précède. La
;;; lecture est sûre : pas d'évaluation (#.), pas de #S, #P ni #+, symboles lus
;;; dans un package jetable ; tout est validé avant de construire le modèle.

(defconstant +voxel-file-version+ 2
  "Version écrite. 2 : finesse par pièce (:resolution, omise si 1), pivot et
décalage en blocs. Une version 1 se lit comme une 2 où toute pièce est à 1.")

;;; Écriture

(defun write-voxel-part (part parent-name stream)
  (flet ((triple (a b c) (format nil "(~f ~f ~f)" a b c)))
    (format stream "~%  (:name ~s :parent ~:[nil~;~:*~s~] :size (~d ~d ~d)~%   :pivot ~a :offset ~a~%   :rotation (~{~f~^ ~}) :visible ~:[nil~;t~]~@[ :resolution ~d~]~%   :voxels ("
            (voxel-part-name part) parent-name
            (voxel-part-width part) (voxel-part-height part) (voxel-part-depth part)
            (triple (voxel-part-pivot-x part) (voxel-part-pivot-y part) (voxel-part-pivot-z part))
            (triple (voxel-part-offset-x part) (voxel-part-offset-y part) (voxel-part-offset-z part))
            (coerce (voxel-part-rotation part) 'list)
            (voxel-part-visible-p part)
            (let ((r (voxel-part-resolution part))) (unless (= r 1) r)))
    (let ((first-row t))
      (dotimes (y (voxel-part-height part))
        (dotimes (z (voxel-part-depth part))
          (let ((runs '()) (x 0) (w (voxel-part-width part)))
            (loop while (< x w)
                  do (let ((index (voxel-part-voxel part x y z)))
                       (if (zerop index)
                           (incf x)
                           (let ((start x))
                             (loop while (and (< x w) (= index (voxel-part-voxel part x y z)))
                                   do (incf x))
                             (push (list start (- x start) index) runs)))))
            (when runs
              (format stream "~:[~%    ~;~](~d ~d~{ (~{~d~^ ~})~})" first-row y z (nreverse runs))
              (setf first-row nil))))))
    (format stream "))")))

(defun write-voxel-clip (clip stream first)
  (format stream "~:[~%  ~;~](:name ~s :duration ~f :loop ~:[nil~;t~]~%   :tracks ("
          first (voxel-clip-name clip) (voxel-clip-duration clip) (voxel-clip-loop-p clip))
  (loop for track across (voxel-clip-tracks clip)
        for first-track = t then nil
        do (format stream "~:[~%    ~;~](~s" first-track (voxel-track-part track))
           (loop for key across (voxel-track-keys track)
                 do (format stream "~%     (~f :pos (~f ~f ~f) :rot (~{~f~^ ~})~@[ :interp ~(~s~)~])"
                            (voxel-key-time key) (voxel-key-x key) (voxel-key-y key) (voxel-key-z key)
                            (coerce (voxel-key-rotation key) 'list)
                            (let ((mode (voxel-key-interpolation key)))
                              (unless (eq mode :linear) mode))))
           (format stream ")"))
  (format stream "))"))

(defun write-voxel-model (model destination)
  "Écrit MODEL au format .vxl dans DESTINATION : un flux, ou un chemin (le
fichier est remplacé). Erreur si deux pièces ont le même nom."
  (let ((parts (voxel-model-parts model)))
    (let ((names (map 'list #'voxel-part-name parts)))
      (unless (= (length names) (length (remove-duplicates names :test #'string=)))
        (error "Deux pièces ont le même nom : ~{~s~^, ~}." names)))
    (flet ((emit (stream)
             (with-standard-io-syntax
               (let ((*read-default-float-format* 'single-float))
                 (format stream "(:voxelite ~d~% :palette #(" +voxel-file-version+)
                 (let ((palette (voxel-model-palette model)))
                   (dotimes (i 256)
                     (cond ((zerop i))
                           ((zerop (mod i 8)) (format stream "~%   "))
                           (t (write-char #\Space stream)))
                     (format stream "#x~8,'0X" (aref palette i))))
                 (format stream ")~% :parts (")
                 (loop for part across parts
                       for parent = (voxel-part-parent part)
                       do (write-voxel-part part (unless (minusp parent)
                                                   (voxel-part-name (aref parts parent)))
                                            stream))
                 (format stream ")~% :clips (")
                 (loop for clip across (voxel-model-clips model)
                       for first = t then nil
                       do (write-voxel-clip clip stream first))
                 (format stream "))~%")))))
      (if (streamp destination)
          (emit destination)
          (with-open-file (stream destination :direction :output :if-exists :supersede
                                              :external-format :utf-8)
            (emit stream)))))
  destination)

;;; Lecture

(defun safe-voxel-readtable ()
  "Table de lecture standard sans les macros # qui construisent ou évaluent."
  (let ((readtable (copy-readtable nil)))
    (dolist (char '(#\. #\S #\s #\P #\p #\+ #\- #\A #\a #\C #\c #\= #\#))
      (set-dispatch-macro-character
       #\# char (lambda (stream sub-char argument)
                  (declare (ignore stream argument))
                  (error "Syntaxe #~a refusée dans un fichier .vxl." sub-char))
       readtable))
    readtable))

(defun read-voxel-form (stream)
  "Lit une forme de STREAM sans rien évaluer ; les symboles vont dans un
package jetable (NIL et T restent ceux de CL)."
  (let ((package (make-package (format nil "VOXEL-FILE-~d" (random most-positive-fixnum))
                               :use '())))
    (import '(nil t) package)
    (unwind-protect
         (with-standard-io-syntax
           (let ((*read-eval* nil)
                 (*package* package)
                 (*readtable* (safe-voxel-readtable))
                 (*read-default-float-format* 'single-float))
             (read stream)))
      (delete-package package))))

(defun voxel-file-error (format-control &rest arguments)
  (error "Fichier .vxl invalide : ~?" format-control arguments))

(defun plist-value (plist key)
  (loop for (k v) on plist by #'cddr
        when (eq k key) return v))

(defun real-triple (value what)
  (unless (and (listp value) (= 3 (length value)) (every #'realp value))
    (voxel-file-error "~a doit être une liste de trois nombres : ~s." what value))
  (mapcar (lambda (v) (float v 1f0)) value))

(defun parse-voxel-part (form previous-names)
  "Une pièce depuis sa forme ; PREVIOUS-NAMES : noms des pièces déjà lues, dans
l'ordre. Renvoie la pièce et l'index de son parent (-1 pour une racine)."
  (unless (and (listp form) (evenp (length form)))
    (voxel-file-error "pièce mal formée."))
  (let ((name (plist-value form :name))
        (parent (plist-value form :parent))
        (size (plist-value form :size)))
    (unless (stringp name) (voxel-file-error "nom de pièce manquant."))
    (when (member name previous-names :test #'string=)
      (voxel-file-error "deux pièces nommées ~s." name))
    (unless (and (listp size) (= 3 (length size))
                 (every (lambda (s) (typep s `(integer 1 ,+voxel-max-size+))) size))
      (voxel-file-error "taille de ~s invalide : ~s." name size))
    (let ((parent-index (cond ((null parent) -1)
                              ((and (stringp parent)
                                    (position parent previous-names :test #'string=)))
                              (t (voxel-file-error "parent ~s de ~s inconnu ou placé après."
                                                   parent name))))
          (part (destructuring-bind (w h d) size
                  (make-voxel-part name w h d
                                   :resolution (let ((r (or (plist-value form :resolution) 1)))
                                                 (unless (member r *voxel-resolutions*)
                                                   (voxel-file-error "finesse de ~s invalide : ~s." name r))
                                                 r)
                                   :pivot (real-triple (or (plist-value form :pivot) '(0 0 0)) "pivot")
                                   :offset (real-triple (or (plist-value form :offset) '(0 0 0))
                                                        "offset")))))
      (let ((rotation (or (plist-value form :rotation) '(0 0 0 1))))
        (unless (and (listp rotation) (= 4 (length rotation)) (every #'realp rotation))
          (voxel-file-error "rotation de ~s invalide : ~s." name rotation))
        (destructuring-bind (x y z w) (mapcar (lambda (v) (float v 1f0)) rotation)
          (quat-normalize! (quat-set! (voxel-part-rotation part) x y z w))))
      (setf (voxel-part-visible-p part) (if (member :visible form) (plist-value form :visible) t))
      (let ((rows (plist-value form :voxels)))
        (unless (listp rows) (voxel-file-error "voxels de ~s mal formés." name))
        (dolist (row rows)
          (unless (and (listp row) (>= (length row) 2) (integerp (first row)) (integerp (second row)))
            (voxel-file-error "rangée de ~s mal formée : ~s." name row))
          (destructuring-bind (y z &rest runs) row
            (dolist (run runs)
              (unless (and (listp run) (= 3 (length run)) (every #'integerp run)
                           (<= 1 (second run)) (<= 0 (third run) 255))
                (voxel-file-error "suite de ~s mal formée : ~s." name run))
              (destructuring-bind (x0 count index) run
                (unless (and (voxel-part-in-bounds-p part x0 y z)
                             (voxel-part-in-bounds-p part (+ x0 count -1) y z))
                  (voxel-file-error "suite de ~s hors de la pièce : ~s en (~d ~d)." name run y z))
                (loop for x from x0 below (+ x0 count)
                      do (setf (voxel-part-voxel part x y z) index)))))))
      (values part parent-index))))

(defun parse-voxel-clip (form part-names previous-names)
  "Un clip depuis sa forme ; ses pistes doivent nommer des pièces de PART-NAMES."
  (unless (and (listp form) (evenp (length form)))
    (voxel-file-error "clip mal formé."))
  (let ((name (plist-value form :name))
        (duration (plist-value form :duration))
        (tracks (plist-value form :tracks)))
    (unless (stringp name) (voxel-file-error "nom de clip manquant."))
    (when (member name previous-names :test #'string=)
      (voxel-file-error "deux clips nommés ~s." name))
    (unless (and (realp duration) (plusp duration))
      (voxel-file-error "durée du clip ~s invalide : ~s." name duration))
    (unless (listp tracks) (voxel-file-error "pistes du clip ~s mal formées." name))
    (make-voxel-clip
     name duration
     :loop (plist-value form :loop)
     :tracks (loop for track in tracks
                   collect (progn
                             (unless (and (consp track) (stringp (first track)) (listp (rest track)))
                               (voxel-file-error "piste du clip ~s mal formée : ~s." name track))
                             (unless (member (first track) part-names :test #'string=)
                               (voxel-file-error "piste du clip ~s pour une pièce inconnue : ~s."
                                                 name (first track)))
                             (when (> (count (first track) tracks :key #'first :test #'equal) 1)
                               (voxel-file-error "deux pistes pour ~s dans le clip ~s." (first track) name))
                             (make-voxel-track
                              (first track)
                              (loop for key in (rest track)
                                    collect (progn
                                              (unless (and (consp key) (realp (first key))
                                                           (<= 0 (first key)) (evenp (length (rest key))))
                                                (voxel-file-error "image clé mal formée dans ~s : ~s." name key))
                                              (let ((rot (or (plist-value (rest key) :rot) '(0 0 0 1)))
                                                    (interp (or (plist-value (rest key) :interp) :linear)))
                                                (unless (and (listp rot) (= 4 (length rot)) (every #'realp rot))
                                                  (voxel-file-error "rotation invalide dans ~s : ~s." name rot))
                                                (unless (typep interp 'voxel-interpolation)
                                                  (voxel-file-error "interpolation invalide dans ~s : ~s." name interp))
                                                (make-voxel-key (first key)
                                                                :interpolation interp
                                                                :offset (real-triple (or (plist-value (rest key) :pos)
                                                                                         '(0 0 0))
                                                                                     "pos")
                                                                :rotation rot))))))))))

(defun parse-voxel-model (form)
  "Un modèle depuis la forme lue d'un fichier .vxl, validée."
  (unless (and (consp form) (eq (first form) :voxelite))
    (voxel-file-error "ce n'est pas un modèle voxelite."))
  (unless (member (second form) '(1 2))
    (voxel-file-error "version ~s inconnue (attendue : 1 ou ~d)." (second form) +voxel-file-version+))
  (let ((plist (cddr form))
        (model (make-voxel-model)))
    (unless (evenp (length plist)) (voxel-file-error "propriétés mal formées."))
    (let ((palette (plist-value plist :palette)))
      (unless (and (vectorp palette) (= 256 (length palette))
                   (every (lambda (c) (typep c '(unsigned-byte 32))) palette))
        (voxel-file-error "la palette doit avoir 256 couleurs ARGB."))
      (replace (voxel-model-palette model) palette))
    (let ((names '()))
      (dolist (part-form (plist-value plist :parts))
        (multiple-value-bind (part parent) (parse-voxel-part part-form (reverse names))
          (voxel-model-add-part model part (unless (minusp parent) parent))
          (push (voxel-part-name part) names)))
      (let ((clip-names '())
            (clips (plist-value plist :clips)))
        (unless (listp clips) (voxel-file-error "clips mal formés."))
        (dolist (clip-form clips)
          (let ((clip (parse-voxel-clip clip-form names clip-names)))
            (voxel-model-add-clip model clip)
            (push (voxel-clip-name clip) clip-names)))))
    model))

(defun read-voxel-model (source)
  "Lit un modèle .vxl depuis SOURCE : un flux, ou un chemin."
  (parse-voxel-model
   (if (streamp source)
       (read-voxel-form source)
       (with-open-file (stream source :external-format :utf-8)
         (read-voxel-form stream)))))
