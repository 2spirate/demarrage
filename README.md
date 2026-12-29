# Démarrage

Petite app Mac pour choisir ce qui se lance au démarrage : apps ouvertes avec la session, services de la session et services du système. Elle montre aussi l'impact de chacun et la température du processeur.

*A small native macOS app to choose what launches at startup and see what each item costs, plus the CPU temperature. The interface is in French.*

https://github.com/user-attachments/assets/f8ae5f04-b383-4ec3-a164-abf18f0362a3

*Voix de synthèse. Les apps montrées et leurs chiffres sont fictifs.*

- L'interrupteur active ou désactive un élément. Rien n'est supprimé, et l'effet vient au prochain démarrage.
- `+` ajoute une app au démarrage.
- Un point vert signale un élément en cours d'exécution.
- « Impact » donne la mémoire et le processeur utilisés. Un clic ouvre le détail.
- La température moyenne du processeur s'affiche en bas de la fenêtre.
- Les services du système demandent le mot de passe administrateur.
- « Restes sans effet » : fichiers laissés par des apps désinstallées, que macOS ne peut pas lancer.

## Limites

- Un élément bloqué dans Réglages Système > Général > Ouverture y reste bloqué, même activé ici : macOS ne laisse pas lire ce réglage sans mot de passe.
- Les services d'Apple ne sont pas affichés.
- Une app retirée puis remise s'ouvre sans être masquée.
- Le poids au démarrage est estimé d'après la mémoire et le processeur : macOS ne donne pas le temps pris par chaque élément.
- Seuils : moyen dès 100 Mo ou 2 % d'un cœur, élevé dès 400 Mo ou 10 %.
- Les processus de macOS qui travaillent pour une app (pages web, par exemple) ne sont pas comptés.

## Installation

Il faut un Mac Intel ou Apple Silicon, macOS 14 ou plus récent et les outils de développement d'Apple (`xcode-select --install`).

```sh
sh build.sh
open Démarrage.app
```

Au premier lancement, macOS demande l'autorisation de contrôler « System Events » : c'est ce qui permet de lire et modifier la liste des apps ouvertes avec la session.

Testée uniquement sur macOS 26 et Apple Silicon. La version Intel a été vérifiée avec Rosetta, pas sur un vrai Mac Intel : la température pourrait y être indisponible. Du Swift natif, sans dépendance ni accès au réseau.

En ligne de commande : `Démarrage.app/Contents/MacOS/Demarrage --liste` ou `--temperature`, puis `--regler <identifiant> on|off`.

## Licence

[MIT](LICENSE)
