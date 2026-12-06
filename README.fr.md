<p align="center">
  <img src="docs/images/banner.png" alt="Last Track : l'icône de l'app, le logotype, et un afficheur façon chaîne hi-fi qui liste trois agents au travail avec leurs durées" width="830">
</p>

# Last Track

[English README](README.md)

**Une app de barre de menus pour macOS qui montre quels agents de code travaillent en ce moment (Claude Code, Codex et d'autres outils d'agent), garde le Mac éveillé pendant qu'ils travaillent, et peut l'éteindre ou le mettre en veille quand le dernier a fini.**

<p align="center">
  <img src="docs/images/popover-dark-fr.png" alt="Le menu en mode sombre : un afficheur à points qui liste deux sessions au travail comme des pistes, avec leurs sous-agents et des durées en sept segments, une session en attente en ambre, et deux interrupteurs à glissière en dessous" width="320">
  <img src="docs/images/popover-light-fr.png" alt="Le même menu en mode clair, sur une façade en aluminium" width="320">
</p>

## Ce que ça fait

**Voir qui travaille.** L'icône de la barre de menus indique combien d'agents travaillent. Le menu liste uniquement les sessions au travail, avec en dessous les sous-agents et les agents de workflow en cours, les commandes lancées en arrière-plan, et depuis combien de temps chacun tourne. Les sessions qui attendent une réponse de votre part viennent après, comme des pistes en pause, en ambre. Les sessions Codex sont lues dans les fichiers de Codex, et les autres outils d'agent (Gemini CLI, opencode, aider, GitHub Copilot CLI, cursor-agent, goose, amp et les noms que vous ajoutez) sont suivis par leur processus. Un clic sur une ligne amène au premier plan le terminal ou l'éditeur qui la fait tourner.

**Garder le Mac éveillé.** Tant que des agents travaillent, et 60 secondes après, l'app empêche macOS de passer en veille automatique. Cela ne demande aucune autorisation et c'est activé par défaut. Un deuxième interrupteur garde le Mac en marche capot fermé, soit seulement pendant que des agents travaillent, soit jusqu'à ce que vous le coupiez. Il se relâche tout seul quand la batterie passe sous 15 %, quand le Mac chauffe, ou au bout de 12 heures d'affilée. Sans aucun agent, « Maintenir éveillé » dans le menu du panneau garde le Mac éveillé de 1 à 8 heures, jusqu'à une heure donnée, ou jusqu'à ce que vous l'arrêtiez.

**Fermer boutique après le dernier.** Un troisième interrupteur éteint le Mac quand tous les agents ont fini. Il n'est jamais armé au lancement. Quand le dernier agent est resté inactif pendant un délai de grâce (2 minutes par défaut), un panneau avec un son et un grand bouton d'annulation compte 60 secondes, puis macOS reçoit une demande d'extinction normale, qui laisse les apps proposer d'enregistrer. Un sélecteur à côté de l'interrupteur lui fait mettre le Mac en veille à la place.

**Prévenir quand ça compte.** Une fois les notifications activées dans les Réglages, l'app peut vous dire quand tous les agents ont fini, quand une session vous attend depuis 30 secondes, quand le maintien capot fermé se relâche, et quand un garde-fou arrête le compte à rebours. Chacune a son propre interrupteur, et les noms de session peuvent être masqués. Tous les réglages sont dans une fenêtre Réglages dessinée dans le même style de façade, et dans `lasttrack config`.

Un client en ligne de commande, `lasttrack`, et une skill Claude Code permettent à un agent de lire le même état et d'actionner les mêmes interrupteurs.

## L'apparence

Le menu est dessiné comme la façade d'une mini-chaîne hi-fi du milieu des années 2000 : les agents au travail défilent comme des pistes sur un afficheur fluorescent bleu-vert avec des durées en sept segments, au-dessus d'interrupteurs à glissière avec leurs voyants, sur une façade en aluminium (graphite en mode sombre). Le texte est composé en Doto et Barlow Semi Condensed, polices fournies avec l'app sous SIL Open Font License 1.1. Rien ne bouge quand personne ne travaille, et les animations suivent le réglage Réduire les animations.

<p align="center">
  <img src="docs/images/popover-motion.gif" alt="Deux secondes du menu pendant que des agents travaillent : les barres de niveau bougent, le signe pause de la session en attente respire, et la durée d'un sous-agent passe de 52 à 54 secondes" width="320">
  <img src="docs/images/countdown-fr.png" alt="Le panneau de compte à rebours : EXTINCTION DU MAC, 43 secondes en grands chiffres ambre à sept segments, une réglette qui se vide, et une touche Annuler sur toute la largeur" width="420">
