<p align="center">
  <img src="docs/images/banner.png" alt="Last Track : sur un fond indigo, l’icône de l’app, trois barres qui montent dont la dernière est orange, le logotype et une phrase sur ce que fait l’app, à côté d’une carte en verre dépoli qui montre trois agents au travail et un badge Shutdown" width="830">
</p>

# Last Track

[English README](README.md)

**Une app de barre de menus pour macOS qui montre quels agents de code travaillent en ce moment (Claude Code, Codex et d’autres outils d’agent), garde le Mac éveillé pendant qu’ils travaillent, et peut l’éteindre ou le mettre en veille quand le dernier a fini.**

Version 0.2.0 : un projet jeune, avec un seul mainteneur. Chaque version publiée contient une app précompilée pour Apple silicon ; elle est signée ad hoc et non notarisée, donc macOS bloque son premier lancement (voir « Pourquoi macOS dit que l’app ne peut pas être ouverte ? » plus bas). L’installation depuis les sources évite ce blocage, et met aussi en place l’élément de démarrage, la commande `lasttrack` et le skill. Il est développé et testé uniquement sous macOS 26, sur Apple silicon.

Il peut éteindre votre Mac à votre place. Une fois armé, il éteint le Mac ou le met en veille après la fin du dernier agent, derrière un compte à rebours. Pour interrompre l’extinction, cliquez sur Annuler dans le panneau du compte à rebours, ou lancez `lasttrack shutdown disarm`.

<p align="center">
  <img src="docs/images/popover-dark-fr.png" alt="Le menu en mode sombre, sur le Liquid Glass du système : un titre avec le nombre d’agents au travail, des pastilles Capot fermé et Extinction, les sessions au travail en lignes simples avec un point vert, leurs sous-agents et leurs durées en dessous, une session en attente avec des barres de pause orange, et deux interrupteurs, le premier avec un sélecteur Éteindre ou Veille" width="320">
  <img src="docs/images/popover-light-fr.png" alt="Le même menu en mode clair" width="320">
</p>

## Ce que ça fait

**Voir qui travaille.** L’icône de la barre de menus indique combien d’agents travaillent. Le menu liste uniquement les sessions au travail, avec en dessous les sous-agents et les agents de workflow en cours, les commandes lancées en arrière-plan, et depuis combien de temps chacun tourne. Les sessions qui attendent une réponse de votre part viennent après, avec des barres de pause orange. Les sessions Codex sont lues dans les fichiers de Codex, et les autres outils d’agent (Aider, Amp, Crush, Cursor Agent, Gemini CLI, GitHub Copilot CLI, Goose, opencode, Qwen Code et les noms que vous ajoutez) sont suivis par leur processus. Un clic sur une ligne amène au premier plan le terminal ou l’éditeur qui la fait tourner.

**Garder le Mac éveillé.** Tant que des agents travaillent, et 60 secondes après, l’app empêche macOS de passer en veille automatique. Cela ne demande aucune autorisation et c’est activé par défaut. Un deuxième interrupteur garde le Mac en marche capot fermé, soit seulement pendant que des agents travaillent, soit jusqu’à ce que vous le coupiez. Il se relâche tout seul quand la batterie passe sous son seuil (15 % par défaut, de 5 à 95 %), quand le Mac chauffe, ou au bout de 12 heures d’affilée (de 1 à 72, ou sans limite). Sans aucun agent, « Maintenir éveillé » dans le menu du panneau garde le Mac éveillé 1, 2, 4 ou 8 heures, jusqu’à une heure donnée, ou jusqu’à ce que vous l’arrêtiez ; il apparaît en pastille avec le temps restant, compte comme du travail pour tous les maintiens et pour une action de fin armée, et s’oublie au redémarrage de l’app. Deux options à votre goût : garder l’écran allumé pendant que des agents travaillent (désactivé), et verrouiller l’écran quand le capot se ferme pendant le maintien capot fermé, sans écran externe (activé).

**Tout éteindre après le dernier.** Un troisième interrupteur éteint le Mac quand tous les agents ont fini. Il n’est jamais armé au lancement. Quand le dernier agent est resté inactif pendant un délai de grâce (2 minutes par défaut), un panneau avec un son et un grand bouton d’annulation compte 60 secondes, puis macOS reçoit une demande d’extinction normale, qui laisse les apps proposer d’enregistrer. L’app ne force jamais l’extinction : sans l’autorisation Automatisation, le Mac se met en veille à la place. Un sélecteur à côté de l’interrupteur lui fait mettre le Mac en veille d’emblée : même délai de grâce, même compte à rebours, aucune fenêtre d’automatisation. Dans les deux cas il agit une seule fois, et l’interrupteur est coupé ensuite.

**Prévenir quand ça compte.** Une fois les notifications activées dans les Réglages, l’app peut vous dire quand tous les agents ont fini, quand une session vous attend depuis 30 secondes, quand le maintien capot fermé se relâche, et quand une sécurité arrête le compte à rebours. Chacune a son propre interrupteur ; une notification nomme le dossier du projet, jamais la conversation, et même ce nom peut être masqué. Tous les réglages sont dans la fenêtre Réglages, un formulaire groupé standard, et dans `lasttrack config`.

<p align="center">
  <img src="docs/images/manual-hold-fr.png" alt="Le menu quand personne ne travaille : une pastille Maintenir éveillé 1 h 59 sous le titre, une invitation à lancer un agent de code, les deux interrupteurs désactivés, et une ligne en bas qui dit que la veille est empêchée, maintenu éveillé à la main" width="280">
</p>

