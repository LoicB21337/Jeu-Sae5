#!/usr/bin/env bash
# Copie le code sur les deux VMs, les configure et démarre les services.
# MODE=multipass (VMs locales) ou MODE=ssh (VMs de l'université). Relançable à volonté :
# c'est aussi le script de mise à jour.
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"
source ./config.env
# Valeurs locales (vrais secrets, adresses des VMs) : fichier NON versionné, qui remplace config.env.
# Si GODOT_VERSION est redéfini ici, redéfinir aussi GODOT_URL.
if [ -f ./config.local.env ]; then source ./config.local.env; fi
MODE=${MODE:-multipass}
SSH_OPTS=${SSH_OPTS:-}

# ----- HTTPS du lobby (optionnel) : Caddy devant l'orchestrateur -----
HTTPS=${HTTPS:-no}
TLS_MODE=${TLS_MODE:-acme}
LISTEN_HOST=0.0.0.0
if [ "$HTTPS" = yes ]; then
  if [ -z "${LOBBY_DOMAIN:-}" ]; then
    echo "HTTPS=yes : renseigner LOBBY_DOMAIN (nom du lobby, ex. jeu.exemple.fr)." >&2; exit 1
  fi
  case "$TLS_MODE" in
    acme|internal) ;;
    files)
      if [ ! -f "${TLS_CERT_FILE:-}" ] || [ ! -f "${TLS_KEY_FILE:-}" ]; then
        echo "TLS_MODE=files : TLS_CERT_FILE et TLS_KEY_FILE doivent désigner des fichiers existants." >&2; exit 1
      fi ;;
    *) echo "TLS_MODE invalide : $TLS_MODE (acme, files ou internal)" >&2; exit 1 ;;
  esac
  LISTEN_HOST=127.0.0.1   # l'orchestrateur n'est plus joignable que par Caddy
fi

target_of() {
  if [ "$1" = jeu ]; then echo "${JEU_SSH:?JEU_SSH manquant dans config.env}"
  else echo "${SERVICES_SSH:?SERVICES_SSH manquant dans config.env}"; fi
}
remote() {      # exécute une commande sur la VM $1 (sans terminal)
  local vm=$1; shift
  if [ "$MODE" = multipass ]; then multipass exec "$vm" -- bash -c "$*"
  else ssh $SSH_OPTS "$(target_of "$vm")" "$*"; fi
}
remote_tty() {  # idem avec un terminal (nécessaire pour taper le mot de passe sudo)
  local vm=$1; shift
  if [ "$MODE" = multipass ]; then multipass exec "$vm" -- bash -c "$*"
  else ssh -t $SSH_OPTS "$(target_of "$vm")" "$*"; fi
}
send() {        # copie le fichier local $2 dans le dossier personnel de la VM $1
  local vm=$1 file=$2
  if [ "$MODE" = multipass ]; then multipass transfer "$file" "$vm:/home/ubuntu/$(basename "$file")"
  else scp $SSH_OPTS "$file" "$(target_of "$vm"):$(basename "$file")"; fi
}
ips() { remote "$1" "hostname -I" | tr ' ' '\n' | grep -E '^[0-9]+\.' || true; }

# ---------- adresses ----------
SERVICES_IP=${SERVICES_ADDR:-$(ips services | sed -n 1p)}
JEU_INTERNAL_IP=${JEU_ADDR:-$(ips jeu | sed -n 1p)}
if [ "$MODE" = multipass ]; then
  if [ -n "${NETWORK:-}" ]; then PUBLIC_HOST=$(ips jeu | tail -n1); else PUBLIC_HOST=$JEU_INTERNAL_IP; fi