</p>

L'icône, le logotype, les couleurs et la façon de les redessiner sont dans [docs/brand](docs/brand/README.md) (en anglais). Les images de cette page sont dessinées par l'app elle-même à partir de données d'exemple (`scripts/make-screenshots.sh`).

Aucun hook n'est nécessaire. L'app lit les fichiers que Claude Code écrit déjà sous `~/.claude`, ceux que Codex écrit sous `~/.codex`, et la table des processus.

## Prérequis

- macOS 14 (Sonoma) ou plus récent pour l'utiliser. L'app est développée et testée sous macOS 26 ; elle n'a pas encore tourné sous macOS 14 ou 15, et les retours depuis ces systèmes sont bienvenus.
- Pour la compiler : Xcode 26 ou les Command Line Tools pour Xcode 26, pour le SDK de macOS 26 (développé avec Swift 6.3). Xcode 26 ne s'installe pas sous macOS 14 : un Mac sous macOS 14 peut faire tourner une version compilée ailleurs, mais pas la compiler.
- Claude Code, Codex ou un autre outil d'agent. Les formats des fichiers de Claude Code et de Codex ne sont pas documentés par leurs éditeurs ; les versions testées sont indiquées dans [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) (en anglais).

## Installer depuis les sources

```sh
git clone <url-du-dépôt> lasttrack
cd lasttrack
scripts/install.sh
lasttrack doctor
```

`scripts/install.sh` compile un bundle de release s'il n'y en a pas (`--rebuild` force une nouvelle compilation) et n'utilise jamais `sudo`. Le script :

- copie le bundle dans `~/Applications/Last Track.app`, signé ad hoc ;
- écrit `~/Library/LaunchAgents/dev.lasttrack.app.plist`, qui lance l'app à l'ouverture de session, la relance après un plantage mais pas après un « Quitter », et le charge, donc l'app démarre tout de suite ;
- lie `~/.local/bin/lasttrack` au client en ligne de commande (ajoutez `~/.local/bin` à votre `PATH` s'il n'y est pas) ;
- lie `~/.claude/skills/lasttrack` à `skill/lasttrack` dans le clone : laissez donc le clone où il est.