<p align="center">
  <img src="docs/images/settings-fr.png" alt="La fenêtre Réglages, première partie du formulaire : l’action de fin et l’attente avant le compte à rebours, puis veille et énergie" width="280">
  <img src="docs/images/settings-notifications-fr.png" alt="La fenêtre Réglages, deuxième partie : notifications et leurs interrupteurs" width="280">
  <img src="docs/images/settings-more-fr.png" alt="La fenêtre Réglages, dernière partie : agents (autres commandes et autres dossiers Claude Code), son du compte à rebours et langue" width="280">
</p>

Un client en ligne de commande, `lasttrack`, et une skill Claude Code permettent à un agent de lire le même état et d’actionner les mêmes interrupteurs.

## L’apparence

L’app a l’allure d’une app Mac ordinaire. Sous macOS 26, le menu repose sur le Liquid Glass du système, avec SF Pro, des symboles SF, les interrupteurs du système et un sélecteur Éteindre ou Veille. Les agents au travail sont de simples lignes avec un point vert, ceux qui attendent ont des barres de pause orange ; l’orange signale la prudence (armé, compte à rebours, attente, avertissements). Avant macOS 26, la même disposition utilise les matériaux du système. Rien ne bouge quand personne ne travaille, et les animations suivent le réglage Réduire les animations.

<p align="center">
  <img src="docs/images/popover-motion.gif" alt="Deux secondes du menu pendant que des agents travaillent : les barres d’activité du titre bougent et les durées avancent" width="320">
  <img src="docs/images/countdown-fr.png" alt="L’alerte de compte à rebours, un panneau de verre sombre : Extinction du Mac, 43 en grand chiffre, une fine barre orange qui se vide dessous, et un bouton Annuler orange sur toute la largeur" width="300">
  <img src="docs/images/countdown-sleep-fr.png" alt="La même alerte pour l’action de fin veille : Mise en veille du Mac, 43, Annuler" width="300">
</p>

L’icône, le logotype, les couleurs et la façon de les redessiner sont dans [docs/brand](docs/brand/README.md) (en anglais). Les images de cette page sont dessinées par l’app elle-même à partir de données d’exemple (`scripts/make-screenshots.sh`).

Aucun hook n’est nécessaire. L’app lit les fichiers que Claude Code écrit déjà sous `~/.claude`, ceux que Codex écrit sous `~/.codex`, et la table des processus.

## Prérequis

- macOS 14 (Sonoma) ou plus récent pour l’utiliser. L’app est développée et testée sous macOS 26 ; elle n’a pas encore tourné sous macOS 14 ou 15, et les retours depuis ces systèmes sont bienvenus.
- Apple silicon. Intel n’est pas testé ; une compilation depuis les sources cible l’architecture du Mac qui compile.
- Pour la compiler : Xcode 26 ou 27 (les deux compilés et testés en CI ; SDK de macOS 26 ou plus récent, développé avec Swift 6.3). Les Command Line Tools pour Xcode 26 ou 27 suffisent pour l’app seule : elle reçoit alors l’icône classique au lieu de l’icône en couches Liquid Glass, et les tests ne peuvent pas être lancés, car ils demandent le Xcode complet. Xcode 26 ne s’installe pas sous macOS 14 : un Mac sous macOS 14 peut faire tourner une version compilée ailleurs, mais pas la compiler.
- Claude Code, Codex ou un autre outil d’agent. Les formats des fichiers de Claude Code et de Codex ne sont pas documentés par leurs éditeurs ; les versions testées sont indiquées dans [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) (en anglais).

## Installer depuis les sources

```sh
git clone https://github.com/Enzojol/LastTrack.git lasttrack
cd lasttrack
scripts/install.sh
~/.local/bin/lasttrack doctor
```

`scripts/install.sh` compile un bundle de release s’il n’y en a pas (`--rebuild` force une nouvelle compilation) et n’utilise jamais `sudo`. Le script :

- copie le bundle dans `~/Applications/Last Track.app`, signé ad hoc ;
- écrit `~/Library/LaunchAgents/dev.lasttrack.app.plist`, qui lance l’app à l’ouverture de session, la relance après un plantage mais pas après un « Quitter », et le charge, donc l’app démarre tout de suite ;
- lie `~/.local/bin/lasttrack` au client en ligne de commande (ajoutez `~/.local/bin` à votre `PATH` s’il n’y est pas) ;
- lie `~/.claude/skills/lasttrack` à `skill/lasttrack` dans le clone : laissez donc le clone où il est.