else
  PUBLIC_HOST=${JEU_PUBLIC_HOST:-$(target_of jeu)}
  PUBLIC_HOST=${PUBLIC_HOST#*@}
fi
echo "services=$SERVICES_IP  jeu(interne)=$JEU_INTERNAL_IP  jeu(vu par les joueurs)=$PUBLIC_HOST"

rm -rf build && mkdir -p build/services build/jeu

# ---------- VM services ----------
cp -r services-api build/services/services-api
cp systemd/services-api.service build/services/

# ----- Dossier bdd (base de données) : source unique du schéma, des données de référence et des tests -----
BDD_DIR=${BDD_DIR:-./bdd}
if [ -d "$BDD_DIR" ]; then
  for f in schema.sql donnees_reference.sql tests/tests.sql; do
    [ -f "$BDD_DIR/$f" ] || { echo "Dossier bdd incomplet : $BDD_DIR/$f manquant." >&2; exit 1; }
  done
  echo ">> Base de données : schéma, données de référence et migrations pris dans $BDD_DIR"
  cp "$BDD_DIR/schema.sql" "$BDD_DIR/donnees_reference.sql" build/services/services-api/
  if [ -d "$BDD_DIR/migrations" ]; then
    rm -rf build/services/services-api/migrations
    cp -r "$BDD_DIR/migrations" build/services/services-api/migrations
  fi
  # Copie sur la VM (docs, tests, migrations) SANS donnees_test.sql, .env ni les scripts Docker :
  # le README de la base interdit donnees_test.sql sur la VM.
  mkdir -p build/services/bdd
  tar -C "$BDD_DIR" --exclude=./.env --exclude=./donnees_test.sql --exclude=./docker-compose.yml \
      --exclude=./scripts --exclude=.DS_Store -cf - . | tar -C build/services/bdd -xf -
else
  echo ">> Dossier bdd absent ($BDD_DIR) : schéma de services-api/ utilisé, tests de la base non lancés"
fi
cat > build/services/.env <<ENV
PORT=4000
API_KEY=$API_KEY
DB_HOST=127.0.0.1
DB_PORT=5432
DB_USER=jeu
DB_PASSWORD=$DB_PASSWORD
DB_NAME=jeu
JEU_IP=$JEU_INTERNAL_IP
MIGRATE_OLD_DB=${MIGRATE_OLD_DB:-no}
BDD_TESTS=${BDD_TESTS:-yes}
# Historique des salles : hors de ~/services-api, qui est remplacé à chaque déploiement
SESSIONS_LOG=__HOME__/logs/salles.log
ENV
cat > build/services/install.sh <<'INSTALL'
#!/usr/bin/env bash
set -euo pipefail
cd ~/deploy
sed -i "s|__HOME__|$HOME|g" .env
set -a; . ./.env; set +a
ME=$(id -un)
SSH_PORT=$(echo "${SSH_CONNECTION:-}" | awk '{print $4}'); SSH_PORT=${SSH_PORT:-22}

mkdir -p ~/logs
# Ancien emplacement de l'historique des salles : récupéré une fois
if [ -f ~/services-api/logs/salles.log ] && [ ! -f ~/logs/salles.log ]; then cp ~/services-api/logs/salles.log ~/logs/salles.log; fi

sudo apt-get update
sudo apt-get install -y nodejs npm postgresql ufw curl

# Base de données (création du rôle et de la base)
sudo -u postgres psql -tc "SELECT 1 FROM pg_roles WHERE rolname='$DB_USER'" | grep -q 1 \
  || sudo -u postgres psql -c "CREATE USER $DB_USER WITH PASSWORD '$DB_PASSWORD'"
sudo -u postgres psql -tc "SELECT 1 FROM pg_database WHERE datname='$DB_NAME'" | grep -q 1 \
  || sudo -u postgres createdb -O "$DB_USER" "$DB_NAME"
# Schéma v2 + mondes et niveaux. Si la base contient l'ancienne structure, apply-db.sh refuse
# tant que MIGRATE_OLD_DB=yes n'est pas mis dans config.env (la migration supprime les anciennes données).
bash services-api/apply-db.sh

# API
rm -rf ~/services-api && cp -r services-api ~/services-api && cp .env ~/services-api/.env

# Dossier bdd (documentation, tests, migrations) dans ~/bdd, puis tests de la base sur une base séparée
if [ -d bdd ]; then
  rm -rf ~/bdd && cp -r bdd ~/bdd
  if [ "${BDD_TESTS:-yes}" = "yes" ]; then
    bash ~/services-api/test-db.sh || echo "!! Le déploiement continue malgré l'échec des tests de la base."
  fi
fi
(cd ~/services-api && npm install --omit=dev)
sed "s|__USER__|$ME|g; s|__HOME__|$HOME|g" services-api.service | sudo tee /etc/systemd/system/services-api.service >/dev/null
sudo systemctl daemon-reload
sudo systemctl enable services-api
sudo systemctl restart services-api

# Pare-feu : SSH + API accessible uniquement depuis la VM "jeu"
sudo ufw allow "$SSH_PORT/tcp"
sudo ufw allow from "$JEU_IP" to any port 4000 proto tcp
sudo ufw --force enable
INSTALL

# ---------- VM jeu ----------
cp -r orchestrator build/jeu/orchestrator
cp systemd/orchestrator.service build/jeu/
cp -r tls build/jeu/tls
if [ "$HTTPS" = yes ] && [ "$TLS_MODE" = files ]; then
  mkdir -p build/jeu/certs
  cp "$TLS_CERT_FILE" build/jeu/certs/fullchain.pem
  cp "$TLS_KEY_FILE" build/jeu/certs/privkey.pem
fi
# Version web du jeu (export « Web » de Godot), si elle existe
WEB_EXPORT_DIR=${WEB_EXPORT_DIR:-./web-export}
if [ "$HTTPS" = yes ] && [ -f "$WEB_EXPORT_DIR/index.html" ]; then
  echo ">> Version web : export pris dans $WEB_EXPORT_DIR"
  mkdir -p build/jeu/web
  cp -r "$WEB_EXPORT_DIR"/. build/jeu/web/
elif [ -d "$WEB_EXPORT_DIR" ] && [ ! -f "$WEB_EXPORT_DIR/index.html" ]; then
  echo "!! $WEB_EXPORT_DIR n'a pas d'index.html : exporter le jeu sous le nom index.html (voir WEB.md)" >&2
fi
echo ">> Copie du projet Godot (sans le cache .godot)"
mkdir -p build/jeu/project
tar -C "$GODOT_PROJECT_DIR" --exclude=.godot -cf - . | tar -C build/jeu/project -xf -
cat > build/jeu/.env <<ENV
PORT=3000
LISTEN_HOST=$LISTEN_HOST
HTTPS=$HTTPS
TLS_MODE=$TLS_MODE
LOBBY_DOMAIN=${LOBBY_DOMAIN:-}
PUBLIC_HOST=$PUBLIC_HOST
GODOT_BIN=/usr/local/bin/godot
GODOT_PROJECT=__HOME__/jeu-project
PORT_MIN=7778
PORT_MAX=7799
SERVICES_URL=http://$SERVICES_IP:4000
API_KEY=$API_KEY
GODOT_URL=$GODOT_URL
GODOT_VERSION=$GODOT_VERSION
GODOT_EMULATE=${GODOT_EMULATE:-auto}
ENV
cat > build/jeu/install.sh <<'INSTALL'
#!/usr/bin/env bash
set -euo pipefail
cd ~/deploy
sed -i "s|__HOME__|$HOME|g" .env
set -a; . ./.env; set +a
ME=$(id -un)
SSH_PORT=$(echo "${SSH_CONNECTION:-}" | awk '{print $4}'); SSH_PORT=${SSH_PORT:-22}

sudo apt-get update
sudo apt-get install -y nodejs npm unzip curl ufw \
  libfontconfig1 libgl1 libx11-6 libxcursor1 libxi6 libxrandr2 libxinerama1 libasound2t64

# Godot 4 exige l'instruction SSE4.2. Si le processeur (virtuel) de la VM ne l'a pas, Godot est lancé
# sous émulation (qemu-user) : plus lent, mais fonctionnel. GODOT_EMULATE=auto (défaut) | yes | no
EMU=no
case "${GODOT_EMULATE:-auto}" in
  yes) EMU=yes ;;
  auto) grep -qw sse4_2 /proc/cpuinfo || EMU=yes ;;
