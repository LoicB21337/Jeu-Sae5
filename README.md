**Mise en place du serveur local (uniquement pour les tests)**


## Étapes
1. Installer multipass
2. Éditer `config.env` : `GODOT_VERSION`, `GODOT_PROJECT_DIR`.
3. Créer les VMs : `./setup-vms.sh`
4. Déployer : `./deploy.sh` (Relancer ce script à chaque modification du serveur !)

Sous Windows, lancer les scripts depuis **Git Bash** ou **WSL** (avec `multipass.exe` dans le PATH).

À la fin, `deploy.sh` affiche l'IP à utiliser dans le client.

## Tests
```bash
curl http://<IP_VM_JEU>:3000/health                    # -> {"ok":true,"rooms":0,"warm":1}
curl -X POST http://<IP_VM_JEU>:3000/rooms            # -> {"code":"K7QM","host":"...","port":7778,"ready":true}
curl -X POST http://<IP_VM_JEU>:3000/rooms/K7QM/join  # -> 200, ou 409 si la salle est pleine

# L'orchestrateur garde une salle Godot préchauffée : POST /rooms répond en
# quelques millisecondes. `WARM_ROOMS=0` dans son .env désactive cette réserve.
multipass exec jeu -- journalctl -u orchestrator -n 50 --no-pager | grep -E 'préchauffée|prête pour le client|Godot prêt'

multipass exec jeu -- journalctl -u orchestrator -f       # logs de l'orchestrateur
multipass exec services -- journalctl -u services-api -f  # logs de l'API
multipass exec services -- sudo -u postgres psql jeu -c "SELECT * FROM sessions;"
```


---

# Déploiement sur les VMs de l'université (Two the Past)

| VM | IP | Rôle |
|---|---|---|
| jeu | 10.1.136.64 (two-the-past.duckdns.org) | HTTPS sur le port 443 (Caddy) : lobby, salles en WebSocket (`wss://…/salle/<port>`), version web (`/jeu/`) |
| services | 10.1.136.49 | API (port 4000, seulement depuis la VM jeu) + PostgreSQL |

Accès : VPN de l'université actif, depuis Git Bash / WSL.

## 1. Valeurs locales : `config.local.env` (jamais commité)

`config.env` ne contient que des valeurs d'exemple. Les vraies valeurs vont dans `config.local.env`, qui les remplace :

```
MODE=ssh
JEU_SSH=alexandru.coman@10.1.136.64
SERVICES_SSH=alexandru.coman@10.1.136.49
JEU_PUBLIC_HOST=10.1.136.64
API_KEY=<secret>
DB_PASSWORD=<le mot de passe déjà utilisé pour l'utilisateur PostgreSQL "jeu">
HTTPS=yes
TLS_MODE=files
LOBBY_DOMAIN=10.1.136.64
TLS_CERT_FILE=<chemin>/tls-out/fullchain.pem
TLS_KEY_FILE=<chemin>/tls-out/privkey.pem
```

## 2. Déployer

```bash
bash deploy.sh
```

Le script : dossier `bdd/` appliqué à la base + 65 tests sur une base séparée ; Godot installé (et lancé sous émulation si le processeur de la VM n'a pas SSE4.2, voir `DIAGNOSTIC.md`) ; services systemd adaptés au compte de la VM ; pare-feu. À surveiller dans la sortie : `>> Tests de la base : 65 réussis`, `>> Test du serveur Godot : OK`.

## 3. Client

`Scripts/session.gd` : `LOBBY_URL = "https://10.1.136.64"` (la ligne Multipass, en HTTP, est en commentaire juste au-dessus). Le jeu embarque `certs/ca.crt`, le certificat de notre autorité « Two the Past CA » (voir `HTTPS.md`), et toutes les requêtes passent par `Session.tls_options()`. Le **serveur Godot** utilise aussi cette adresse pour enregistrer la progression : elle doit être celle de la VM jeu dans le projet déployé. Réexporter le jeu après tout changement.

## 4. Vérifier (VPN actif)

```bash
curl --ssl-no-revoke --cacert tls-out/ca.crt https://10.1.136.64/health   # {"ok":true,"rooms":0,"warm":1}  (--ssl-no-revoke : curl de Windows seulement)
ssh alexandru.coman@10.1.136.64 'journalctl -u orchestrator -n 30 --no-pager'
ssh alexandru.coman@10.1.136.49 'tail -n 5 ~/logs/salles.log'      # historique des salles
ssh -t alexandru.coman@10.1.136.49 'sudo -u postgres psql jeu -c "SELECT player_id, nickname FROM players;"'
```

L'historique des salles est dans `~/logs/salles.log` sur la VM services (il n'est plus effacé à chaque déploiement).

Version web et passage à WebSocket : voir `WEB.md`.
