(in-package #:game-kit/tests)

(def-suite nav :description "Plan de navigation, champs de flux et A*.")
(in-suite nav)

(defun maze-nav (rows)
  "Plan depuis des lignes de texte : « # » mur, le reste passe."
  (let* ((depth (length rows)) (width (length (first rows)))
         (nav (game-kit:make-nav-map width depth)))
    (flet ((open-p (x z) (and (< -1 x width) (< -1 z depth)
                              (char/= #\# (char (nth z rows) x)))))
      (game-kit:nav-build nav (lambda (x z dx dz)
                                (and (open-p x z) (open-p (+ x dx) (+ z dz))))))
    nav))

(defparameter *maze*
  '("#########"
    "#...#...#"
    "#.#.#.#.#"
    "#.#...#.#"
    "#.#####.#"
    "#.......#"
    "#########"))

(test diagonals-do-not-cut-corners
  (let ((nav (maze-nav *maze*)))
    (is (game-kit:nav-link-p nav 1 1 1 0) "Pas droit ouvert.")
    (is (not (game-kit:nav-link-p nav 1 1 1 1)) "(2 2) est un mur.")
    (is (not (game-kit:nav-link-p nav 3 3 1 -1)) "Le coin (4 3)… (3 2) ouvert mais (4 2) mur : coupé.")
    (is (game-kit:nav-link-p nav 1 5 1 0))))

(test flow-field-leads-around-walls
  "Depuis (1 1), le but (7 1) n'est qu'à 6 cases à vol d'oiseau, mais le mur
force le détour par le bas ; chaque pas du champ rapproche du but."
  (let* ((nav (maze-nav *maze*))
         (field (game-kit:make-flow-field nav)))
    (game-kit:flow-field-compute field nav 7 1)
    (is (= 0 (game-kit:flow-field-cost field nav 7 1)))
    (is (= game-kit:+nav-unreached+ (game-kit:flow-field-cost field nav 0 0)))
    ;; Suit le champ depuis (1 1) jusqu'au but.
    (let ((x 1) (z 1) (steps 0))
      (loop until (and (= x 7) (= z 1))
            do (multiple-value-bind (dx dz) (game-kit:flow-field-step field nav x z)
                 (is (not (and (zerop dx) (zerop dz))))
                 (is (< (game-kit:flow-field-cost field nav (+ x dx) (+ z dz))
                        (game-kit:flow-field-cost field nav x z)))
                 (incf x dx) (incf z dz) (incf steps))
               (when (> steps 50) (return)))
      (is (and (= x 7) (= z 1)))
      (is (> steps 7) "Le détour (par la rangée 3) est plus long que la ligne droite."))
    ;; Plafond de coût : le lointain reste hors d'atteinte.
    (game-kit:flow-field-compute field nav 7 1 30)
    (is (= game-kit:+nav-unreached+ (game-kit:flow-field-cost field nav 1 1)))))

(test a-star-finds-the-shortest-path
  (let* ((nav (maze-nav *maze*))
         (path (make-array 64 :element-type 'fixnum))
         (count (game-kit:nav-find-path nav 1 1 7 1 path)))
    (is (integerp count))
    ;; Le dernier pas est le but ; chaque pas est un passage.
    (is (= (aref path (1- count)) (+ 7 (* 9 1))))
    (let ((x 1) (z 1))
      (dotimes (i count)
        (let ((nx (mod (aref path i) 9)) (nz (floor (aref path i) 9)))
          (is (game-kit:nav-link-p nav x z (- nx x) (- nz z)))
          (setf x nx z nz))))
    ;; Même coût que le champ de flux.
    (let ((field (game-kit:make-flow-field nav)) (cost 0) (x 1) (z 1))
      (game-kit:flow-field-compute field nav 7 1)
      (dotimes (i count)
        (let ((nx (mod (aref path i) 9)) (nz (floor (aref path i) 9)))
          (incf cost (if (and (/= nx x) (/= nz z)) 14 10))
          (setf x nx z nz)))
      (is (= cost (game-kit:flow-field-cost field nav 1 1))))
    (is (null (game-kit:nav-find-path nav 1 1 0 0 path)) "Mur : pas de chemin.")
    (is (null (game-kit:nav-find-path nav 1 1 7 1 path :max-nodes 5)) "Budget dépassé.")))

(test nav-searches-do-not-allocate
  (let* ((nav (maze-nav *maze*))
         (field (game-kit:make-flow-field nav))
         (path (make-array 64 :element-type 'fixnum)))
    (game-kit:flow-field-compute field nav 7 1)
    (game-kit:nav-find-path nav 1 1 7 1 path)
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 100)
        (game-kit:flow-field-compute field nav 7 1)
        (game-kit:flow-field-step field nav 1 1)
        (game-kit:nav-find-path nav 1 1 7 5 path))
      (is (< (- (sb-ext:get-bytes-consed) before) 1024)))))


(test path-queue-spends-its-budget-in-order
  "Trois requêtes, un budget qui n'en laisse passer qu'une par tick : elles sont
traitées dans l'ordre d'arrivée ; une requête refaite remplace l'ancienne ; un
but muré échoue ; rien n'est alloué."
  (let* ((nav (maze-nav *maze*))
         (queue (game-kit:make-path-queue nav :capacity 4 :path-length 64)))
    (is-true (game-kit:path-queue-request queue 10 1 1 7 1))
    (is-true (game-kit:path-queue-request queue 20 7 1 1 1))
    (is-true (game-kit:path-queue-request queue 30 1 1 0 0))
    (is (= game-kit:+path-pending+ (game-kit:path-queue-status queue 10)))
    (is (= 1 (game-kit:path-queue-run queue 1)))
    (is (= game-kit:+path-found+ (game-kit:path-queue-status queue 10)))
    (is (= game-kit:+path-pending+ (game-kit:path-queue-status queue 20)))
    (multiple-value-bind (path count) (game-kit:path-queue-path queue 10)
      (is (= (+ 7 (* 9 1)) (aref path (1- count)))))
    (game-kit:path-queue-run queue 1)
    (is (= game-kit:+path-found+ (game-kit:path-queue-status queue 20)))
    (game-kit:path-queue-run queue 1)
    (is (= game-kit:+path-failed+ (game-kit:path-queue-status queue 30)) "Mur.")
    (is (= 0 (game-kit:path-queue-run queue 1000)) "Plus rien en attente.")
    (game-kit:path-queue-request queue 10 1 1 7 5)
    (is (= game-kit:+path-pending+ (game-kit:path-queue-status queue 10)))
    (is (equal '(7 5) (multiple-value-list (game-kit:path-queue-goal queue 10))))
    (game-kit:path-queue-release queue 20)
    (is (= game-kit:+path-none+ (game-kit:path-queue-status queue 20)))
    (is-true (game-kit:path-queue-request queue 40 1 1 7 1))
    (is-true (game-kit:path-queue-request queue 50 1 1 7 1))
    (is-false (game-kit:path-queue-request queue 60 1 1 7 1) "File pleine.")
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 100)
        (game-kit:path-queue-request queue 10 1 1 7 1)
        (game-kit:path-queue-run queue 10000)
        (game-kit:path-queue-path queue 10))
      (is (< (- (sb-ext:get-bytes-consed) before) 1024)))))