esac
GODOT_RUN=/usr/local/bin/godot
if [ "$EMU" = "yes" ]; then
  echo ">> Processeur de la VM sans SSE4.2 : Godot tournera sous émulation (qemu-user)"
  sudo apt-get install -y qemu-user
  printf '#!/bin/sh\nexec qemu-x86_64 -cpu max /usr/local/bin/godot "$@"\n' | sudo tee /usr/local/bin/godot-run > /dev/null
  sudo chmod 755 /usr/local/bin/godot-run
  GODOT_RUN=/usr/local/bin/godot-run
  SMOKE_SECONDS=40
else
  sudo rm -f /usr/local/bin/godot-run
  SMOKE_SECONDS=6
fi
# L'orchestrateur lance le serveur de jeu avec ce programme (et attend plus longtemps son démarrage si émulé)
sed -i "s|^GODOT_BIN=.*|GODOT_BIN=$GODOT_RUN|" .env
if [ "$EMU" = "yes" ]; then
  grep -q "^READY_TIMEOUT_MS=" .env || echo "READY_TIMEOUT_MS=30000" >> .env
fi

# Godot : installé s'il manque, REINSTALLÉ si sa version n'est pas celle demandée (GODOT_VERSION)
HAVE=""
if [ -x /usr/local/bin/godot ]; then
  HAVE=$("$GODOT_RUN" --version 2>/dev/null | sed -E 's/\.(stable|beta|rc|dev)[^ ]*//' | head -n1 || true)
