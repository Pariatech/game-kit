(in-package #:game-kit/tests)

(def-suite ecs :description "ECS : handles, composants, requêtes, rechargement.")
(in-suite ecs)

(game-kit:define-component test-position
  (x :initform 1f0)
  (z))

(game-kit:define-component test-health
  (points :type fixnum :initform 3))

(test handles-go-stale
  (let* ((world (game-kit:make-world :capacity 4))
         (a (game-kit:spawn-entity world))
         (b (game-kit:spawn-entity world)))
    (is (game-kit:entity-alive-p world a))
    (is (= 2 (game-kit:world-entity-count world)))
    (game-kit:despawn-entity world a)
    (is (not (game-kit:entity-alive-p world a)))
    (is (game-kit:entity-alive-p world b))
    ;; L'index libéré resert, avec une autre génération.
    (let ((c (game-kit:spawn-entity world)))
      (is (= (game-kit:entity-index a) (game-kit:entity-index c)))
      (is (/= a c))
      (is (not (game-kit:entity-alive-p world a)))
      (is (game-kit:entity-alive-p world c)))
    (is (not (game-kit:entity-alive-p world game-kit:+no-entity+)))
    (game-kit:spawn-entity world)
    (game-kit:spawn-entity world)
    (signals error (game-kit:spawn-entity world))))

(test components-and-queries
  (let* ((world (game-kit:make-world :capacity 16))
         (moving (game-kit:spawn-entity world))
         (wounded (game-kit:spawn-entity world)))
    (let ((i (game-kit:add-component world moving 'test-position)))
      (is (= 1f0 (test-position-x world i)) "Initform.")
      (setf (test-position-z world i) 4f0))
    (game-kit:add-component world wounded 'test-position)
    (game-kit:add-component world wounded 'test-health)
    (let ((seen '()))
      (game-kit:do-entities (i world :with (test-position))
        (push (game-kit:entity-handle world i) seen))
      (is (equal (list wounded moving) seen)))
    (let ((seen '()))
      (game-kit:do-entities (i world :with (test-position test-health))
        (push (test-health-points world i) seen))
      (is (equal '(3) seen)))
    (game-kit:remove-component world wounded 'test-health)
    (let ((count 0))
      (game-kit:do-entities (i world :with (test-health)) (incf count))
      (is (= 0 count)))))

(defun sum-x (world)
  (let ((sum 0f0))
    (declare (type single-float sum))
    (game-kit:do-entities (i world :with (test-position))
      (incf sum (test-position-x world i)))
    sum))

(test queries-do-not-allocate
  (let ((world (game-kit:make-world :capacity 4096)))
    (dotimes (i 3000)
      (game-kit:add-component world (game-kit:spawn-entity world) 'test-position))
    (is (= 3000f0 (sum-x world)) "Requête compilée par COMPILE-FILE : toutes les entités.")
    (let ((before (sb-ext:get-bytes-consed)))
      (dotimes (i 100) (sum-x world))
      (is (< (- (sb-ext:get-bytes-consed) before) 1024)))))

(test redefinition-rebuilds-columns
  "Un champ en plus, puis un type changé : les mondes vivants gardent leurs valeurs."
  (let* ((world (game-kit:make-world :capacity 8))
         (e (game-kit:spawn-entity world))
         (i (game-kit:add-component world e 'test-health)))
    (setf (test-health-points world i) 2)
    (eval '(game-kit:define-component test-health
            (points :type fixnum :initform 3)
            (armor :type fixnum :initform 5)))
    (is (= 2 (funcall 'test-health-points world i)))
    (is (= 5 (funcall 'test-health-armor world i)) "Colonne neuve à l'initform.")
    (eval '(game-kit:define-component test-health
            (points :type single-float :initform 3f0)
            (armor :type fixnum :initform 5)))
    (is (= 3f0 (funcall (quote test-health-points) world i)) "2 ne tient pas dans un flottant : initform.")
    ;; Remet la définition de départ pour les autres tests.
    (eval '(game-kit:define-component test-health
            (points :type fixnum :initform 3)))
    (is (typep (funcall 'test-health-points world i) 'fixnum))))