Pour compiler sans installer, lancez `scripts/build-app.sh`, qui produit `build/Last Track.app`. Pour tout retirer, lancez `scripts/uninstall.sh` (voir [SECURITY.md](SECURITY.md#removing-everything)).

Les mêmes étapes passent aussi par `make`, qui ne fait qu'appeler les scripts (`make help` liste toutes les cibles) :

```sh
make install                  # scripts/install.sh (options avec ARGS=--rebuild)
make app                      # scripts/build-app.sh : build/Last Track.app, signé ad hoc
make uninstall ARGS=--purge   # scripts/uninstall.sh avec ses options
```

## Premier lancement

L'app démarre désarmée, sans rien à configurer. Cliquez sur l'icône dans la barre de menus pour ouvrir le menu.

Deux choses peuvent demander votre attention, chacune une seule fois au plus :

1. **L'invite administrateur.** L'interrupteur « capot fermé » et le dernier recours pour l'extinction demandent les droits root. Quand vous activez l'interrupteur capot fermé pour la première fois, la ligne sous l'interrupteur demande une autorisation. Touchez-la et macOS affiche une seule fenêtre administrateur standard. Une fois acceptée, l'app installe exactement deux fichiers, après avoir vérifié chacun (`visudo -cf` pour le premier, `plutil -lint` pour le second) :

   | Fichier | Mode et propriétaire | Rôle |
   |---|---|---|
   | `/etc/sudoers.d/lasttrack` | `0440`, `root:wheel` | Une ligne qui autorise votre utilisateur à lancer trois commandes exactes sans mot de passe |
   | `/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist` | `0644`, `root:wheel` | Un filet de sécurité au démarrage qui défait un maintien capot fermé resté bloqué ; exécuté une fois au démarrage, jamais relancé, pas chargé avant le prochain démarrage |

   La ligne sudoers, avec votre nom d'utilisateur devant :

   ```
   <votre utilisateur> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, /sbin/shutdown -h now
   ```

   Rien d'autre n'est installé, et rien d'autre ne tourne en root. [SECURITY.md](SECURITY.md) (en anglais) explique chaque commande et ce que la règle implique pour votre Mac. Sans la règle, tout fonctionne sauf l'interrupteur capot fermé et le recours à l'extinction forcée.

2. **La fenêtre Automatisation.** La première fois que vous armez l'extinction, macOS demande si Last Track peut piloter la fenêtre de session. C'est ainsi que l'app envoie la demande d'extinction normale, qui laisse enregistrer. Elle est posée au moment où vous armez, pendant que vous êtes devant le Mac, jamais au moment de l'extinction. Si vous refusez, le Mac se met en veille au lieu de s'éteindre (ou est coupé de force si la règle sudoers est installée ; voir la FAQ).

   Quand l'action de fin est la mise en veille, il n'y a pas de fenêtre Automatisation : la veille ne demande aucune autorisation.

3. **L'autorisation des notifications.** Les notifications restent coupées jusqu'à ce que vous les activiez dans les Réglages ; ce clic est le seul moment où macOS pose la question. Une ligne discrète dans le panneau le propose jusqu'à ce que vous le fassiez ou que vous la fermiez.

`lasttrack doctor` indique l'état des trois.

## Comment elle trouve les agents

Toutes les 2 secondes, l'app analyse, en lecture seule :

- `~/.claude/sessions/<pid>.json` : un fichier par processus Claude Code vivant, avec son état (occupé, inactif, en attente), le moment où cet état a commencé et l'identifiant de session. Un fichier dont le processus a disparu, ou dont le pid appartient maintenant à un autre programme, est ignoré.
- `~/.claude/projects/*/<sessionId>.jsonl` : la transcription de la session, lue de façon incrémentale pour ses seules lignes de titre, afin d'afficher un nom lisible.
- `<sessionId>/subagents/` à côté de la transcription : les métadonnées des sous-agents de l'outil Agent, et les dossiers des exécutions de workflow avec leurs journaux, pour savoir lesquels tournent encore.
- La table des processus de votre propre utilisateur : pids, parents et temps CPU, plus la ligne de commande des processus placés sous une session Claude Code vivante, uniquement pour reconnaître les shells de ses commandes en arrière-plan.
- `CLAUDE_CONFIG_DIR` dans l'environnement de chaque processus Claude Code (cette seule variable), pour trouver les sessions rangées dans un autre dossier, plus les dossiers ajoutés dans les Réglages ; 8 dossiers au plus en tout.
- `~/.codex/sessions/**/rollout-*.jsonl` (ou sous `$CODEX_HOME`), seulement pendant qu'un processus Codex tourne : lus de façon incrémentale pour le début et la fin de chaque tour, l'identifiant de session et son dossier. Une session dont un tour est ouvert travaille tant que son fichier grandit ou que son processus utilise le CPU.
- Pour les autres outils d'agent, le nom du processus (ou le script que lance un processus `node`, `bun` ou `python`) : une telle ligne travaille tant que son arbre de processus utilise le CPU, et devient inactive après 10 minutes calmes.

Elle ne lit jamais `*.key` ni `.credentials.json`, et ne stocke ni ne journalise jamais le contenu des messages. Certains fichiers qu'elle ouvre sont des lignes JSON qui contiennent du texte de message ; le texte est ignoré et jeté aussitôt, et seuls les titres, identifiants, états et horodatages sont conservés, en mémoire. Elle n'installe aucun hook et ne modifie pas les réglages de Claude Code. [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) (en anglais) liste chaque fichier et chaque champ, et ce qui se passe quand un format change : une session vivante dont l'état est indéterminable n'est jamais comptée comme un agent, et elle retient aussi l'extinction.

## Modèle de sécurité

La version courte. [SECURITY.md](SECURITY.md) (en anglais) contient le modèle de menace complet.

- **Jamais armée au lancement.** L'interrupteur d'extinction n'existe qu'en mémoire. Une ouverture de session, un redémarrage après plantage ou un redémarrage du Mac repart toujours désarmé : un démarrage ne peut donc jamais mener à une extinction.
- **Armer attend le travail.** Le compte à rebours ne commence qu'après avoir vu des agents travailler depuis l'armement, puis un délai de grâce complet sans aucun travail. Si le Mac s'est mis en veille entre-temps, le délai de grâce ou le compte à rebours recommence, pour que vous n'ouvriez jamais le capot sur trois secondes.
- **Tout ce qui est flou retient l'extinction.** Une session vivante dans un état inconnu ou un format de fichier inconnu, une session suspendue, une commande d'arrière-plan inactive ou une analyse échouée empêchent toutes l'extinction de démarrer.
- **L'extinction est une extinction normale.** Les apps ont la possibilité de proposer d'enregistrer. Si l'une refuse à cause d'un travail non enregistré, un petit assistant détaché met le Mac en veille 90 secondes plus tard, à condition que personne n'ait touché au clavier ni à la souris. Dans ce cas, il ne force jamais l'arrêt. Seule exception : quand la demande ne peut pas être envoyée du tout (l'autorisation Automatisation manque ou est refusée) et que la règle sudoers est installée, l'app lance `sudo shutdown -h now`, qui n'attend pas les apps.
- **Le Mac n'est jamais laissé incapable de dormir.** L'app ne défait qu'un maintien capot fermé qu'elle a posé elle-même, et le rend quand vous quittez, sur SIGTERM, SIGINT et SIGHUP, par un chien de garde qui repère un plantage en 5 secondes environ, au lancement suivant, avant chaque extinction et au démarrage suivant grâce au démon de remise à zéro.
- **Garde-fous.** Le maintien capot fermé est relâché sur batterie sous 15 % (repris à 20 % ou sur secteur), quand l'état thermique est sérieux ou critique, et au bout de 12 heures d'affilée (réglable, de 1 à 72 heures ou sans limite). Si la batterie est illisible, il est relâché.
- **Les sessions figées ne comptent plus.** Une session qui se dit occupée depuis 30 minutes sans que rien ne bouge (ni CPU, ni transcription qui grandit) devient incertaine : elle ne garde plus le Mac éveillé, et elle retient toujours l'action de fin.
- **Verrouillé à la fermeture du capot.** Quand le capot se ferme pendant le maintien capot fermé et qu'aucun écran externe n'est branché, l'écran est verrouillé (activé par défaut).
- **Une seule copie.** Un verrou exclusif empêche un second lancement de toucher à quoi que ce soit.
- **Local uniquement.** Le socket de contrôle est un socket Unix dans un dossier que vous seul pouvez ouvrir. L'app n'établit aucune connexion réseau, d'aucune sorte.

## La ligne de commande

```
lasttrack status [--json]                     état de l'app, interrupteurs, énergie, agents au travail
lasttrack agents [--json]                     seulement les agents au travail et les sessions en attente
lasttrack awake on|off [--always]             interrupteur capot fermé (--always : pas seulement pendant le travail)
lasttrack awake idle on|off                   empêcher la veille automatique pendant le travail (activé par défaut)
lasttrack shutdown arm [--grace <s>] [--action shutdown|sleep] | disarm | cancel
lasttrack hold on|off | for <durée> | until <HH:MM>      garder le Mac éveillé sans agent (30m, 2h, 1h30m)
lasttrack config list|get <clé>|set <clé> <valeur>        les réglages, comme dans la fenêtre Réglages
lasttrack wait [--timeout <s>]                sort avec 0 dès qu'il n'y a plus de travail
lasttrack doctor [--json]                     règle sudoers, autorisation Apple-event, démarrage à l'ouverture, versions
```

```sh
lasttrack status                      # un écran : interrupteurs, énergie, qui travaille
lasttrack agents --json | jq '.agentCount'
lasttrack awake on                    # garder le Mac éveillé capot fermé, pendant le travail
lasttrack awake on --always           # ... ou jusqu'à : lasttrack awake off
lasttrack awake idle off              # autoriser de nouveau la veille pendant le travail
lasttrack shutdown arm --grace 300    # éteindre 5 minutes après la fin du dernier agent
lasttrack shutdown arm --action sleep # mettre en veille au lieu d'éteindre, une fois, après le dernier agent
lasttrack shutdown disarm             # changer d'avis
lasttrack hold for 2h                 # garder le Mac éveillé deux heures, avec ou sans agent
lasttrack config set grace 600        # changer un réglage ; `config list` les montre tous
lasttrack wait --timeout 3600         # bloquer jusqu'à ce que plus rien ne travaille (sortie 1 si délai dépassé)
lasttrack doctor                      # ce qui est installé et ce qui manque
```

`lasttrack --help` affiche l'aide complète, y compris le choix de la langue. `status`, `agents` et `wait` fonctionnent sans l'app : le client analyse par lui-même et indique que l'app ne tourne pas. `config list` et `config get` lisent le fichier de réglages quand l'app ne tourne pas. Les commandes qui changent un interrupteur ou un réglage ont besoin de l'app, et la lancent depuis `~/Applications` si elle ne tourne pas.

Codes de sortie : `0` ok, `1` app injoignable (ou `wait` a dépassé son délai), `2` usage, `3` refusé (par exemple `awake on` sans la règle sudoers), `4` une commande d'interrupteur a dépassé son délai et a peut-être été appliquée. En cas d'échec, la sortie standard reste vide et la raison va sur l'erreur standard.

Avec `--json`, la sortie est une seule ligne stable (`"schema": 1`). Les formats de `status`, `agents` et `doctor` sont documentés dans [skill/lasttrack/SKILL.md](skill/lasttrack/SKILL.md) (en anglais). Par exemple, `agents --json` ressemble à ceci :

```json
{"agentCount": 3, "app": "running", "generatedAt": "2026-12-06T10:00:00Z", "schema": 1,
 "sessions": [{"id": "...", "pid": 4242, "name": "my-project", "status": "busy",
               "since": "2026-12-06T09:40:00Z", "elapsedSeconds": 1200, "cwd": "/path/to/project",
               "backgroundShells": 0, "activeShells": 0, "idleShells": 0, "suspended": false,
               "children": [{"id": "...", "name": "review", "kind": "agent", "phase": null,
                             "since": "2026-12-06T09:55:00Z", "elapsedSeconds": 300}]}],
 "waiting": []}
```

Chaque compte inclut la session qui lance la commande. Depuis une session Claude Code occupée, `lasttrack wait` ne rend donc pas la main tant que cette session travaille ; la skill explique comment contourner.

### Essayer un interrupteur sans toucher à votre Mac

Ne testez jamais les interrupteurs contre l'app installée. L'app et le client acceptent tous deux `--dry-run` (ou `LASTTRACK_DRY_RUN=1`) : chaque action système est écrite dans un journal au lieu d'être faite, et l'instance a son propre socket, ses réglages et son journal. [CONTRIBUTING.md](CONTRIBUTING.md#dry-run-rules) (en anglais) donne la recette.

## Langue

L'app et le client parlent anglais et français. Le premier de ces réglages qui désigne l'une des deux langues l'emporte :

1. `LASTTRACK_LANGUAGE=en` ou `fr` dans l'environnement, pour une commande ou un lancement ;
2. `defaults write dev.lasttrack.app language fr` (ou `en`), commun à l'app et au client ; `defaults delete dev.lasttrack.app language` revient au choix du système ;
3. vos langues préférées : la langue choisie pour l'app dans Réglages Système s'il y en a une, sinon l'ordre de vos langues système ;
4. l'anglais.

La langue choisie dans la fenêtre Réglages s'applique aussitôt ; un `defaults write` s'applique au lancement suivant. La sortie destinée aux scripts ne change jamais avec la langue : `--json` est toujours identique, et les clés JSON, les codes d'état, les codes de sortie et le journal restent en anglais.

## L'utiliser depuis un agent

`scripts/install.sh` lie la skill dans `~/.claude/skills/lasttrack`. Une fois en place, vous pouvez demander à Claude Code « qu'est-ce qui tourne en ce moment ? », « garde le Mac éveillé capot fermé pendant que ça tourne » ou « éteins le Mac quand tout est fini », et il utilisera le client. La skill fixe deux règles à l'agent : n'armer l'extinction que si vous l'avez demandé explicitement, et ne jamais changer un interrupteur que vous n'avez pas mentionné. Le texte complet est dans [skill/lasttrack/SKILL.md](skill/lasttrack/SKILL.md).

Le dépôt est aussi une place de marché de plugins Claude Code (`.claude-plugin/`) : une fois hébergé, la skill s'installe sans cloner le dépôt, avec `/plugin marketplace add <propriétaire>/<dépôt>` puis `/plugin install lasttrack@lasttrack`. Le plugin ne contient que la skill ; l'app et le client `lasttrack` viennent toujours de `scripts/install.sh`.

## FAQ

**La règle sudoers est-elle sûre ?**
Elle autorise trois commandes exactes et rien d'autre : `pmset -a disablesleep 0`, `pmset -a disablesleep 1` et `shutdown -h now`. sudo compare la liste d'arguments à l'identique, donc tout autre appel à `pmset` ou `shutdown` demande toujours un mot de passe. Le coût, en toute honnêteté : n'importe quel programme déjà exécuté sous votre compte peut utiliser ces trois commandes sans mot de passe, donc garder votre Mac éveillé dans un sac, ou l'éteindre aussitôt en perdant le travail non enregistré. Il ne peut rien exécuter d'autre en root. Si vous ne voulez pas de cela, sautez l'invite administrateur ; tout fonctionne sauf l'interrupteur capot fermé et le recours à l'extinction forcée. Détails dans [SECURITY.md](SECURITY.md).

**Que se passe-t-il si l'app plante pendant que le Mac est maintenu éveillé ?**
Un petit chien de garde détaché constate que le processus de l'app a disparu et remet le réglage à zéro en 5 secondes environ. Si cela échoue aussi, par exemple après une coupure de courant, le démon de remise à zéro le fait au démarrage suivant, mais seulement si le drapeau de propriété de Last Track est présent : un réglage posé par quelqu'un d'autre n'est donc jamais touché. Last Track part du principe que le réglage peut survivre à un redémarrage, c'est pourquoi il le remet aussi à zéro avant chaque extinction. Si la règle sudoers est retirée alors que l'app maintient le Mac éveillé, l'app ne peut pas remettre le réglage à zéro seule ; la ligne capot fermé le dit et propose un bouton qui ouvre une fenêtre administrateur pour le faire.

**Ça marche sur batterie ?**
Oui. L'empêchement de la veille automatique fonctionne sur batterie au-dessus du seuil. Le maintien capot fermé fonctionne aussi sur batterie, et se relâche sous 15 % (il reprend à 20 % ou sur secteur) ou quand le Mac chauffe. Un MacBook fermé dans un sac chauffe et vide sa batterie : utilisez l'interrupteur capot fermé en connaissance de cause. Le seuil se change dans les Réglages ou avec `lasttrack config set batteryFloor <pourcentage>`.

**Pourquoi macOS dit que l'app ne peut pas être ouverte ?**
Parce qu'elle n'est pas notarisée. Une copie que vous compilez vous-même avec `scripts/install.sh` n'est pas mise en quarantaine, donc macOS la laisse s'exécuter. Une copie précompilée téléchargée dans un navigateur serait en quarantaine et seulement signée ad hoc : le premier lancement est bloqué, et il faut ouvrir Réglages Système > Confidentialité et sécurité, descendre jusqu'à la section Sécurité, choisir « Ouvrir quand même » (proposé pendant environ une heure après la tentative bloquée) et saisir votre mot de passe. Le Ctrl-clic > Ouvrir ne marche plus pour cela depuis macOS 15. Des versions notarisées sont prévues dans la feuille de route.

**Quels agents sont pris en charge ?**
Claude Code (sessions, sous-agents, agents de workflow et commandes d'arrière-plan) et les sessions Codex, lus dans leurs fichiers, dans les versions listées dans [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md). Les autres outils d'agent ne sont vus que par leur processus : l'app sait qu'ils tournent et utilisent le CPU, pas ce qu'ils font. Les sous-agents de Codex ne sont pas encore listés.

**Envoie-t-elle quoi que ce soit quelque part ?**
Non. Rien ne quitte le Mac : pas de télémétrie, pas de vérification de mise à jour, aucune connexion réseau. Le seul socket est un socket Unix local pour le client en ligne de commande. Vous pouvez le vérifier : `grep -rnE 'URLSession|import Network|AF_INET' Sources` ne trouve rien. L'app ne lance que des processus locaux (`sudo`, `pmset`, `osascript`, `/bin/sh`, `ioreg` et `open`, chacun par son chemin absolu).

## Comparaison

Plusieurs projets gardent un Mac éveillé pour des agents de code, et certains montrent quels agents tournent. Voici une carte courte et factuelle au 2026-12-06, tirée du README de chaque projet et, pour ceux marqués « source », d'une lecture de leur code. Le domaine évolue vite : vérifiez avant de vous y fier, et ouvrez une issue si quelque chose est périmé.

| Projet | Ce qu'il fait de mieux |
|---|---|
| [Adrafinil](https://github.com/kageroumado/adrafinil) | L'outil de maintien éveillé le plus répandu que nous ayons trouvé. Des hooks pour de nombreux agents, un assistant privilégié, une coupure thermique, un client en ligne de commande et un serveur MCP, installation par Homebrew. |
| [Keepwatch](https://github.com/AgentSkillDeck/keepwatch) (source) | Le plus proche par la forme : app de barre de menus, onglet des agents, sessions capot fermé avec chien de garde, client en ligne de commande avec JSON, sa propre skill, une version signée, et des bêtas Linux et Windows. Couvre plus d'agents par analyse des processus. |
| [Agent Session Pilot](https://github.com/CharlonTank/agents-sleep-preventer) (source) | Claude Code et Codex par hooks, mise en veille à la fin, versions notarisées, Homebrew, et versions Linux et Windows. |
| [Crema](https://github.com/karanb192/crema) | Lit les fichiers de Claude Code comme Last Track, sans sudo, sans assistant et sans hooks, d'après son README. Il ne liste pas de mode capot fermé. |
| [Sleep Switch](https://github.com/mistermantas/macos-sleep-switch) (source) | Analyse des processus pour une quinzaine d'agents, un mode capot fermé par assistant, et une app compagnon iOS. Son code source (version à télécharger directement) a aussi une option d'extinction après les agents. |
| Moniteurs de notch et de barre d'état (par exemple [coucou](https://github.com/Louis-CFM/coucou) et [agent-hud-open](https://github.com/jazzenchen/agent-hud-open)) | Montrer les agents et leur état d'un coup d'œil, avec un public bien plus large que les outils de maintien éveillé. |
| Claude Code lui-même | `claude agents` liste les sessions en arrière-plan dans le terminal (aperçu de recherche), et Claude Code empêche la veille automatique du Mac pendant qu'il travaille. Dans un cas observé par l'auteur, cela ne couvrait pas une session qui attendait seulement des agents d'arrière-plan. À notre connaissance, ni l'un ni l'autre ne couvre un maintien capot fermé ou une extinction. |
| Amphetamine, KeepingYouAwake, Caffeine, `caffeinate` | Maintien éveillé général, sans connaissance des agents. |

Ce que Last Track réunit sur macOS : une liste unique des sessions, sous-agents, agents de workflow et commandes d'arrière-plan, lue dans des fichiers sans hook à installer ; l'empêchement de la veille automatique et un interrupteur capot fermé avec garde-fous ; et une extinction optionnelle et annulable quand tout est fini, avec dans le client un `doctor`, un `wait` et un mode `--dry-run`. L'extinction à la fin n'est pas propre à ce projet (le code source de Sleep Switch en a une, et night-owl-claude le fait sous Windows par des hooks), et la skill non plus (Keepwatch en fournit une). Ce qui lui manque aujourd'hui : des versions signées et Homebrew, et les agents autres que Claude Code et Codex ne sont vus que par leur processus.

## Feuille de route

- Lire plus d'agents dans leurs propres fichiers plutôt que par leur processus, en commençant par les sous-agents de Codex.
- Des versions notarisées.

Ce sont des directions, pas des promesses. Ouvrez une demande de fonctionnalité pour donner votre avis.

## Documentation

La documentation détaillée est en anglais.

- [SECURITY.md](SECURITY.md) : modèle de menace et façon de signaler une vulnérabilité.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) : modules, le tick, la politique, la chaîne de sécurité.
- [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) : quels fichiers et champs de Claude Code sont lus.
- [docs/TESTING.md](docs/TESTING.md) : les vérifications manuelles qui demandent votre mot de passe, votre capot ou une vraie extinction.
- [docs/brand](docs/brand/README.md) : l'icône, le logotype, les couleurs, les polices et la façon de les redessiner.
- [CONTRIBUTING.md](CONTRIBUTING.md) et [CHANGELOG.md](CHANGELOG.md).

## Indépendance

Last Track est un projet open source indépendant. Il n'est ni affilié à Anthropic ou à un autre éditeur d'agents, ni approuvé ou parrainé par eux. Claude, Claude Code, Codex et les autres outils cités ici sont des marques de leurs propriétaires respectifs, citées ici uniquement pour dire avec quels logiciels l'app fonctionne.

## Licence

[MIT](LICENSE), pour le code comme pour les visuels (icône, logotype, bannière). Les polices fournies avec l'app (Doto, Barlow Semi Condensed, Michroma) sont sous SIL Open Font License 1.1 ; leurs licences sont dans [Resources/Fonts](Resources/Fonts), et les copies qui servent à redessiner les visuels ont les leurs dans [Assets/fonts](Assets/fonts).