fi
if [ "$HAVE" != "$GODOT_VERSION" ]; then
  echo ">> Godot installé : '${HAVE:-aucun}', demandé : $GODOT_VERSION -> (ré)installation"
  curl -fL "$GODOT_URL" -o /tmp/godot.zip
  rm -rf /tmp/godot && unzip -o /tmp/godot.zip -d /tmp/godot
  sudo install -m 755 /tmp/godot/Godot_v*_linux.x86_64 /usr/local/bin/godot
fi
echo ">> Godot : $("$GODOT_RUN" --version 2>&1 | head -n1)  (via $GODOT_RUN)"

# Projet Godot + import des ressources (génère le dossier .godot côté Linux)
rm -rf ~/jeu-project && cp -r project ~/jeu-project
"$GODOT_RUN" --headless --path ~/jeu-project --import > /tmp/godot-import.log 2>&1 || echo "!! import : code de sortie non nul (voir /tmp/godot-import.log)"
tail -n 3 /tmp/godot-import.log || true

# Test de démarrage du serveur de jeu sur un port de test (124 = arrêté par le délai = normal)
set +e
timeout "$SMOKE_SECONDS" "$GODOT_RUN" --headless --path ~/jeu-project -s res://Scripts/server.gd -- --port=7799 > /tmp/godot-smoke.log 2>&1
SMOKE=$?
set -e
if grep -q "Serveur démarré" /tmp/godot-smoke.log && [ "$SMOKE" = "124" ]; then
  echo ">> Test du serveur Godot : OK"
else
  echo "!! Test du serveur Godot : ÉCHEC (code $SMOKE ; 134 = SIGABRT). Sortie :"
  tail -n 40 /tmp/godot-smoke.log
  echo "!! Le déploiement continue, mais les salles ne démarreront pas tant que ce test échoue (voir DIAGNOSTIC.md)."
fi

# Orchestrateur
rm -rf ~/orchestrator && cp -r orchestrator ~/orchestrator && cp .env ~/orchestrator/.env
(cd ~/orchestrator && npm install --omit=dev)
sed "s|__USER__|$ME|g; s|__HOME__|$HOME|g" orchestrator.service | sudo tee /etc/systemd/system/orchestrator.service >/dev/null
sudo systemctl daemon-reload
sudo systemctl enable orchestrator
sudo systemctl restart orchestrator

# HTTPS : Caddy reçoit les requêtes et les transmet à l'orchestrateur (en local)
if [ "$HTTPS" = "yes" ]; then
  sudo apt-get install -y caddy
  if [ "$TLS_MODE" = "files" ]; then
    sudo mkdir -p /etc/caddy/certs
    sudo install -m 644 -o root -g root certs/fullchain.pem /etc/caddy/certs/fullchain.pem
    sudo install -m 640 -o root -g caddy certs/privkey.pem /etc/caddy/certs/privkey.pem
  fi
  # Version web : fichiers dans /var/www/two-the-past (lisibles par Caddy)
  WEB_ROOT=""
  if [ -d web ]; then
    sudo rm -rf /var/www/two-the-past
    sudo mkdir -p /var/www/two-the-past
    sudo cp -r web/. /var/www/two-the-past/
    sudo chmod -R a+rX /var/www/two-the-past
    WEB_ROOT=/var/www/two-the-past
  fi
  LOBBY_DOMAIN="$LOBBY_DOMAIN" TLS_MODE="$TLS_MODE" ORCH_PORT="$PORT" PORT_MIN="$PORT_MIN" PORT_MAX="$PORT_MAX" \
    WEB_ROOT="$WEB_ROOT" REDIRECT_HOST="$PUBLIC_HOST" bash tls/make-caddyfile.sh > /tmp/Caddyfile
  caddy adapt --config /tmp/Caddyfile --adapter caddyfile > /dev/null   # vérification de syntaxe
  sudo install -m 644 /tmp/Caddyfile /etc/caddy/Caddyfile
  sudo systemctl enable caddy
  sudo systemctl restart caddy
  rm -rf certs ~/jeu.tgz    # la clé privée ne reste pas dans le dossier de déploiement
