(in-package #:game-kit/tests)

;;; Souris simulée. Seuls les chemins simulés sont testés : la souris réelle
;;; demande une fenêtre.

(def-suite input :description "Saisie simulée : souris.")
(in-suite input)

(defmacro with-clean-mouse (&body body)
  `(let ((game-kit::*simulated-mouse* nil)
         (game-kit::*simulated-mouse-anchor* nil)
         (game-kit::*simulated-buttons* (make-hash-table))
         (game-kit::*simulated-buttons-previous* (make-hash-table))
         (game-kit::*simulated-keys* (make-hash-table))
         (game-kit::*simulated-previous* (make-hash-table))
         (game-kit::*simulated-wheel* 0f0))
     ,@body))

(test simulated-position
  (with-clean-mouse
    (setf game-kit::*simulated-mouse* (cons 120 340))
    (is (= 120 (game-kit:mouse-x)))
    (is (= 340 (game-kit:mouse-y)))))

(test simulated-button-lifecycle
  "Un bouton tenu deux images : enfoncé à la première, tenu à la deuxième,
relâché à la troisième."
  (with-clean-mouse
    (setf (gethash :mouse-button-left game-kit::*simulated-buttons*) 2)
    (is (game-kit:mouse-button-pressed-p :mouse-button-left))
    (is (game-kit:mouse-button-down-p :mouse-button-left))
    (game-kit::advance-simulated-input)
    (is (game-kit:mouse-button-down-p :mouse-button-left))
    (is (gethash :mouse-button-left game-kit::*simulated-buttons-previous*))
    (game-kit::advance-simulated-input)
    (is (not (game-kit::simulated-button-down-p :mouse-button-left)))
    (is (game-kit:mouse-button-released-p :mouse-button-left))
    (game-kit::advance-simulated-input)
    (is (not (gethash :mouse-button-left game-kit::*simulated-buttons-previous*)))))

(test simulated-wheel-lasts-one-frame
  (with-clean-mouse
    (setf game-kit::*simulated-wheel* 2f0)
    (game-kit::advance-simulated-input)
    (is (= 0f0 game-kit::*simulated-wheel*))))

(test parse-button
  (is (eq :mouse-button-left (game-kit::parse-button "left")))
  (is (eq :mouse-button-right (game-kit::parse-button "RIGHT")))
  (signals error (game-kit::parse-button "fourth")))

(test click-holds-position
  "Pendant un clic simulé, la position simulée ne cède pas à la souris réelle."
  (with-clean-mouse
    (setf game-kit::*simulated-mouse* (cons 10 20)
          ;; Ancre impossible : la souris réelle « a bougé ».
          game-kit::*simulated-mouse-anchor* (cons -1 -1)
          (gethash :mouse-button-left game-kit::*simulated-buttons*) 1)
    (game-kit::release-simulated-mouse-if-moved)
    (is (equal '(10 . 20) game-kit::*simulated-mouse*))))

(test simulated-delta-lasts-one-update
  "Un déplacement simulé vaut pour une mise à jour, puis revient à zéro ; deux
appels avant la mise à jour s'additionnent."
  (let ((game-kit::*mouse-delta-x* 0) (game-kit::*mouse-delta-y* 0)
        (game-kit::*simulated-mouse-delta-x* 0) (game-kit::*simulated-mouse-delta-y* 0))
    (with-clean-mouse
      (game-kit:simulate-mouse-delta 10 -4)
      (game-kit:simulate-mouse-delta 5 0)
      (is (= 15 (game-kit:mouse-delta-x)))
      (is (= -4 (game-kit:mouse-delta-y)))
      (game-kit::advance-simulated-input)
      (is (= 0 (game-kit:mouse-delta-x)))
      (is (= 0 (game-kit:mouse-delta-y))))))

(test closed-console-leaves-text-to-the-game
  "Champ de texte du jeu actif (*GAME-TEXT-INPUT*), console fermée : la console
ne lit rien, la touche d'ouverture comprise ; le jeu reçoit les caractères."
  (let ((game-kit::*simulated-chars* (sb-concurrency:make-queue))
        (game-kit::*console* (make-instance 'game-kit::console-state))
        (game-kit:*game-text-input* t))
    (game-kit:simulate-text "a`b")
    (game-kit::console-update)
    (is (not (game-kit::console-open-p game-kit::*console*)))
    (is (equal '(#\a #\` #\b) (loop repeat 3 collect (game-kit:next-char))))))
