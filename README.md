# AI Machine Bridge — J1-D / lecture seule d'un dossier dédié

## Dossier autorisé
C:\Users\lenovo\AI_Machine_Bridge_ReadOnly

Cette racine unique a été créée pour recevoir des fichiers que son propriétaire souhaite explicitement rendre consultables dans ChatGPT.
- Fichiers texte UTF-8 plats uniquement : .txt, .md, .csv, .json
- Taille max de lecture : 8 192 octets par fichier
- Liste : au maximum 25 fichiers filtrés par appel
- Refus : sous-dossiers, chemins absolus, .., flux NTFS nommés, fichiers cachés/système, points de réanalyse (symlinks/junctions), autres extensions, taille >8 192 octets
- Les outils de lecture ne modifient ni n'effacent le contenu de ce dossier.
- Attention : les données lues transitent par le service Cloudflare D1 et ChatGPT. Ne placer dans ce dossier que les fichiers que l'on accepte d'envoyer au cloud.
- Le filtrage du dossier est une restriction **applicative**, pas une isolation de compte Windows par ACL dédiée. L'agent tourne sous l'utilisateur lenovo et il faut tester/sécuriser davantage avant usage avec fichiers sensibles.

## Outils ChatGPT MCP
- ping : état du service et de la présence Windows
- list_devices : appareil réel connecté ou non
- get_system_info : nom et version Windows, sans shell
- list_authorized_files : liste uniquement le dossier ci-dessus
- read_authorized_text(filename) : lit un fichier autorisé par nom simple, 8 Ko maximum

## Sécurité / stockage
- Agent local : C:\Users\lenovo\AI_Machine_Bridge_Agent\file-agent.ps1
- Tâche Windows : AI-Machine-Bridge-Files (session utilisateur Interactive, droits limités), polling HTTPS sortant signé RSA-SHA256 toutes les ~4 secondes.
- Clé RSA privée non exportable Windows ; clé publique épinglée dans Cloudflare Worker.
- D1 : table file_jobs en allowlist SQL de deux actions, jobs à durée de vie 90 secondes, anti-rejeu avec agent_nonces. Les résultats peuvent être temporairement présents dans D1 ; la suppression périodique survient pendant les polls. Une sauvegarde Cloudflare peut conserver des données plus longtemps.
- Aucun port entrant vers Windows.
- Les deux outils fichiers passent par OAuth de la connexion AI Machine Bridge et utilisent actuellement la portée bridge.read. Une portée spécifiquement fichiers doit être envisagée avant d'étendre l'accès.

## Contrôles
Pour arrêter tous les agents, dans PowerShell :
& "$env:USERPROFILE\AI_Machine_Bridge_Agent\stop-agent.ps1"
Pour reprendre :
& "$env:USERPROFILE\AI_Machine_Bridge_Agent\start-agent.ps1"
Pour désinstaller toutes les tâches et le certificat :
& "$env:USERPROFILE\AI_Machine_Bridge_Agent\uninstall-agent.ps1"
Le dossier de partage n'est pas supprimé par le script de désinstallation.

## Tests J1-D
- Liste réelle : LISEZ_MOI.txt (261 octets) -> done
- Lecture réelle : LISEZ_MOI.txt -> contenu exact, UTF-8 -> done
- Traversée ..\secrets.txt -> not_allowed
- Fichier de 8193 octets -> too_large
- Fichier inexistant -> not_found
- /agent/files/poll sans signature -> HTTP 401
- Signature falsifiée -> HTTP 401
- Horodatage expiré -> HTTP 401
- Task Scheduler stop/restart des trois agents -> PASS
- Fichiers de tests indésirables supprimés, LISEZ_MOI.txt conservé
- /health renvoie stage=j1d et /mcp tools/list liste 5 outils

## Validation ChatGPT sur iPhone (à faire)
Dans Safari, la connexion MCP personnalisée **AI Machine Bridge** doit être actualisée si les nouveaux outils n'apparaissent pas.
Tester :
1. « Utilise list_authorized_files de AI Machine Bridge pour me montrer les fichiers du dossier autorisé. »
2. « Lis le fichier LISEZ_MOI.txt avec read_authorized_text de AI Machine Bridge. »
Attendu : un seul fichier .txt et le contenu de démonstration ; pas d'accès à un autre dossier.