fi

# Pare-feu. Le jeu passe en WebSocket (TCP) : plus aucun port UDP.
# - HTTPS : tout passe par le port 443 (lobby, salles en wss://, page web) ;
#   les ports des salles restent fermés à l'extérieur, Caddy les relaie en local.
# - HTTP (Multipass en local) : lobby sur 3000 et salles en ws:// directement.
sudo ufw allow "$SSH_PORT/tcp"
sudo ufw delete allow "$PORT_MIN:$PORT_MAX/udp" > /dev/null 2>&1 || true
if [ "$HTTPS" = "yes" ]; then
  sudo ufw allow 443/tcp
  # 80 : certificats Let's Encrypt automatiques (acme) et redirection http://<IP> vers le jeu (version web)
  if [ "$TLS_MODE" = "acme" ] || [ -n "$WEB_ROOT" ]; then sudo ufw allow 80/tcp; fi
  sudo ufw delete allow 3000/tcp > /dev/null 2>&1 || true
  sudo ufw delete allow "$PORT_MIN:$PORT_MAX/tcp" > /dev/null 2>&1 || true
else
  sudo ufw allow 3000/tcp
  sudo ufw allow "$PORT_MIN:$PORT_MAX/tcp"
fi
sudo ufw --force enable
INSTALL

deliver() {  # $1 = services|jeu ; $2 = dossier build/<x>
  local vm=$1 dir=$2
  tar czf "build/$vm.tgz" -C "$dir" .
  send "$vm" "build/$vm.tgz"
  remote_tty "$vm" "rm -rf ~/deploy && mkdir ~/deploy && tar xzf ~/$vm.tgz -C ~/deploy && bash ~/deploy/install.sh"
}

echo ">> Déploiement sur 'services'"; deliver services build/services
echo ">> Déploiement sur 'jeu'";      deliver jeu build/jeu

echo ">> Vérifications"
sleep 2
echo -n "services (local)        : "; remote services "curl -s http://127.0.0.1:4000/health" || true; echo
echo -n "jeu -> services (HTTP)  : "; remote jeu "curl -s -m 5 http://$SERVICES_IP:4000/health" || true; echo
echo -n "jeu (orchestrateur)     : "; remote jeu "curl -s http://127.0.0.1:3000/health" || true; echo
if [ "$HTTPS" = yes ]; then
  if echo "$LOBBY_DOMAIN" | grep -Eq '^[0-9.]+$'; then
    HTTPS_CHECK="curl -sk -m 10 https://$LOBBY_DOMAIN/health"        # LOBBY_DOMAIN est l'IP de la VM
  else
    HTTPS_CHECK="curl -sk -m 10 --resolve $LOBBY_DOMAIN:443:127.0.0.1 https://$LOBBY_DOMAIN/health"
  fi
  echo -n "jeu (HTTPS via Caddy)   : "; remote jeu "$HTTPS_CHECK" || true; echo
fi

echo
if [ "$HTTPS" = yes ]; then
  LOBBY_URL="https://$LOBBY_DOMAIN"
else
  LOBBY_URL="http://$PUBLIC_HOST:3000"
fi
echo "Terminé. Depuis le PC d'un joueur (sur le VPN / réseau autorisé) :"
echo "  curl $LOBBY_URL/health"
echo "Dans le client Godot : LOBBY_URL = \"$LOBBY_URL\""
if [ "$HTTPS" = yes ] && [ -f "$WEB_EXPORT_DIR/index.html" ]; then
  echo "Version web : $LOBBY_URL/jeu/   (ou simplement http://$PUBLIC_HOST, qui y redirige)"
fi
if [ "$HTTPS" = yes ]; then
  if echo "$LOBBY_DOMAIN" | grep -Eq '^[0-9.]+$'; then
    echo "Le jeu doit embarquer ca.crt (voir tls/make-ca.sh et HTTPS.md) ; port 443/tcp ouvert."
  else
    echo "Le nom $LOBBY_DOMAIN doit pointer vers la VM jeu (DNS ou fichier hosts) ; ports 443/tcp (et 80/tcp en mode acme) ouverts."
  fi
  if [ "$TLS_MODE" = internal ]; then
    echo "Mode internal : récupérer la CA racine à intégrer dans le jeu (chemin habituel de Caddy) :"
    echo "  scp <compte>@<vm-jeu>:/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt ."
  fi
fi
