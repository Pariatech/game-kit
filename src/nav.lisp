(in-package #:game-kit)

;;; Navigation sur un plan de colonnes (X Z) : quelles colonnes voisines
;;; communiquent (8 directions), champs de flux (Dijkstra depuis un but : chaque
;;; colonne sait par où s'en approcher) et A* (un chemin d'une colonne à une
;;; autre). Le jeu dit quels pas sont franchissables (NAV-BUILD) ; les
;;; diagonales s'en déduisent, sans couper les coins. Tout est préalloué : une
;;; recherche n'alloue rien.
;;;
;;; Coûts en fixnum : 10 pour un pas droit, 14 pour une diagonale.

(deftype fixnum-array () '(simple-array fixnum (*)))

(declaim (type (simple-array fixnum (8)) +nav-dx+ +nav-dz+ +nav-cost+))
(sb-ext:defglobal +nav-dx+
    (make-array 8 :element-type 'fixnum :initial-contents '(1 -1 0 0 1 1 -1 -1)))
(sb-ext:defglobal +nav-dz+
    (make-array 8 :element-type 'fixnum :initial-contents '(0 0 1 -1 1 -1 1 -1)))
(sb-ext:defglobal +nav-cost+
    (make-array 8 :element-type 'fixnum :initial-contents '(10 10 10 10 14 14 14 14)))

(defconstant +nav-unreached+ most-positive-fixnum "Distance d'une colonne hors d'atteinte.")

(defstruct (nav-map (:constructor %make-nav-map))
  "Plan de navigation : LINKS a un bit par direction (+NAV-DX+ +NAV-DZ+) pour
chaque colonne X + WIDTH·Z. Le tas et les tableaux d'A* servent aux recherches."
  (width 0 :type fixnum)
  (depth 0 :type fixnum)
  (links (make-array 0 :element-type '(unsigned-byte 8)) :type (simple-array (unsigned-byte 8) (*)))
  ;; Tas binaire (insertions répétées, les entrées périmées sont sautées).
  (heap-cell (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (heap-key (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (heap-size 0 :type fixnum)
  ;; A* : coût depuis le départ, parent, et tampon de recherche (une recherche
  ;; n'efface rien : une colonne n'est à jour que si son tampon est le courant).
  (cost (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (parent (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (stamp (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (search 0 :type fixnum))

(defun make-nav-map (width depth)
  "Plan de WIDTH × DEPTH colonnes, sans passage."
  (let ((n (* width depth)))
    (%make-nav-map :width width :depth depth
                   :links (make-array n :element-type '(unsigned-byte 8) :initial-element 0)
                   ;; Une colonne entre au plus une fois par voisin.
                   :heap-cell (make-array (* 8 n) :element-type 'fixnum)
                   :heap-key (make-array (* 8 n) :element-type 'fixnum)
                   :cost (make-array n :element-type 'fixnum)
                   :parent (make-array n :element-type 'fixnum)
                   :stamp (make-array n :element-type 'fixnum :initial-element -1))))

(declaim (inline nav-index nav-inside-p))
(defun nav-index (nav x z)
  (+ x (* (nav-map-width nav) z)))

(defun nav-inside-p (nav x z)
  (and (< -1 x (nav-map-width nav)) (< -1 z (nav-map-depth nav))))

(defun nav-link-p (nav x z dx dz)
  "Vrai si l'on passe de la colonne (X Z) à sa voisine (DX DZ), -1 ≤ DX, DZ ≤ 1."
  (declare (type fixnum x z dx dz))
  (and (nav-inside-p nav x z)
       (loop for dir of-type fixnum below 8
             thereis (and (= dx (aref +nav-dx+ dir)) (= dz (aref +nav-dz+ dir))
                          (logbitp dir (aref (nav-map-links nav) (nav-index nav x z)))))))

(defun nav-build (nav step-p)
  "Remplit les passages : STEP-P (X Z DX DZ) dit si l'on passe de (X Z) à sa
voisine droite (DX DZ). Une diagonale passe si les deux chemins droits qui
l'encadrent passent (pas de coin coupé). Au chargement : alloue."
  (let ((width (nav-map-width nav)) (depth (nav-map-depth nav))
        (links (nav-map-links nav)))
    (fill links 0)
    (dotimes (z depth)
      (dotimes (x width)
        (dotimes (dir 4)
          (let ((nx (+ x (aref +nav-dx+ dir))) (nz (+ z (aref +nav-dz+ dir))))
            (when (and (nav-inside-p nav nx nz)
                       (funcall step-p x z (aref +nav-dx+ dir) (aref +nav-dz+ dir)))
              (setf (aref links (nav-index nav x z))
                    (logior (aref links (nav-index nav x z)) (ash 1 dir))))))))
    (flet ((straight (x z dx dz)
             (and (nav-inside-p nav x z)
                  (let ((dir (cond ((= dx 1) 0) ((= dx -1) 1) ((= dz 1) 2) (t 3))))
                    (logbitp dir (aref links (nav-index nav x z)))))))
      (dotimes (z depth)
        (dotimes (x width)
          (loop for dir from 4 below 8
                for dx = (aref +nav-dx+ dir) for dz = (aref +nav-dz+ dir)
                when (and (straight x z dx 0) (straight (+ x dx) z 0 dz)
                          (straight x z 0 dz) (straight x (+ z dz) dx 0))
                  do (setf (aref links (nav-index nav x z))
                           (logior (aref links (nav-index nav x z)) (ash 1 dir)))))))
    nav))

;;; Tas binaire minimal, clé fixnum

(defun heap-clear (nav) (setf (nav-map-heap-size nav) 0))

(defun heap-push (nav cell key)
  (declare (optimize speed) (type fixnum cell key))
  (let ((cells (nav-map-heap-cell nav)) (keys (nav-map-heap-key nav))
        (i (nav-map-heap-size nav)))
    (declare (type fixnum i))
    (when (< i (length cells))
      (setf (nav-map-heap-size nav) (1+ i))
      ;; Remonte.
      (loop while (> i 0)
            do (let ((up (ash (1- i) -1)))
                 (declare (type fixnum up))
                 (if (< key (aref keys up))
                     (setf (aref cells i) (aref cells up) (aref keys i) (aref keys up) i up)
                     (return))))
      (setf (aref cells i) cell (aref keys i) key))
    nil))

(defun heap-pop (nav)
  "Retire la plus petite entrée : renvoie (CELL KEY), ou -1 si le tas est vide."
  (declare (optimize speed))
  (let ((size (nav-map-heap-size nav)))
    (declare (type fixnum size))
    (if (zerop size)
        (values -1 0)
        (let* ((cells (nav-map-heap-cell nav)) (keys (nav-map-heap-key nav))
               (top-cell (aref cells 0)) (top-key (aref keys 0))
               (last (1- size))
               (cell (aref cells last)) (key (aref keys last))
               (i 0))
          (declare (type fixnum last cell key i))
          (setf (nav-map-heap-size nav) last)
          ;; Descend.
          (loop (let* ((left (1+ (* 2 i))) (right (1+ left)) (child left))
                  (declare (type fixnum left right child))
                  (when (>= left last) (return))
                  (when (and (< right last) (< (aref keys right) (aref keys left)))
                    (setf child right))
                  (if (< (aref keys child) key)
                      (setf (aref cells i) (aref cells child) (aref keys i) (aref keys child) i child)
                      (return))))
          (when (< 0 last)
            (setf (aref cells i) cell (aref keys i) key))
          (values top-cell top-key)))))

;;; Champs de flux

(defstruct (flow-field (:constructor %make-flow-field))
  "Distance (coût) de chaque colonne au but, ou +NAV-UNREACHED+."
  (distance (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (goal-x -1 :type fixnum)
  (goal-z -1 :type fixnum))

(defun make-flow-field (nav)
  (%make-flow-field :distance (make-array (* (nav-map-width nav) (nav-map-depth nav))
                                          :element-type 'fixnum
                                          :initial-element +nav-unreached+)))

(defun flow-field-compute (field nav goal-x goal-z &optional (max-cost most-positive-fixnum))
  "Distance de chaque colonne à (GOAL-X GOAL-Z), en suivant les passages
(Dijkstra) ; au-delà de MAX-COST, les colonnes restent hors d'atteinte. Sans
allocation."
  (declare (optimize speed) (type fixnum goal-x goal-z max-cost))
  (let ((distance (flow-field-distance field))
        (links (nav-map-links nav))
        (width (nav-map-width nav)))
    (fill distance +nav-unreached+)
    (setf (flow-field-goal-x field) goal-x (flow-field-goal-z field) goal-z)
    (when (nav-inside-p nav goal-x goal-z)
      (heap-clear nav)
      (let ((goal (nav-index nav goal-x goal-z)))
        (setf (aref distance goal) 0)
        (heap-push nav goal 0))
      (loop (multiple-value-bind (cell key) (heap-pop nav)
              (declare (type fixnum cell key))
              (when (< cell 0) (return))
              (when (= key (aref distance cell)) ; sinon entrée périmée
                (let ((x (mod cell width)) (z (floor cell width))
                      (bits (aref links cell)))
                  (declare (type fixnum x z))
                  ;; Les passages sont symétriques : on remonte vers le but par
                  ;; les mêmes liens.
                  (dotimes (dir 8)
                    (when (logbitp dir bits)
                      (let* ((next (+ x (aref +nav-dx+ dir) (* width (+ z (aref +nav-dz+ dir)))))
                             (cost (+ key (aref +nav-cost+ dir))))
                        (declare (type fixnum next cost))
                        (when (and (<= cost max-cost) (< cost (aref distance next)))
                          (setf (aref distance next) cost)
                          (heap-push nav next cost))))))))))
    field))

(defun flow-field-cost (field nav x z)
  "Coût de (X Z) au but, ou +NAV-UNREACHED+."
  (if (nav-inside-p nav x z)
      (aref (flow-field-distance field) (nav-index nav x z))
      +nav-unreached+))

(defun flow-field-step (field nav x z)
  "Pas (DX DZ) vers la voisine la plus proche du but depuis (X Z) ; (0 0) au but
ou hors d'atteinte."
  (declare (optimize speed) (type fixnum x z))
  (if (not (nav-inside-p nav x z))
      (values 0 0)
      (let* ((distance (flow-field-distance field))
             (width (nav-map-width nav))
             (cell (nav-index nav x z))
             (bits (aref (nav-map-links nav) cell))
             (best (aref distance cell)) (best-dx 0) (best-dz 0))
        (declare (type fixnum width cell best best-dx best-dz))
        (dotimes (dir 8)
          (when (logbitp dir bits)
            (let ((d (aref distance (+ x (aref +nav-dx+ dir) (* width (+ z (aref +nav-dz+ dir)))))))
              (when (< d best)
                (setf best d best-dx (aref +nav-dx+ dir) best-dz (aref +nav-dz+ dir))))))
        (values best-dx best-dz))))

;;; A*

(defun nav-find-path (nav start-x start-z goal-x goal-z path &key (max-nodes 4096))
  "Chemin de (START-X START-Z) à (GOAL-X GOAL-Z) : écrit dans PATH (tableau de
fixnums) les colonnes X + WIDTH·Z du départ exclu au but inclus, et renvoie
leur nombre ; NIL sans chemin, ou si la recherche dépasse MAX-NODES colonnes
visitées ou la taille de PATH. Second résultat : les colonnes visitées. Sans
allocation."
  (declare (optimize speed) (type fixnum start-x start-z goal-x goal-z max-nodes)
           (type fixnum-array path))
  (when (and (nav-inside-p nav start-x start-z) (nav-inside-p nav goal-x goal-z))
    (let* ((width (nav-map-width nav))
           (links (nav-map-links nav))
           (cost (nav-map-cost nav)) (parent (nav-map-parent nav)) (stamp (nav-map-stamp nav))
           (search (setf (nav-map-search nav)
                         (logand (1+ (nav-map-search nav)) most-positive-fixnum)))
           (start (nav-index nav start-x start-z))
           (goal (nav-index nav goal-x goal-z))
           (visited 0))
      (declare (type fixnum width search start goal visited))
      (flet ((heuristic (cell)
               (declare (type fixnum cell))
               ;; Octile : 14 par diagonale, 10 par pas droit.
               (let ((dx (abs (- (mod cell width) goal-x)))
                     (dz (abs (- (floor cell width) goal-z))))
                 (declare (type fixnum dx dz))
                 (+ (* 10 (max dx dz)) (* 4 (min dx dz))))))
        (heap-clear nav)
        (setf (aref stamp start) search (aref cost start) 0 (aref parent start) -1)
        (heap-push nav start (heuristic start))
        (loop (multiple-value-bind (cell key) (heap-pop nav)
                (declare (type fixnum cell key))
                (when (< cell 0) (return (values nil visited)))
                (when (= cell goal)
                  ;; Remonte les parents, puis retourne le chemin.
                  (let ((count 0) (at goal))
                    (declare (type fixnum count at))
                    (loop while (/= at start)
                          do (when (>= count (length path))
                               (return-from nav-find-path (values nil visited)))
                             (setf (aref path count) at count (1+ count) at (aref parent at)))
                    (loop for i of-type fixnum from 0 below (floor count 2)
                          do (rotatef (aref path i) (aref path (- count i 1))))
                    (return (values count visited))))
                (when (= key (+ (aref cost cell) (heuristic cell))) ; sinon périmée
                  (when (> (incf visited) max-nodes) (return (values nil visited)))
                  (let ((x (mod cell width)) (z (floor cell width))
                        (bits (aref links cell)))
                    (declare (type fixnum x z))
                    (dotimes (dir 8)
                      (when (logbitp dir bits)
                        (let* ((next (+ x (aref +nav-dx+ dir) (* width (+ z (aref +nav-dz+ dir)))))
                               (g (+ (aref cost cell) (aref +nav-cost+ dir))))
                          (declare (type fixnum next g))
                          (when (or (/= (aref stamp next) search) (< g (aref cost next)))
                            (setf (aref stamp next) search (aref cost next) g
                                  (aref parent next) cell)
                            (heap-push nav next (+ g (heuristic next)))))))))))))))


;;; File de requêtes d'A*

;;; Plusieurs demandeurs (des alliés, des ennemis…) veulent un chemin : chacun
;;; dépose une requête, et PATH-QUEUE-RUN en traite à chaque tick, dans l'ordre
;;; d'arrivée, tant qu'il reste du budget (en colonnes visitées). Une recherche
;;; commencée va à son terme (au plus MAX-NODES colonnes) : un tick coûte au plus
;;; BUDGET plus une recherche. Tout est préalloué : ni requête ni recherche
;;; n'alloue.

(defconstant +path-none+ 0 "Pas de requête pour ce demandeur.")
(defconstant +path-pending+ 1 "En attente de son tour.")
(defconstant +path-found+ 2 "Chemin trouvé (PATH-QUEUE-PATH).")
(defconstant +path-failed+ 3 "Pas de chemin, ou recherche trop longue.")

(defstruct (path-queue (:constructor %make-path-queue))
  "File de requêtes d'A* sur NAV : une case par demandeur (REQUESTER, -1 :
libre), avec ses colonnes de départ et de but, son état, son ticket d'arrivée
et son chemin."
  (nav nil :type nav-map)
  (requester (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (state (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (ticket (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (start-x (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (start-z (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (goal-x (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (goal-z (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (count (make-array 0 :element-type 'fixnum) :type fixnum-array)
  (paths #() :type simple-vector)
  (next-ticket 0 :type fixnum)
  (max-nodes 4096 :type fixnum))

(defun make-path-queue (nav &key (capacity 16) (path-length 512) (max-nodes 4096))
  "File de CAPACITY demandeurs au plus sur NAV ; chemins de PATH-LENGTH colonnes
au plus ; une recherche s'arrête après MAX-NODES colonnes visitées."
  (flet ((fixnums (value) (make-array capacity :element-type 'fixnum :initial-element value)))
    (%make-path-queue :nav nav
                      :requester (fixnums -1) :state (fixnums +path-none+) :ticket (fixnums 0)
                      :start-x (fixnums 0) :start-z (fixnums 0) :goal-x (fixnums 0) :goal-z (fixnums 0)
                      :count (fixnums 0)
                      :paths (coerce (loop repeat capacity
                                           collect (make-array path-length :element-type 'fixnum))
                                     'simple-vector)
                      :max-nodes max-nodes)))

(defun path-queue-slot (queue requester)
  "Case du demandeur REQUESTER, ou -1."
  (declare (type fixnum requester))
  (position requester (path-queue-requester queue)))

(defun path-queue-request (queue requester start-x start-z goal-x goal-z)
  "REQUESTER veut un chemin de (START-X START-Z) à (GOAL-X GOAL-Z) ; sa requête
précédente est remplacée. Renvoie vrai si elle est déposée, NIL si la file est pleine."
  (declare (type fixnum requester start-x start-z goal-x goal-z))
  (let ((slot (or (path-queue-slot queue requester)
                  (path-queue-slot queue -1))))
    (when slot
      (setf (aref (path-queue-requester queue) slot) requester
            (aref (path-queue-state queue) slot) +path-pending+
            (aref (path-queue-ticket queue) slot) (incf (path-queue-next-ticket queue))
            (aref (path-queue-start-x queue) slot) start-x
            (aref (path-queue-start-z queue) slot) start-z
            (aref (path-queue-goal-x queue) slot) goal-x
            (aref (path-queue-goal-z queue) slot) goal-z
            (aref (path-queue-count queue) slot) 0)
      t)))

(defun path-queue-release (queue requester)
  "Oublie la requête de REQUESTER."
  (let ((slot (path-queue-slot queue requester)))
    (when slot
      (setf (aref (path-queue-requester queue) slot) -1
            (aref (path-queue-state queue) slot) +path-none+))
    nil))

(defun path-queue-run (queue budget)
  "Traite les requêtes en attente, la plus ancienne d'abord, tant que les
colonnes visitées ce tick restent sous BUDGET. Renvoie le nombre de recherches
faites."
  (declare (type fixnum budget))
  (let ((spent 0) (done 0)
        (state (path-queue-state queue)) (ticket (path-queue-ticket queue)))
    (declare (type fixnum spent done))
    (loop while (< spent budget)
          do (let ((oldest -1))
               (declare (type fixnum oldest))
               (dotimes (slot (length state))
                 (when (and (= (aref state slot) +path-pending+)
                            (or (< oldest 0) (< (aref ticket slot) (aref ticket oldest))))
                   (setf oldest slot)))
               (when (< oldest 0) (return))
               (multiple-value-bind (count visited)
                   (nav-find-path (path-queue-nav queue)
                                  (aref (path-queue-start-x queue) oldest)
                                  (aref (path-queue-start-z queue) oldest)
                                  (aref (path-queue-goal-x queue) oldest)
                                  (aref (path-queue-goal-z queue) oldest)
                                  (svref (path-queue-paths queue) oldest)
                                  :max-nodes (path-queue-max-nodes queue))
                 (incf spent (or visited 0))
                 (incf done)
                 (setf (aref state oldest) (if count +path-found+ +path-failed+)
                       (aref (path-queue-count queue) oldest) (or count 0)))))
    done))

(defun path-queue-status (queue requester)
  "État de la requête de REQUESTER : +PATH-NONE+, +PATH-PENDING+, +PATH-FOUND+ ou +PATH-FAILED+."
  (let ((slot (path-queue-slot queue requester)))
    (if slot (aref (path-queue-state queue) slot) +path-none+)))

(defun path-queue-path (queue requester)
  "Chemin trouvé pour REQUESTER : le tableau des colonnes (X + WIDTH·Z, du
départ exclu au but inclus) et leur nombre ; NIL et 0 sans chemin."
  (let ((slot (path-queue-slot queue requester)))
    (if (and slot (= (aref (path-queue-state queue) slot) +path-found+))
        (values (svref (path-queue-paths queue) slot) (aref (path-queue-count queue) slot))
        (values nil 0))))

(defun path-queue-goal (queue requester)
  "Colonne but de la requête de REQUESTER (X et Z), ou NIL."
  (let ((slot (path-queue-slot queue requester)))
    (if slot
        (values (aref (path-queue-goal-x queue) slot) (aref (path-queue-goal-z queue) slot))
        (values nil nil))))
