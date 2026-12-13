**Mise en place du serveur local (uniquement pour les tests)**


## Étapes
1. Installer multipass
2. Copier la configuration : `cp config.env.example config.env`, puis l'éditer (`GODOT_VERSION`, `GODOT_PROJECT_DIR`, et **surtout** `API_KEY` et `DB_PASSWORD`). `config.env` n'est jamais versionné.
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

### Tests automatisés (CI)

La CI GitHub Actions (`.github/workflows/ci.yml`) vérifie à chaque push et pull request :

1. **Base de données** : `bdd/schema.sql` puis `bdd/tests/tests.sql` (65 vérifications), schéma et migration rejoués deux fois (idempotence).
2. **API** : `services-api` contre un PostgreSQL 16 vierge (`npm test`, 20 tests HTTP).
3. **Node** : `node --check` et smoke test `/health` de l'orchestrateur.

En local, les tests de l'API demandent une base **vide** avec le schéma appliqué (les tests créent puis suppriment leurs propres données) :

```bash
cd services-api
DB_HOST=127.0.0.1 DB_PORT=5432 DB_USER=jeu DB_PASSWORD=jeu_test DB_NAME=jeu_test npm test
```


