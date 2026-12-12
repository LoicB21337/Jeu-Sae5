#!/bin/bash
# Démarre la base locale (Docker) et affiche les informations de connexion.
# Sur Mac : double-clic. Ailleurs : bash scripts/lancer_bdd.command

cd "$(dirname "$0")/.." || exit 1

pause() { read -r -p "Appuyer sur Entrée pour fermer..."; }

if ! command -v docker >/dev/null 2>&1; then
    echo "Docker n'est pas installé : installer Docker Desktop, puis relancer."
    pause; exit 1
fi

if ! docker info >/dev/null 2>&1; then
    echo "Démarrage de Docker Desktop..."
    open -a Docker 2>/dev/null
    for _ in $(seq 1 60); do
        docker info >/dev/null 2>&1 && break
        sleep 2
    done
fi
if ! docker info >/dev/null 2>&1; then
    echo "Docker ne répond pas. Ouvrir Docker Desktop à la main, puis relancer."
    pause; exit 1
fi

# Fichier .env créé une seule fois, avec un mot de passe aléatoire
if [ ! -f .env ]; then
    cp .env.example .env
    sed -i.bak "s/^DB_PASSWORD=.*/DB_PASSWORD=$(openssl rand -hex 16)/" .env && rm -f .env.bak
fi

# Port 5432 déjà utilisé par un autre PostgreSQL : on passe sur 5433
if [ -z "$(docker compose ps -q postgres 2>/dev/null)" ] \
   && lsof -nP -iTCP:5432 -sTCP:LISTEN >/dev/null 2>&1; then
    sed -i.bak "s/^PG_PORT=.*/PG_PORT=5433/" .env && rm -f .env.bak
fi

# Docker doit pouvoir lire les scripts SQL
chmod 644 schema.sql donnees_test.sql tests/*.sql

if ! docker compose up -d --wait; then
    echo "La base n'a pas démarré. Voir : docker compose logs postgres"
    pause; exit 1
fi

if ! docker compose exec -T postgres psql -U jeu -d jeu -tAc "SELECT to_regclass('completions')" | grep -q completions; then
    echo
    echo "ATTENTION : la base locale a été créée avec l'ancienne version du schéma."
    echo "Lancer scripts/reinitialiser_bdd.command pour la recréer."
    echo
fi

docker compose exec -T postgres psql -U jeu -d jeu -c '\dt'

PORT=$(grep '^PG_PORT=' .env | cut -d= -f2)
echo "Base prête."
echo "  Hôte : localhost   Port : ${PORT:-5432}   Base : jeu   Utilisateur : jeu"
echo "  Mot de passe : dans le fichier .env"
echo "  Console SQL : docker compose exec postgres psql -U jeu -d jeu"
pause