Pour compiler sans installer, lancez `scripts/build-app.sh`, qui produit `build/Last Track.app`. Pour tout retirer, lancez `scripts/uninstall.sh` (voir [SECURITY.md](SECURITY.md#removing-everything)). L’interrupteur « Lancer au démarrage » du menu du panneau vise la copie qui tourne, et il est refusé pour une copie qui ne peut pas rester en place (un dossier de compilation, une image disque, un téléchargement pas encore déplacé dans Applications).

Les mêmes étapes passent aussi par `make`, qui ne fait qu’appeler les scripts (`make help` liste toutes les cibles) :

```sh
make install                  # scripts/install.sh (options avec ARGS=--rebuild)
make app                      # scripts/build-app.sh : build/Last Track.app, signé ad hoc
make uninstall ARGS=--purge   # scripts/uninstall.sh avec ses options
```

### Mise à jour

Lancez `git pull` dans le clone, puis `scripts/install.sh --rebuild`. Vos réglages, l’élément de démarrage et le lien du client en ligne de commande sont conservés. L’app ne vérifie pas les mises à jour : surveillez les versions publiées du dépôt.

## Premier lancement

L’app démarre désarmée, sans rien à configurer. Cliquez sur l’icône dans la barre de menus pour ouvrir le menu.

Trois choses peuvent demander votre attention, chacune une seule fois au plus :

1. **L’invite administrateur.** L’interrupteur « Rester éveillé capot fermé » demande les droits root. Quand vous l’activez pour la première fois, la ligne sous l’interrupteur demande une autorisation. Touchez-la et macOS affiche une seule fenêtre administrateur standard. Une fois acceptée, l’app installe exactement deux fichiers, après avoir vérifié chacun (`visudo -cf` pour le premier, `plutil -lint` pour le second) :

   | Fichier | Mode et propriétaire | Rôle |
   |---|---|---|
   | `/etc/sudoers.d/lasttrack` | `0440`, `root:wheel` | Une ligne qui autorise votre utilisateur à lancer deux commandes exactes sans mot de passe |
   | `/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist` | `0644`, `root:wheel` | Un filet de sécurité au démarrage qui défait un maintien capot fermé resté bloqué ; exécuté une fois au démarrage, jamais relancé, pas chargé avant le prochain démarrage |

   La ligne sudoers, avec votre nom d’utilisateur devant :

   ```
   <votre utilisateur> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
   ```

   Rien d’autre n’est installé, et rien d’autre ne tourne en root. [SECURITY.md](SECURITY.md) (en anglais) explique chaque commande et ce que la règle implique pour votre Mac. Sans la règle, tout fonctionne sauf l’interrupteur capot fermé.

2. **La fenêtre Automatisation.** La première fois que vous armez l’extinction, macOS demande si Last Track peut piloter la fenêtre de connexion. C’est ainsi que l’app envoie la demande d’extinction normale, qui laisse enregistrer. Elle est posée au moment où vous armez, pendant que vous êtes devant le Mac, jamais au moment de l’extinction. Si vous refusez, ou si l’autorisation est inconnue, le Mac se met en veille au lieu de s’éteindre, et tant qu’elle n’est pas accordée, le rappel d’armement, le compte à rebours et les réponses de `lasttrack` parlent tous de veille. Quand l’action de fin est la mise en veille, il n’y a pas de fenêtre Automatisation : la veille ne demande aucune autorisation.

3. **L’autorisation des notifications.** Les notifications restent coupées jusqu’à ce que vous les activiez dans les Réglages ; ce clic est le seul moment où macOS pose la question. Une ligne discrète dans le panneau le propose jusqu’à ce que vous le fassiez ou que vous la fermiez.

`lasttrack doctor` indique l’état des trois.

## Langue

L’app et le client parlent anglais et français. Le premier de ces réglages qui désigne l’une des deux langues l’emporte :

1. `LASTTRACK_LANGUAGE=en` ou `fr` dans l’environnement, pour une commande ou un lancement ;
2. `defaults write dev.lasttrack.app language fr` (ou `en`), commun à l’app et au client ; `defaults delete dev.lasttrack.app language` revient au choix du système ;
3. vos langues préférées : la langue choisie pour l’app dans Réglages Système s’il y en a une, sinon l’ordre de vos langues système ;
4. l’anglais.

La langue choisie dans la fenêtre Réglages s’applique aussitôt ; un `defaults write` s’applique au lancement suivant. La sortie destinée aux scripts ne change jamais avec la langue : `--json` est toujours identique, et les clés JSON, les codes d’état, les codes de sortie et le journal restent en anglais.

## Comment elle trouve les agents

Toutes les 2 secondes, l’app analyse, en lecture seule :

- `~/.claude/sessions/<pid>.json` : un fichier par processus Claude Code vivant, avec son état (occupé, inactif, en attente), le moment où cet état a commencé et l’identifiant de session. Un fichier dont le processus a disparu, ou dont le pid appartient maintenant à un autre programme, est ignoré.
- `~/.claude/projects/*/<sessionId>.jsonl` : la transcription de la session, lue de façon incrémentale pour ses seules lignes de titre, afin d’afficher un nom lisible.
- `<sessionId>/subagents/` à côté de la transcription : les métadonnées des sous-agents de l’outil Agent, et les dossiers des exécutions de workflow avec leurs journaux, pour savoir lesquels tournent encore.
- La table des processus de votre propre utilisateur : pids, parents et temps CPU, plus la ligne de commande des processus placés sous une session Claude Code vivante, uniquement pour reconnaître les shells de ses commandes en arrière-plan.
- `CLAUDE_CONFIG_DIR` dans l’environnement de l’app et dans celui de chaque processus Claude Code (cette seule variable ; aussi quand il tourne via `node` ou un autre hôte de scripts), pour trouver les sessions rangées dans un autre dossier, plus les dossiers ajoutés dans les Réglages ; 8 dossiers au plus en tout.
- `~/.codex/sessions/**/rollout-*.jsonl`, y compris sous le `CODEX_HOME` de l’environnement de l’app et de chaque processus Codex en cours (cette seule variable), seulement pendant qu’un processus Codex tourne et tient le fichier ouvert : lus de façon incrémentale pour le début et la fin de chaque tour, l’identifiant de session et son dossier. Une session dont un tour est ouvert travaille jusqu’à ce que ni son fichier n’ait grandi ni son processus n’ait utilisé le CPU pendant 30 minutes.
- Pour les autres outils d’agent, le nom du processus (ou le script que lance un processus `node`, `bun` ou `python`) : une telle ligne travaille tant que son arbre de processus utilise le CPU, et devient inactive après 10 minutes calmes.

Seuls les outils listés dans [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) (en anglais), lancés comme processus de votre propre compte sur ce Mac, sont vus. Un agent dans un conteneur, une machine virtuelle ou en SSH, ou un outil absent de cette liste, est invisible : une action de fin armée ne l’attend donc pas. Ajoutez le nom de sa commande au réglage « Autres commandes d’agent » (`customAgentNames`), ou maintenez le Mac éveillé à la main avec « Maintenir éveillé » ou `lasttrack hold`.

Elle ne lit jamais `*.key` ni `.credentials.json`, et ne stocke ni ne journalise jamais le contenu des messages. Certains fichiers qu’elle ouvre sont des lignes JSON qui contiennent du texte de message ; le texte est ignoré et jeté aussitôt, et seuls les titres, identifiants, états et horodatages sont conservés, en mémoire. Elle n’installe aucun hook et ne modifie pas les réglages de Claude Code. [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) (en anglais) liste chaque fichier et chaque champ, et ce qui se passe quand un format change : une session vivante dont l’état est indéterminable n’est jamais comptée comme un agent, et elle retient aussi l’extinction.

## Modèle de sécurité

La version courte. [SECURITY.md](SECURITY.md) (en anglais) contient le modèle de menace complet.

- **Jamais armée au lancement.** L’interrupteur d’extinction n’existe qu’en mémoire. Une ouverture de session, un redémarrage après plantage ou un redémarrage du Mac repart toujours désarmé : un démarrage ne peut donc jamais mener à une extinction.
- **Armer attend le travail.** Le compte à rebours ne commence qu’après avoir vu des agents travailler depuis l’armement, puis un délai de grâce complet sans aucun travail. Si le Mac s’est mis en veille entre-temps, le délai de grâce ou le compte à rebours recommence, pour que vous n’ouvriez jamais le capot sur trois secondes.
- **Tout ce qui est flou retient l’extinction.** Une session vivante dans un état inconnu ou un format de fichier inconnu, une session suspendue, une commande d’arrière-plan inactive ou une analyse échouée empêchent toutes l’extinction de démarrer.
- **L’extinction n’est jamais forcée.** L’app envoie la demande d’extinction du système, donc les apps ont la possibilité de proposer d’enregistrer. Si l’une refuse à cause d’un travail non enregistré, un petit programme auxiliaire détaché met le Mac en veille 90 secondes plus tard, à condition que personne n’ait touché au clavier ni à la souris. Quand la demande ne peut pas être envoyée (l’autorisation Automatisation n’est pas accordée, est refusée ou inconnue, ou l’envoi échoue), le Mac se met en veille à la place.
- **Le Mac n’est jamais laissé incapable de dormir.** L’app ne défait qu’un maintien capot fermé qu’elle a posé elle-même, et le rend quand vous quittez, sur SIGTERM, SIGINT et SIGHUP, par un chien de garde qui repère un plantage en 5 secondes environ et une app figée au bout de 3 minutes, au lancement suivant, avant chaque extinction et au démarrage suivant grâce au démon de remise à zéro.
- **Sécurités.** Le maintien capot fermé est relâché sur batterie sous le seuil (15 % par défaut, de 5 à 95 % ; repris 5 points plus haut ou sur secteur), quand l’état thermique est sérieux ou critique, et au bout de 12 heures d’affilée (réglable, de 1 à 72 heures ou sans limite). Si la batterie est illisible, il est relâché. Une analyse des agents qui ne répond pas en 10 secondes n’arrête plus ces sécurités ; sa dernière image est gardée 10 minutes au plus.
- **Les sessions figées ne comptent plus.** Une session qui se dit occupée depuis 30 minutes sans que rien ne bouge (ni CPU dans les processus qu’elle a lancés, ni transcription qui grandit) devient incertaine : elle ne garde plus le Mac éveillé, et elle retient toujours l’action de fin.
- **Verrouillé à la fermeture du capot.** Quand le capot se ferme pendant le maintien capot fermé et qu’aucun écran externe n’est branché, l’écran est verrouillé (activé par défaut).
- **Une seule copie.** Un verrou exclusif empêche un second lancement de toucher à quoi que ce soit.
- **Local uniquement.** Le socket de contrôle est un socket Unix dans un dossier que vous seul pouvez ouvrir. L’app n’établit aucune connexion réseau, d’aucune sorte.

## La ligne de commande

```
lasttrack status [--json]                     état de l'app, interrupteurs, énergie, agents au travail
lasttrack agents [--json]                     seulement les agents au travail et les sessions en attente
lasttrack awake on|off [--always]             interrupteur capot fermé (--always : pas seulement pendant le travail)
lasttrack awake idle on|off                   « Empêcher la veille pendant le travail » (activé par défaut)
lasttrack shutdown arm [--grace <s>] [--action shutdown|sleep] | disarm | cancel
lasttrack hold on|off | for <durée> | until <HH:MM>      garder le Mac éveillé sans agent (30m, 2h, 1h30m)
lasttrack config list|get <clé>|set <clé> <valeur>        les réglages, comme dans la fenêtre Réglages
lasttrack wait [--timeout <s>]                sort avec 0 dès qu'il n'y a plus de travail
lasttrack doctor [--json]                     règle sudoers, autorisation Apple-event, notifications, dossiers Claude, démarrage à l'ouverture, versions
```

```sh
lasttrack status                      # un écran : interrupteurs, énergie, qui travaille
lasttrack agents --json | jq '.agentCount'
lasttrack awake on                    # garder le Mac éveillé capot fermé, pendant le travail
lasttrack awake on --always           # ... ou jusqu'à : lasttrack awake off
lasttrack awake idle off              # autoriser de nouveau la veille pendant le travail
lasttrack shutdown arm --grace 300    # 5 minutes après la fin du dernier agent, l'action enregistrée (extinction sauf changement)
lasttrack shutdown arm --action sleep # armer, et mettre en veille plutôt qu'éteindre (le choix reste)
lasttrack shutdown disarm             # changer d'avis
lasttrack hold for 2h                 # garder le Mac éveillé deux heures (24 h au plus), avec ou sans agent
lasttrack hold until 23:30            # ... ou jusqu'à une heure (`hold off` l'arrête)
lasttrack config set grace 600        # changer un réglage, effectif au prochain cycle ; `config list` les montre tous
lasttrack config set lidHoldCapHours 0   # pas de durée maximale pour le maintien capot fermé
lasttrack wait --timeout 3600         # bloquer jusqu'à ce que plus rien ne travaille (sortie 1 si délai dépassé)
lasttrack doctor                      # ce qui est installé et ce qui manque
```

`lasttrack --help` affiche l’aide complète, y compris le choix de la langue. `status`, `agents` et `wait` fonctionnent sans l’app : le client analyse par lui-même et indique que l’app ne tourne pas. `config list` et `config get` lisent le fichier de réglages quand l’app ne tourne pas. Les commandes qui changent un interrupteur ou un réglage ont besoin de l’app, et la lancent depuis `~/Applications` ou `/Applications` si elle ne tourne pas.

Codes de sortie : `0` ok, `1` app injoignable (ou `wait` a dépassé son délai), `2` usage, `3` refusé (par exemple `awake on` sans la règle sudoers), `4` une commande d’interrupteur a dépassé son délai et a peut-être été appliquée. En cas d’échec, la sortie standard reste vide et la raison va sur l’erreur standard.

Avec `--json`, la sortie est une seule ligne stable (`"schema": 1`). Les formats de `status`, `agents` et `doctor` sont documentés dans [skill/lasttrack/references/status-json.md](skill/lasttrack/references/status-json.md) (en anglais). `status --json` porte aussi `manualHold`, `lidAwake` (avec sa durée maximale) et `shutdown.endAction` et `shutdown.willSleep` (vrai quand le Mac va réellement se mettre en veille, par exemple un arrêt sans la permission Automatisation) ; `tool` vaut `claudeCode`, `codex` ou `other`. Par exemple, `agents --json` ressemble à ceci (avec un sous-agent, `children` contient une entrée pour lui) :

```json
{"agentCount": 1, "app": "running", "generatedAt": "2026-12-06T10:00:00Z", "schema": 1,
 "sessions": [{"id": "...", "pid": 4242, "name": "my-project", "status": "busy", "tool": "claudeCode",
               "source": "sessionFile", "profile": ".claude",
               "since": "2026-12-06T09:40:00Z", "elapsedSeconds": 1200, "cwd": "/path/to/project",
               "backgroundShells": 0, "activeShells": 0, "idleShells": 0, "suspended": false,
               "children": []}],
 "waiting": []}
```

Chaque compte inclut la session qui lance la commande. Depuis une session Claude Code occupée, `lasttrack wait` ne rend donc pas la main tant que cette session travaille ; la skill explique comment contourner. `wait` ne regarde que les agents : un maintien éveillé manuel ne le fait pas attendre.

### Essayer un interrupteur sans toucher à votre Mac

Ne testez jamais les interrupteurs contre l’app installée. L’app et le client acceptent tous deux `--dry-run` (ou `LASTTRACK_DRY_RUN=1`) : chaque action système est écrite dans un journal au lieu d’être faite, et l’instance a son propre socket, ses réglages et son journal. [CONTRIBUTING.md](CONTRIBUTING.md#dry-run-rules) (en anglais) donne la recette.

## L’utiliser depuis un agent

`scripts/install.sh` lie la skill dans `~/.claude/skills/lasttrack`. Une fois en place, vous pouvez demander à Claude Code « qu’est-ce qui tourne en ce moment ? », « garde le Mac éveillé capot fermé pendant que ça tourne » ou « éteins le Mac quand tout est fini », et il utilisera le client. La skill fixe deux règles à l’agent : n’armer l’extinction que si vous l’avez demandé explicitement, et ne jamais changer un interrupteur que vous n’avez pas mentionné. Le texte complet est dans [skill/lasttrack/SKILL.md](skill/lasttrack/SKILL.md).

Claude.ai et l’application web ne sont pas pris en charge : la skill pilote une application Mac locale. D’autres agents peuvent utiliser directement le client `lasttrack`.

**Garde de l’agent.** Le plugin et la skill apportent un hook Claude Code, `skill/lasttrack/scripts/guard-arm.sh`, qui lit chaque commande Bash avant qu’elle s’exécute. Quand une commande armerait l’action de fin (`lasttrack shutdown arm` avec n’importe quelles options, par n’importe quel chemin, derrière `sudo`, `env`, `time`, `stdbuf`, `script`, `unbuffer`, `watch`, `find -exec`, `nohup sh -c '…'`, `bash -eo pipefail -c '…'`, `$(…)` et autres) ou la changerait (`lasttrack config set endAction …`), Claude Code s’arrête et vous demande de confirmer, avec la raison. Trois sortes de commandes passent sans question : les autres commandes `lasttrack`, le texte qui ne fait que citer une commande (dans `grep` ou un message de commit), et une commande avec `--dry-run` ou avec `LASTTRACK_DRY_RUN=1` dans son environnement. C’est la dernière affectation de `LASTTRACK_DRY_RUN` avant la commande qui compte, et `env -u LASTTRACK_DRY_RUN`, `env -i`, `exec -c`, `sudo` et `doas` l’annulent : `LASTTRACK_DRY_RUN=1 sudo lasttrack shutdown arm` déclenche donc la question. Les cas sont dans `scripts/test-guard-arm.sh` ; c’est ce que la garde doit tenir, et rien de plus n’est promis.

Limites. Elle lit le texte d’une seule commande Bash, rien d’autre. Un script écrit dans un fichier puis lancé n’est pas lu, pas plus qu’un autre interpréteur (`python -c`, `perl -e`, `osascript` avec `do shell script`), une fonction ou un alias shell défini dans la même commande, un nom qui n’écrit jamais `lasttrack` (`${l}track`, une copie ou un lien sous un autre nom), un enveloppeur absent de la liste ci-dessus, ou une requête envoyée directement au socket de contrôle de l’app. Une variable est lue avec la valeur que la même commande lui donne ; une valeur qu’elle ne peut pas connaître ne déclenche la question que si la commande contient `arm` ou `endAction`. Un shell qui lit ses commandes depuis un tube déclenche la question dès que la commande cite lasttrack. Seul Claude Code exécute les hooks, et seulement pour son outil Bash : les autres agents, les autres outils et le client tapé à la main ne sont pas gardés.

Quand elle démarre. Le plugin lance le hook dès le début de chaque session (`hooks/hooks.json`). Une skill liée par `scripts/install.sh` le lance depuis son propre en-tête, que Claude Code ne lit qu’au premier usage de la skill dans une session : d’ici là le hook n’est pas là. Pour garder dès la première commande avec une skill liée, ajoutez un hook au niveau utilisateur qui pointe vers le script, dans `~/.claude/settings.json` (c’est un extrait à fusionner à la main ; rien ne l’installe) :

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          { "type": "command", "command": "\"$HOME/.claude/skills/lasttrack/scripts/guard-arm.sh\"" }
        ]
      }
    ]
  }
}
```

Avec ce hook, et une skill déjà utilisée ou le plugin installé, la garde lit une commande plus d’une fois ; chaque lecture donne la même réponse.

Le dépôt est aussi une place de marché de plugins Claude Code (`.claude-plugin/`) : la skill s’installe sans cloner le dépôt, avec `/plugin marketplace add Enzojol/LastTrack` puis `/plugin install lasttrack@lasttrack`. Le plugin contient la skill et son hook de garde (`hooks/hooks.json`) ; l’app et le client `lasttrack` viennent toujours de `scripts/install.sh`.

## FAQ

**La règle sudoers est-elle sûre ?**
Elle autorise deux commandes exactes et rien d’autre : `pmset -a disablesleep 0` et `pmset -a disablesleep 1`. sudo compare la liste d’arguments à l’identique, donc tout autre appel à `pmset` demande toujours un mot de passe. Le coût, en toute honnêteté : n’importe quel programme déjà exécuté sous votre compte peut utiliser ces deux commandes sans mot de passe, donc garder votre Mac éveillé dans un sac. Il ne peut rien exécuter d’autre en root. Si vous ne voulez pas de cela, sautez l’invite administrateur ; tout fonctionne sauf l’interrupteur capot fermé. Détails dans [SECURITY.md](SECURITY.md).

**Que se passe-t-il si l’app plante pendant que le Mac est maintenu éveillé ?**
Un petit chien de garde détaché constate que le processus de l’app a disparu et remet le réglage à zéro en 5 secondes environ. Si cela échoue aussi, par exemple après une coupure de courant, le démon de remise à zéro le fait au démarrage suivant, mais seulement si le drapeau de propriété de Last Track est présent : un réglage posé par quelqu’un d’autre n’est donc jamais touché. Last Track part du principe que le réglage peut survivre à un redémarrage, c’est pourquoi il le remet aussi à zéro avant chaque extinction. Si la règle sudoers est retirée alors que l’app maintient le Mac éveillé, l’app ne peut pas remettre le réglage à zéro seule ; la ligne capot fermé le dit et propose un bouton qui ouvre une fenêtre administrateur pour le faire.

**Ça marche sur batterie ?**
Oui. L’empêchement de la veille automatique fonctionne sur batterie au-dessus du seuil. Le maintien capot fermé fonctionne aussi sur batterie, et se relâche sous le seuil, 15 % par défaut (il reprend 5 points plus haut ou sur secteur), ou quand le Mac chauffe. Un MacBook fermé dans un sac chauffe et vide sa batterie : utilisez l’interrupteur capot fermé en connaissance de cause. Le seuil, de 5 à 95 %, se change dans les Réglages ou avec `lasttrack config set batteryFloor <pourcentage>`.

**Pourquoi macOS dit que l’app ne peut pas être ouverte ?**
Parce qu’elle n’est pas notarisée. Une copie que vous compilez vous-même avec `scripts/install.sh` n’est pas mise en quarantaine, donc macOS la laisse s’exécuter. La copie précompilée d’une version publiée, téléchargée dans un navigateur, est en quarantaine et seulement signée ad hoc : le premier lancement est bloqué, et il faut ouvrir Réglages Système > Confidentialité et sécurité, descendre jusqu’à la section Sécurité, choisir « Ouvrir quand même » (proposé pendant environ une heure après la tentative bloquée) et saisir votre mot de passe. Le Ctrl-clic > Ouvrir ne marche plus pour cela depuis macOS 15. Des versions notarisées sont prévues dans la feuille de route.

**Comment vérifier une version téléchargée ?**
Chaque version contient `SHA256SUMS` et une attestation de provenance signée pour le zip. Dans le dossier qui contient les deux fichiers :

```sh
shasum -a 256 -c SHA256SUMS
gh attestation verify LastTrack-<version>.zip --repo Enzojol/LastTrack
```

La première ligne compare le zip à la somme de contrôle, la seconde vérifie que le workflow de publication de ce dépôt l’a produit.

**Quels agents sont pris en charge ?**
Claude Code (sessions, sous-agents, agents de workflow et commandes d’arrière-plan, dans `~/.claude` et dans d’autres dossiers désignés par `CLAUDE_CONFIG_DIR`) et les sessions Codex (dans `~/.codex` et dans les dossiers `CODEX_HOME`), lus dans leurs fichiers, dans les versions listées dans [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md). Aider, Amp, Crush, Cursor Agent, Gemini CLI, GitHub Copilot CLI, Goose, opencode, Qwen Code et les noms ajoutés dans les Réglages ne sont vus que par leur processus : l’app sait qu’ils tournent et utilisent le CPU, pas ce qu’ils font. Les sous-agents de Codex ne sont pas encore listés.

**Pourquoi le maintien capot fermé s’est-il arrêté tout seul ?**
Il se relâche pour trois raisons, indiquées sur sa ligne et, si vous avez activé les notifications, annoncées : la batterie est passée sous le seuil, le Mac a chauffé, ou la durée maximale est écoulée (12 heures d’affilée par défaut ; `lasttrack config set lidHoldCapHours 0` la supprime). L’interrupteur reste activé après une limite, et le couper puis le rallumer relance un décompte.

**Les notifications sont-elles envoyées pour de vrai ?**
Seulement après que vous les avez activées dans les Réglages. macOS peut les refuser à une version sans Developer ID ; la fenêtre Réglages le dit alors. `lasttrack doctor` indique l’état.

**Pourquoi ma session manque-t-elle dans la liste ?**
Regardez `lasttrack doctor` : il liste les dossiers Claude Code où l’app cherche. Une session lancée avec un autre `CLAUDE_CONFIG_DIR` est trouvée par son processus, sauf si ce dossier est hors de votre dossier personnel ou dans un emplacement que macOS protège (Documents, Bureau, Téléchargements, iCloud Drive) : doctor le nomme alors, et l’ajouter dans les Réglages le fait lire ; un dossier qu’aucun processus en cours ne désigne peut être ajouté dans les Réglages (ou avec `lasttrack config set extraClaudeRoots ~/.claude-work`). Une session qui annonce « occupée » depuis 30 minutes sans que rien ne bouge est affichée comme incertaine et quitte la liste.

**Envoie-t-elle quoi que ce soit quelque part ?**
Non. Rien ne quitte le Mac : pas de télémétrie, pas de vérification de mise à jour, aucune connexion réseau. Le seul socket est un socket Unix local pour le client en ligne de commande. Vous pouvez le vérifier : `grep -rnE 'URLSession|import Network|AF_INET' Sources` ne trouve rien. L’app ne lance que des processus locaux (`sudo`, `pmset`, `osascript`, `/bin/sh`, `ioreg` et `open`, chacun par son chemin absolu).

## Limites connues

- Pas notarisée : macOS bloque le premier lancement d’une copie téléchargée (voir « Pourquoi macOS dit que l’app ne peut pas être ouverte ? »).
- Pas de version Intel, et seul Apple silicon est testé. macOS 14 et 15 ne sont pas testés.
- Un seul compte par Mac pour l’autorisation capot fermé : le fichier de règle est commun à tous les comptes, et le dernier compte qui l’installe en devient le titulaire.
- « Lancer au démarrage » demande que l’app soit sur un disque interne : une copie sur une image disque, un disque externe ou un volume en lecture seule est refusée.
- Un agent suivi uniquement par son processus est compté comme terminé après 10 minutes calmes.
- Les agents dans un conteneur, une machine virtuelle, en SSH, ou absents de la liste de [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) ne sont pas vus (voir « Comment elle trouve les agents »).
- VoiceOver et l’usage au clavier seul n’ont pas encore été testés à la main.

## Comparaison

Une carte courte et factuelle, à jour de décembre 2026. Elle vient du README de chaque projet et, pour la plupart, d’une lecture de son code source (rien n’a été compilé ni lancé). Le domaine évolue vite : vérifiez avant de vous y fier, et ouvrez une issue si quelque chose est périmé. Chaque projet ci-dessous fait bien quelque chose que Last Track ne fait pas.

| Projet | Ce qu’il fait et que Last Track ne fait pas | Ce que Last Track fait et que lui ne fait pas |
|---|---|---|
| [Adrafinil](https://github.com/kageroumado/adrafinil) | Des hooks pour une onzaine d’agents, donc une connaissance exacte de chaque tour ; un programme auxiliaire privilégié avec coupure thermique ; un serveur MCP ; un menu de maintien de 15 minutes à un jour ; un récapitulatif à l’ouverture du capot ; Homebrew et mise à jour intégrée | Lecture sans hook, avec des lignes pour les sous-agents, les agents de workflow et les commandes d’arrière-plan ; une extinction ou une veille quand tout est fini, derrière un compte à rebours ; aucun réseau |
| [Keepwatch](https://github.com/AgentSkillDeck/keepwatch) | Agents trouvés par analyse des processus, un schéma d’URL, une version signée, des bêtas Linux et Windows ; une session capot fermé avec ses propres limites | Lit l’état propre de Claude Code et de Codex au lieu de le deviner au CPU ; une action de fin ; une remise à zéro au démarrage du réglage capot fermé |
| [Agent Session Pilot](https://github.com/CharlonTank/agents-sleep-preventer) | Claude Code, Codex et Hermes par hooks ; clic pour atteindre un terminal ; veille nocturne ; un pont Telegram ; versions notarisées, Homebrew, versions Linux et Windows | Ni hook ni réseau ; sous-agents et agents de workflow en lignes ; un compte à rebours avec touche d’annulation ; l’extinction en plus de la veille |
| [Crema](https://github.com/karanb192/crema) | Lit le même fichier d’état, et l’environnement des processus pour les dossiers Claude ; maintiens manuels de 30 minutes à 8 heures, un réglage pour l’écran, un registre des heures ; une version notarisée et un cask Homebrew | Un mode capot fermé, une action de fin, des notifications, un client en ligne de commande avec `doctor`, les fichiers de Codex et les lignes de sous-agents (son README n’en liste aucun) |
| [thumbs-out](https://github.com/mj0lken/thumbs-out) | Un catalogue d’une vingtaine d’agents par processus, des statistiques de temps d’éveil, un mode capot fermé, un cask Homebrew | Les dossiers `CLAUDE_CONFIG_DIR`, les lignes de sous-agents, les notifications, une action de fin, un client en ligne de commande |
| [cc-vigil](https://github.com/yasyf/cc-vigil) | Des actions Raccourcis, une vue des tâches en attente tirée de la transcription, une version notarisée et un cask Homebrew (sous une licence non commerciale) | Aucun hook à installer, Codex et d’autres agents, une action de fin |
| [Sleep Switch](https://github.com/mistermantas/macos-sleep-switch) | Analyse des processus pour une quinzaine d’agents, veille après le dernier, une extinction dans sa version à télécharger directement, contrôle des ventilateurs, une app compagnon iOS | Un compte à rebours visible avec touche d’annulation, des lignes de sous-agents, un client en ligne de commande avec `doctor` et `wait`, et la lecture de l’état des agents dans des fichiers |
| Moniteurs de notch et de barre d’état, par exemple [coucou](https://github.com/Louis-CFM/coucou) et [agent-hud-open](https://github.com/jazzenchen/agent-hud-open) | Montrer les agents et leur état d’un coup d’œil, répondre aux demandes d’autorisation depuis la liste, un public bien plus large | Garder le Mac éveillé et l’éteindre pour vous ; eux sont des moniteurs |
| Claude Code lui-même | `claude agents` liste les sessions en arrière-plan dans le terminal (aperçu de recherche) ; Claude Code empêche la veille automatique pendant qu’il travaille | Un maintien capot fermé, une action de fin, et une liste qui couvre Claude Code, Codex et d’autres outils |
| Amphetamine, KeepingYouAwake, Caffeine, `caffeinate` | Maintien éveillé général avec des déclencheurs et un long historique | La connaissance des agents |

Où en est Last Track : il lit l’état des agents dans des fichiers et des processus, sans hook ni réseau, n’écrit rien dans les fichiers d’un agent, liste sous-agents, agents de workflow et commandes d’arrière-plan en lignes, voit dans tout ce qu’il ne sait pas lire une raison de ne pas éteindre, et l’éteint ou le met en veille avec un compte à rebours annulable. Plusieurs outils ci-dessus mettent aussi le Mac en veille à la fin du travail ; d’après ces sources, seul [Sleep Switch](https://github.com/mistermantas/macos-sleep-switch) propose aussi une extinction (après une boîte de confirmation et un court contrôle d’inactivité, dans sa version à télécharger directement), et aucun ne montre de compte à rebours. Ce qui lui manque : une version signée et notarisée, Homebrew, une version Intel, un serveur MCP, un schéma d’URL, un raccourci clavier global, des hooks pour un état exact chez plus d’agents, et des versions Linux ou Windows.

## Feuille de route

Dans l’ordre où la comparaison ci-dessus laisse penser que les utilisateurs y tiendront. Ce sont des directions, pas des promesses ; ouvrez une demande de fonctionnalité pour donner votre avis.

1. Des versions signées et notarisées, avec un cask Homebrew, pour qu’un téléchargement s’ouvre sans le détour par Gatekeeper.
2. Une version Intel (universelle), et des tests sur macOS 14 et 15.
3. Un schéma d’URL et des actions Raccourcis, puis un serveur MCP, pour que d’autres outils pilotent les interrupteurs.
4. Un raccourci clavier global pour le maintien manuel et l’action de fin.
5. Un état plus précis pour plus d’agents, en commençant par les sous-agents de Codex, et un recoupement avec `claude agents`.
6. Plus d’actions de fin (verrouiller, éteindre l’écran, un hook de commande) et une commande ou un webhook lancé sur événement.
7. Un registre d’éveil : ce qui a gardé le Mac éveillé, combien de temps, et un récapitulatif à votre retour.
8. Plus de langues : la table des textes est faite pour cela (voir [CONTRIBUTING.md](CONTRIBUTING.md#adding-a-language), en anglais).

## Documentation

La documentation détaillée est en anglais.

- [SECURITY.md](SECURITY.md) : modèle de menace et façon de signaler une vulnérabilité.
- [docs/SAFETY.md](docs/SAFETY.md) : chaque propriété de sûreté, le test qui la tient et le job de CI qui le lance.
- [docs/PERFORMANCE.md](docs/PERFORMANCE.md) : temps de scan, CPU au repos et mémoire mesurés, avec la machine et la date.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) : modules, le tick, la politique, la chaîne de sécurité.
- [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) : quels fichiers et champs de Claude Code et de Codex sont lus, et les noms de processus surveillés.
- [docs/TESTING.md](docs/TESTING.md) : les vérifications manuelles qui demandent votre mot de passe, votre capot ou une vraie extinction.
- [docs/brand](docs/brand/README.md) : l’icône, le logotype, les couleurs et la façon de les redessiner.
- [CONTRIBUTING.md](CONTRIBUTING.md) et [CHANGELOG.md](CHANGELOG.md).

## Indépendance

Last Track est un projet open source indépendant. Il n’est ni affilié à Anthropic ou à un autre éditeur d’agents, ni approuvé ou parrainé par eux. Claude, Claude Code, Codex et les autres outils cités ici sont des marques de leurs propriétaires respectifs, citées ici uniquement pour dire avec quels logiciels l’app fonctionne.

## Licence

[MIT](LICENSE), pour le code comme pour les visuels (icône, logotype, bannière). L’app n’embarque aucune police. Le logotype est tracé d’après Inter, sous SIL Open Font License 1.1 ; son texte de licence est dans [Assets/fonts/Inter](Assets/fonts/Inter).
